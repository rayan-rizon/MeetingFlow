using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Windows speech pipeline: mic/system-audio capture, VAD, partial transcripts,
/// turn commit timing, and cross-source dedupe.
/// Mirrors the macOS split between local Whisper and cloud GPT-4o-mini transcription.
/// </summary>
internal sealed class WindowsSpeechPipeline : IDisposable
{
    private readonly AudioCaptureService _microphone;
    private readonly SystemAudioService _systemAudio;
    private readonly WhisperService _whisper;
    private readonly OpenAITranscriptionService _cloudTranscription = OpenAITranscriptionService.Shared;
    private readonly VADProcessor _micVad = new();
    private readonly VADProcessor _systemVad = new();
    private readonly object _bufferLock = new();

    private readonly List<float> _micBuffer = [];
    private readonly List<float> _systemBuffer = [];

    private CancellationTokenSource? _micCommitCts;
    private CancellationTokenSource? _systemCommitCts;

    private string _lastCandidatePartial = string.Empty;
    private string _lastInterviewerPartial = string.Empty;
    private (string Text, SpeakerLabel Speaker, DateTime Timestamp)? _lastCommittedTurn;
    private DateTime _lastSystemSpeechAt = DateTime.MinValue;
    private bool _systemAudioEnabled;

    public WindowsSpeechPipeline(
        AudioCaptureService microphone,
        SystemAudioService systemAudio,
        WhisperService whisper)
    {
        _microphone = microphone;
        _systemAudio = systemAudio;
        _whisper = whisper;
    }

    public bool IsListening { get; private set; }

    private static bool UsesCloudTranscription =>
        string.Equals(AppPreferences.Shared.TranscriptionEngine, "gpt4o_mini_transcribe", StringComparison.OrdinalIgnoreCase);

    public async Task StartAsync(bool enableSystemAudio)
    {
        if (IsListening)
        {
            return;
        }

        _systemAudioEnabled = enableSystemAudio;

        _microphone.OnAudioChunk += HandleMicrophoneChunk;
        _systemAudio.OnAudioChunk += HandleSystemAudioChunk;

        await _microphone.StartAsync();
        if (_systemAudioEnabled)
        {
            await _systemAudio.StartAsync();
        }

        IsListening = true;
    }

    public void Stop()
    {
        if (!IsListening)
        {
            return;
        }

        _microphone.OnAudioChunk -= HandleMicrophoneChunk;
        _systemAudio.OnAudioChunk -= HandleSystemAudioChunk;

        _microphone.Stop();
        _systemAudio.Stop();
        CancelCommitTimers();

        lock (_bufferLock)
        {
            _micBuffer.Clear();
            _systemBuffer.Clear();
        }

        _lastCandidatePartial = string.Empty;
        _lastInterviewerPartial = string.Empty;
        _lastCommittedTurn = null;
        _lastSystemSpeechAt = DateTime.MinValue;
        IsListening = false;
    }

    public void Reset()
    {
        CancelCommitTimers();

        lock (_bufferLock)
        {
            _micBuffer.Clear();
            _systemBuffer.Clear();
        }

        _micVad.Reset();
        _systemVad.Reset();
        _lastCandidatePartial = string.Empty;
        _lastInterviewerPartial = string.Empty;
        _lastCommittedTurn = null;
        _lastSystemSpeechAt = DateTime.MinValue;
        SpeechConfidenceAnalyzer.Shared.Reset();
    }

    private void HandleMicrophoneChunk(AudioChunk chunk)
    {
        var vad = _micVad.Process(chunk.Samples);
        EventBus.Shared.PublishSpeechDetection(new SpeechDetectionEvent(vad.IsSpeech, SpeakerLabel.Candidate, vad.Energy));

        // ── Mic suppression when system audio is dominant ──────────────────
        // When the interviewer is speaking through system audio, the mic picks
        // up bleed-through from the speakers. Suppress mic audio collection
        // entirely (don't even accumulate frames) unless the mic is significantly
        // louder than the system audio (user deliberately speaking over interviewer).
        if (IsSystemAudioDominant(chunk.RMSEnergy))
        {
            lock (_bufferLock)
            {
                if (_micBuffer.Count > 0)
                {
                    AppLogger.STT.Debug($"🎤 Mic suppressed — system audio dominant (flushed {_micBuffer.Count} frames)");
                    _micBuffer.Clear();
                    _lastCandidatePartial = string.Empty;
                }
            }
            return; // Drop this mic chunk entirely
        }

        if (!vad.IsSpeech)
        {
            return;
        }

        lock (_bufferLock)
        {
            _micBuffer.AddRange(chunk.Samples);
            TrimBuffer(_micBuffer);
        }

        _ = PublishPartialAsync(SpeakerLabel.Candidate);
        ScheduleCommit(SpeakerLabel.Candidate);
    }

    private void HandleSystemAudioChunk(AudioChunk chunk)
    {
        if (!_systemAudioEnabled)
        {
            return;
        }

        var vad = _systemVad.Process(chunk.Samples);
        EventBus.Shared.PublishSpeechDetection(new SpeechDetectionEvent(vad.IsSpeech, SpeakerLabel.Interviewer, vad.Energy));

        if (!vad.IsSpeech)
        {
            return;
        }

        _lastSystemSpeechAt = DateTime.UtcNow;

        lock (_bufferLock)
        {
            _systemBuffer.AddRange(chunk.Samples);
            TrimBuffer(_systemBuffer);
        }

        _ = PublishPartialAsync(SpeakerLabel.Interviewer);
        ScheduleCommit(SpeakerLabel.Interviewer);
    }

    private bool IsSystemAudioDominant(float micEnergy)
    {
        if (!_systemAudioEnabled)
        {
            return false;
        }

        // Suppress mic when system audio was active within 450ms
        // and mic isn't significantly louder (2.5x threshold = deliberate speech).
        // Lowered from 5x to 2.5x to better suppress bleed-through, matching macOS.
        bool activeRecently = DateTime.UtcNow - _lastSystemSpeechAt < TimeSpan.FromMilliseconds(450);
        return activeRecently && micEnergy < AppConfig.SystemAudioEnergyThreshold * 2.5f;
    }

    private void ScheduleCommit(SpeakerLabel speaker)
    {
        var cts = new CancellationTokenSource();
        var delay = TimeSpan.FromSeconds(UsesCloudTranscription ? AppConfig.CloudTurnCommitDelay : AppConfig.TurnCommitDelay);

        if (speaker == SpeakerLabel.Candidate)
        {
            _micCommitCts?.Cancel();
            _micCommitCts?.Dispose();
            _micCommitCts = cts;
        }
        else
        {
            _systemCommitCts?.Cancel();
            _systemCommitCts?.Dispose();
            _systemCommitCts = cts;
        }

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(delay, cts.Token);
                await CommitTurnAsync(speaker);
            }
            catch (OperationCanceledException)
            {
            }
        }, cts.Token);
    }

    private async Task PublishPartialAsync(SpeakerLabel speaker)
    {
        if (UsesCloudTranscription)
        {
            return;
        }

        float[] audio = SnapshotBuffer(speaker);
        if (audio.Length < AppConfig.MinPartialAudioSeconds * AppConfig.AudioSampleRate)
        {
            return;
        }

        try
        {
            var (text, _) = await _whisper.TranscribeAsync(audio);
            if (string.IsNullOrWhiteSpace(text))
            {
                return;
            }

            if (speaker == SpeakerLabel.Candidate)
            {
                if (text == _lastCandidatePartial)
                {
                    return;
                }
                _lastCandidatePartial = text;
            }
            else
            {
                if (text == _lastInterviewerPartial)
                {
                    return;
                }
                _lastInterviewerPartial = text;
            }

            EventBus.Shared.PublishPartialTranscription(new PartialTranscriptionEvent(text, speaker, true));
        }
        catch (Exception ex)
        {
            AppLogger.STT.Debug($"Partial transcription skipped: {ex.Message}");
        }
    }

    /// English-only hallucination blocklist (matches macOS STTService).
    private static readonly HashSet<string> HallucinationBlocklist =
    [
        "thanks for watching", "thanks for listening",
        "please subscribe", "subtitles by", "subscribe",
        "the end", "silence",
        "thank you for watching", "see you next time",
        "like and subscribe", "music", "applause",
        "subtitles by the amara.org community"
    ];

    private static readonly char[] HallucinationSeparators = [' ', '\t', '\r', '\n', '.', ',', '?', '!', ':', ';', '-', '"', '\'', '(', ')'];

    private async Task CommitTurnAsync(SpeakerLabel speaker)
    {
        float[] audio = TakeBuffer(speaker);
        if (audio.Length == 0)
        {
            return;
        }

        try
        {
            EventBus.Shared.PublishTranscriptionState(new TranscriptionStateEvent(speaker, true, UsesCloudTranscription));
            var (text, confidence, language) = await TranscribeFinalAsync(speaker, audio);
            if (string.IsNullOrWhiteSpace(text))
            {
                return;
            }

            // Hallucination filter — only for English (these phrases don't appear in other languages)
            if (WhisperService.GetCurrentLanguageCode() == "en")
            {
                string normalized = NormalizeForHallucinationFilter(text);
                if (IsBlockedHallucination(normalized))
                {
                    AppLogger.STT.Info($"Filtered Whisper hallucination: \"{text}\"");
                    return;
                }
            }

            if (IsDuplicateOfRecent(text, speaker))
            {
                AppLogger.STT.Info($"Dropped duplicate {speaker} turn: {text}");
                return;
            }

            if (speaker == SpeakerLabel.Candidate)
            {
                _lastCandidatePartial = string.Empty;
                double durationSeconds = audio.Length / 16000.0;
                SpeechConfidenceAnalyzer.Shared.Analyze(text, durationSeconds);
            }
            else
            {
                _lastInterviewerPartial = string.Empty;
            }

            var evt = new TranscriptionEvent(text, speaker, confidence, language);
            _lastCommittedTurn = (text, speaker, DateTime.UtcNow);
            EventBus.Shared.PublishTranscription(evt);
        }
        catch (Exception ex)
        {
            EventBus.Shared.PublishError(new ErrorEvent("STT", ex.Message, ex));
        }
        finally
        {
            EventBus.Shared.PublishTranscriptionState(new TranscriptionStateEvent(speaker, false, UsesCloudTranscription));
        }
    }

    private async Task<(string Text, float Confidence, string Language)> TranscribeFinalAsync(SpeakerLabel speaker, float[] audio)
    {
        string langCode = WhisperService.GetCurrentLanguageCode();
        double durationSeconds = audio.Length / (double)AppConfig.AudioSampleRate;
        float rms = ComputeRms(audio);

        if (UsesCloudTranscription)
        {
            if (durationSeconds < AppConfig.CloudMinAudioDurationSeconds)
            {
                AppLogger.STT.Debug($"Skipping cloud STT: audio too short ({durationSeconds:F2}s)");
                return (string.Empty, 0f, langCode);
            }

            if (rms < AppConfig.CloudMinRmsThreshold)
            {
                AppLogger.STT.Debug($"Skipping cloud STT: low energy ({rms:F4})");
                return (string.Empty, 0f, langCode);
            }

            return await _cloudTranscription.TranscribeAsync(audio);
        }

        var (text, confidence) = await _whisper.TranscribeAsync(audio);
        var localResult = (Text: text, Confidence: confidence, Language: langCode);

        if (!SupabaseService.Shared.IsAuthenticated || !SubscriptionService.Shared.CanStartBillableRequest)
        {
            return localResult;
        }

        var rescueReason = ShouldUseCloudRescue(
            speaker,
            text,
            confidence,
            langCode,
            durationSeconds,
            rms,
            _systemAudioEnabled,
            DateTime.UtcNow - _lastSystemSpeechAt < TimeSpan.FromMilliseconds(450));
        if (rescueReason is null)
        {
            return localResult;
        }

        try
        {
            var cloudResult = await _cloudTranscription.TranscribeAsync(audio);
            if (!string.IsNullOrWhiteSpace(cloudResult.Text))
            {
                AppLogger.STT.Info($"Cloud rescue succeeded ({rescueReason})");
                return cloudResult;
            }
        }
        catch (Exception ex)
        {
            AppLogger.STT.Debug($"Cloud rescue skipped after local Whisper result ({rescueReason}): {ex.Message}");
        }

        return localResult;
    }

    internal static string? ShouldUseCloudRescue(
        SpeakerLabel speaker,
        string text,
        float confidence,
        string languageCode,
        double durationSeconds,
        float rms,
        bool systemAudioEnabled,
        bool recentSystemActivity)
    {
        if (durationSeconds < AppConfig.CloudMinAudioDurationSeconds || rms < AppConfig.CloudMinRmsThreshold)
        {
            return null;
        }

        if (string.IsNullOrWhiteSpace(text))
        {
            return "empty_local_result";
        }

        if (confidence < 0.55f)
        {
            return "low_confidence";
        }

        if (speaker == SpeakerLabel.Candidate && systemAudioEnabled && recentSystemActivity)
        {
            return "speaker_conflict";
        }

        if (LikelyTechnicalTranscript(text) && confidence < 0.78f)
        {
            return "technical_terms";
        }

        if (IsNonLatinLanguageCode(languageCode) && LatinCharacterRatio(text) > 0.7)
        {
            return "romanized_non_latin";
        }

        return null;
    }

    internal static bool LikelyTechnicalTranscript(string text)
    {
        if (string.IsNullOrWhiteSpace(text))
        {
            return false;
        }

        var lower = text.ToLowerInvariant();
        string[] keywords =
        [
            "api", "sdk", "algorithm", "latency", "database", "swiftui",
            "whisper", "openai", "gemini", "architecture", "microservice",
            "cache", "protocol", "pipeline", "kubernetes", "sql", "grpc"
        ];

        return keywords.Any(lower.Contains);
    }

    internal static double LatinCharacterRatio(string text)
    {
        if (string.IsNullOrWhiteSpace(text))
        {
            return 0;
        }

        int alphabetic = 0;
        int latin = 0;

        foreach (var rune in text)
        {
            if (!char.IsLetter(rune))
            {
                continue;
            }

            alphabetic += 1;
            if (rune <= '\u024F')
            {
                latin += 1;
            }
        }

        return alphabetic == 0 ? 0 : (double)latin / alphabetic;
    }

    private static bool IsNonLatinLanguageCode(string languageCode)
        => languageCode is "bn" or "hi" or "ar" or "zh" or "ja" or "ko" or "ru";

    private bool IsDuplicateOfRecent(string text, SpeakerLabel speaker)
    {
        if (_lastCommittedTurn is null)
        {
            return false;
        }

        var previous = _lastCommittedTurn.Value;
        if (previous.Speaker == speaker)
        {
            return false;
        }

        if (DateTime.UtcNow - previous.Timestamp > TimeSpan.FromSeconds(3))
        {
            return false;
        }

        // Use stricter threshold for non-English — Jaccard word-overlap is unreliable
        // for non-Latin scripts (word boundaries differ, romanized fragments match accidentally).
        double threshold = WhisperService.GetCurrentLanguageCode() == "en" ? 0.72 : 0.92;
        return JaccardSimilarity(previous.Text, text) >= threshold;
    }

    private float[] SnapshotBuffer(SpeakerLabel speaker)
    {
        lock (_bufferLock)
        {
            return speaker == SpeakerLabel.Candidate
                ? _micBuffer.ToArray()
                : _systemBuffer.ToArray();
        }
    }

    private float[] TakeBuffer(SpeakerLabel speaker)
    {
        lock (_bufferLock)
        {
            var source = speaker == SpeakerLabel.Candidate ? _micBuffer : _systemBuffer;
            var copy = source.ToArray();
            source.Clear();
            return copy;
        }
    }

    private void CancelCommitTimers()
    {
        _micCommitCts?.Cancel();
        _micCommitCts?.Dispose();
        _micCommitCts = null;

        _systemCommitCts?.Cancel();
        _systemCommitCts?.Dispose();
        _systemCommitCts = null;
    }

    private static void TrimBuffer(List<float> buffer)
    {
        int maxSamples = (int)(AppConfig.MaxWhisperContextSeconds * AppConfig.AudioSampleRate);
        if (buffer.Count > maxSamples)
        {
            buffer.RemoveRange(0, buffer.Count - maxSamples);
        }
    }

    private static float ComputeRms(IReadOnlyList<float> samples)
    {
        if (samples.Count == 0)
        {
            return 0f;
        }

        double sumSquares = 0;
        for (int i = 0; i < samples.Count; i++)
        {
            sumSquares += samples[i] * samples[i];
        }

        return (float)Math.Sqrt(sumSquares / samples.Count);
    }

    private static double JaccardSimilarity(string left, string right)
    {
        var a = Tokenize(left);
        var b = Tokenize(right);
        if (a.Count == 0 || b.Count == 0)
        {
            return 0;
        }

        int intersection = a.Intersect(b).Count();
        int union = a.Union(b).Count();
        return union == 0 ? 0 : (double)intersection / union;
    }

    private static HashSet<string> Tokenize(string text)
    {
        char[] separators = [' ', '\t', '\r', '\n', '.', ',', '?', '!', ':', ';', '-', '"'];
        return text
            .ToLowerInvariant()
            .Split(separators, StringSplitOptions.RemoveEmptyEntries)
            .Where(token => token.Length > 1)
            .ToHashSet();
    }

    private static string NormalizeForHallucinationFilter(string text)
    {
        return string.Join(
            ' ',
            text.ToLowerInvariant()
                .Split(HallucinationSeparators, StringSplitOptions.RemoveEmptyEntries)
        );
    }

    private static bool IsBlockedHallucination(string normalized)
    {
        if (string.IsNullOrWhiteSpace(normalized))
        {
            return false;
        }

        foreach (var phrase in HallucinationBlocklist)
        {
            if (normalized == phrase || normalized.Contains(phrase, StringComparison.Ordinal))
            {
                return true;
            }
        }

        return false;
    }

    public void Dispose()
    {
        Stop();
    }
}
