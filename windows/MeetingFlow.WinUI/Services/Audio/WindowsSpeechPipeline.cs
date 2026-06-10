using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.Services;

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
    private string _lastSpeakerPartial = string.Empty;
    private (string Text, SpeakerLabel Speaker, DateTime Timestamp)? _lastCommittedTurn;
    private DateTime _lastSystemSpeechAt = DateTime.MinValue;
    private float _systemAudioLevel;  // rolling RMS of most-recent system audio chunk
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

        Exception? microphoneFailure = null;
        bool microphoneStarted = false;
        bool systemAudioStarted = false;

        try
        {
            try
            {
                await _microphone.StartAsync();
                microphoneStarted = _microphone.IsCapturing;
            }
            catch (Exception ex)
            {
                microphoneFailure = ex;
                AppLogger.Audio.Warning($"Microphone unavailable: {ex.Message}");
            }

            if (_systemAudioEnabled)
            {
                await _systemAudio.StartAsync();
                systemAudioStarted = _systemAudio.IsCapturing;
                _systemAudioEnabled = systemAudioStarted;
                if (!systemAudioStarted)
                {
                    AppLogger.Audio.Warning("System audio was unavailable; meeting started with microphone capture only");
                }
            }

            if (!microphoneStarted && !systemAudioStarted)
            {
                throw new InvalidOperationException(
                    _systemAudioEnabled
                        ? "No usable microphone or system-audio device is available."
                        : microphoneFailure?.Message ?? "No usable microphone is available.",
                    microphoneFailure);
            }

            if (!microphoneStarted && systemAudioStarted)
            {
                AppLogger.Audio.Warning("Meeting started in system-audio-only mode because no microphone is available");
            }

            IsListening = true;
        }
        catch
        {
            _microphone.OnAudioChunk -= HandleMicrophoneChunk;
            _systemAudio.OnAudioChunk -= HandleSystemAudioChunk;
            _microphone.Stop();
            _systemAudio.Stop();
            _systemAudioEnabled = false;
            throw;
        }
    }

    /// <summary>
    /// Phase 6B: Pre-warm Whisper by running a silent audio stub through the model.
    /// Forces CoreML / ONNX model initialization before the first real speech turn.
    /// macOS parity: macOS pre-warms the Neural Engine model at app launch.
    /// Safe to call before StartAsync — does not require IsListening.
    /// </summary>
    public async Task WarmUpAsync()
    {
        if (UsesCloudTranscription)
        {
            return;
        }

        try
        {
            // 0.5 s of silence at 16 kHz = 8 000 samples — enough to trigger model load
            var silence = new float[8_000];
            await _whisper.TranscribeAsync(silence);
            AppLogger.STT.Info("Whisper model pre-warmed successfully");
        }
        catch (Exception ex)
        {
            // Non-fatal: first real turn will still work, just slightly slower
            AppLogger.STT.Warning($"Whisper warm-up skipped: {ex.Message}");
        }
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
        _lastSpeakerPartial = string.Empty;
        _lastCommittedTurn = null;
        _lastSystemSpeechAt = DateTime.MinValue;
        _isSpeakerSpeechActive = false;
        _systemAudioLevel = 0f;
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
        _lastSpeakerPartial = string.Empty;
        _lastCommittedTurn = null;
        _lastSystemSpeechAt = DateTime.MinValue;
        _isSpeakerSpeechActive = false;
        _systemAudioLevel = 0f;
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
            // Clear speaker-active flag when system audio is silent
            if (_isSpeakerSpeechActive)
                _isSpeakerSpeechActive = false;
            return;
        }

        _lastSystemSpeechAt = DateTime.UtcNow;
        _systemAudioLevel = chunk.RMSEnergy;

        lock (_bufferLock)
        {
            _systemBuffer.AddRange(chunk.Samples);
            TrimBuffer(_systemBuffer);
        }

        // Mark speaker as active and publish via EventBus (mirrors macOS isSpeakerSpeechActive)
        if (!_isSpeakerSpeechActive)
        {
            _isSpeakerSpeechActive = true;
            EventBus.Shared.PublishSpeechDetection(new SpeechDetectionEvent(true, SpeakerLabel.Interviewer, vad.Energy));
        }

        _ = PublishPartialAsync(SpeakerLabel.Interviewer);
        ScheduleCommit(SpeakerLabel.Interviewer);
    }

    // ── IsSpeakerSpeechActive ─────────────────────────────────────────────
    // True while the interviewer VAD reports active speech; mirrors macOS
    // STTService.isSpeakerSpeechActive published Bool.
    private bool _isSpeakerSpeechActive;

    private bool IsSystemAudioDominant(float micEnergy)
    {
        if (!_systemAudioEnabled)
        {
            return false;
        }

        // Suppress mic when system audio was active within 450ms
        // and mic is not clearly louder.  Threshold 1.5x (macOS parity) — 2.5x was
        // too aggressive and suppressed candidate speech during moderate interviewer volume.
        bool activeRecently = DateTime.UtcNow - _lastSystemSpeechAt < TimeSpan.FromMilliseconds(450);
        bool micHasAbsoluteSpeech = micEnergy > AppConfig.VadThreshold * 2.0f;      // ~0.030
        bool micIsDominant        = micEnergy > _systemAudioLevel * 1.5f;
        return activeRecently && !micHasAbsoluteSpeech && !micIsDominant;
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

                // ── Early-speech bleed suppression ────────────────────────────────
                // When speaker starts talking, speakerPartialTranscript is briefly
                // empty. Without a reference text to compare against, Jaccard
                // dedup can't catch the bleed-through. Block mic partial unless
                // the mic is meaningfully louder than the system audio.
                if (_systemAudioEnabled && _isSpeakerSpeechActive && string.IsNullOrEmpty(_lastSpeakerPartial))
                {
                    float micRms = ComputeRms(SnapshotBuffer(SpeakerLabel.Candidate));
                    bool micHasStrongSpeech = micRms > AppConfig.VadThreshold * 3.0f;   // ~0.045
                    bool micIsClearlyDominant = micRms > _systemAudioLevel * 2.0f;
                    if (!micHasStrongSpeech && !micIsClearlyDominant)
                        return;
                }

                // ── Display-layer suppression (macOS setPartialTranscript gate) ──
                if (_systemAudioEnabled && (DateTime.UtcNow - _lastSystemSpeechAt < TimeSpan.FromMilliseconds(450)))
                {
                    float micRms = ComputeRms(SnapshotBuffer(SpeakerLabel.Candidate));
                    bool micHasAbsoluteSpeech = micRms > AppConfig.VadThreshold * 2.0f;
                    bool micIsDominant = micRms > _systemAudioLevel * 1.5f;
                    if (!micHasAbsoluteSpeech && !micIsDominant)
                        return;
                }

                _lastCandidatePartial = text;
            }
            else
            {
                if (text == _lastSpeakerPartial)
                {
                    return;
                }
                _lastSpeakerPartial = text;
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
                _lastSpeakerPartial = string.Empty;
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

        bool isEnglish = WhisperService.GetCurrentLanguageCode() == "en";
        // Stricter threshold for non-English (Jaccard unreliable for non-Latin scripts).
        // 0.65 for English (was 0.72 — too conservative, missed fragment bleed).
        double threshold = isEnglish ? 0.65 : 0.92;
        if (JaccardSimilarity(previous.Text, text) >= threshold)
            return true;

        // One-sided containment check for English: if ≥60% of the mic words appear
        // in the system text, treat it as a fragment/substring bleed.
        if (isEnglish)
        {
            var micWords = Tokenize(text);
            if (micWords.Count >= 3)
            {
                var systemWords = Tokenize(previous.Text);
                int overlap = micWords.Count(w => systemWords.Contains(w));
                if ((double)overlap / micWords.Count >= 0.60)
                    return true;
            }
        }

        return false;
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
