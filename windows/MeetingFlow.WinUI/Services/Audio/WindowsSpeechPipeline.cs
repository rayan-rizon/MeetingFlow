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
    private readonly VADProcessor _systemVad = new(
        energyThreshold: AppConfig.SystemAudioVadThreshold,
        silenceHangoverMs: AppConfig.SystemAudioVadHangoverMs);
    private readonly object _bufferLock = new();
    private readonly object _commitTimerGate = new();
    private readonly PartialTranscriptionState _candidatePartialState = new();
    private readonly PartialTranscriptionState _speakerPartialState = new();
    private readonly TranscriptTurnCoordinator _candidateTurn = new();
    private readonly TranscriptTurnCoordinator _speakerTurn = new();
    private readonly object _finalTasksGate = new();
    private readonly HashSet<Task> _finalTasks = [];

    private readonly List<float> _micBuffer = [];
    private readonly List<float> _systemBuffer = [];

    private CancellationTokenSource? _micCommitCts;
    private CancellationTokenSource? _systemCommitCts;
    private SerialAudioChunkQueue? _microphoneChunks;
    private SerialAudioChunkQueue? _systemAudioChunks;
    private Task? _microphoneProcessor;
    private Task? _systemAudioProcessor;
    private int _sessionGeneration;

    private string _lastCandidatePartial = string.Empty;
    private string _lastSpeakerPartial = string.Empty;
    private (string Text, SpeakerLabel Speaker, DateTime Timestamp)? _lastCommittedTurn;
    private DateTime _lastSystemSpeechAt = DateTime.MinValue;
    private float _lastMicLevel;
    private float _systemAudioLevel;  // rolling RMS of most-recent system audio chunk
    private bool _systemAudioEnabled;
    private DateTime? _candidateAttributionDeferralStartedAt;
    private DateTime? _candidateTurnStartedAt;
    private DateTime? _speakerTurnStartedAt;
    private bool _candidateStartedDuringSystemAudio;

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

        StartSourceProcessors();

        _microphone.OnAudioChunk += EnqueueMicrophoneChunk;
        _systemAudio.OnAudioChunk += EnqueueSystemAudioChunk;

        try
        {
            var capture = await StartCaptureSourcesAsync();
            EnsureCaptureAvailable(capture);
            LogDegradedCaptureMode(capture);
            IsListening = true;
        }
        catch
        {
            CleanupFailedStart();
            throw;
        }
    }

    private readonly record struct CaptureStartResult(
        bool MicrophoneStarted,
        bool SystemAudioStarted,
        bool SystemAudioRequested,
        Exception? MicrophoneFailure);

    private async Task<CaptureStartResult> StartCaptureSourcesAsync()
    {
        var (microphoneStarted, microphoneFailure) = await TryStartMicrophoneAsync();
        bool systemAudioRequested = _systemAudioEnabled;
        bool systemAudioStarted = systemAudioRequested && await TryStartSystemAudioAsync();
        _systemAudioEnabled = systemAudioStarted;
        return new CaptureStartResult(
            microphoneStarted,
            systemAudioStarted,
            systemAudioRequested,
            microphoneFailure);
    }

    private async Task<(bool Started, Exception? Failure)> TryStartMicrophoneAsync()
    {
        try
        {
            await _microphone.StartAsync();
            return (_microphone.IsCapturing, null);
        }
        catch (Exception ex)
        {
            AppLogger.Audio.Warning($"Microphone unavailable: {ex.Message}");
            return (false, ex);
        }
    }

    private async Task<bool> TryStartSystemAudioAsync()
    {
        try
        {
            await _systemAudio.StartAsync();
            return _systemAudio.IsCapturing;
        }
        catch (Exception ex)
        {
            AppLogger.Audio.Warning($"System audio unavailable: {ex.Message}");
            return false;
        }
    }

    private static void EnsureCaptureAvailable(CaptureStartResult capture)
    {
        if (capture.MicrophoneStarted || capture.SystemAudioStarted)
        {
            return;
        }

        string message = capture.SystemAudioRequested
            ? "No usable microphone or system-audio device is available."
            : capture.MicrophoneFailure?.Message ?? "No usable microphone is available.";
        throw new InvalidOperationException(message, capture.MicrophoneFailure);
    }

    private static void LogDegradedCaptureMode(CaptureStartResult capture)
    {
        if (capture.SystemAudioRequested && !capture.SystemAudioStarted)
        {
            AppLogger.Audio.Warning("System audio was unavailable; meeting started with microphone capture only");
        }
        if (!capture.MicrophoneStarted && capture.SystemAudioStarted)
        {
            AppLogger.Audio.Warning("Meeting started in system-audio-only mode because no microphone is available");
        }
    }

    private void CleanupFailedStart()
    {
        _microphone.OnAudioChunk -= EnqueueMicrophoneChunk;
        _systemAudio.OnAudioChunk -= EnqueueSystemAudioChunk;
        _microphone.Stop();
        _systemAudio.Stop();
        StopSourceProcessorsWithoutDrain();
        _systemAudioEnabled = false;
    }

    /// <summary>
    /// Phase 6B: Pre-warm Whisper by running a silent audio stub through the model.
    /// Forces CoreML / ONNX model initialization before the first real speech turn.
    /// macOS parity: macOS pre-warms the Neural Engine model at app launch.
    /// Safe to call before StartAsync — does not require IsListening.
    /// </summary>
    public async Task WarmUpAsync()
    {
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

    public async Task StopAsync()
    {
        if (!IsListening)
        {
            return;
        }

        _microphone.OnAudioChunk -= EnqueueMicrophoneChunk;
        _systemAudio.OnAudioChunk -= EnqueueSystemAudioChunk;

        _microphone.Stop();
        _systemAudio.Stop();
        CancelCommitTimers();

        await DrainSourceProcessorsAsync().ConfigureAwait(false);
        QueueBufferedFinalIfNeeded(SpeakerLabel.Candidate);
        QueueBufferedFinalIfNeeded(SpeakerLabel.Interviewer);
        await DrainFinalTasksAsync().ConfigureAwait(false);

        CommitPendingTurn(SpeakerLabel.Candidate, force: true);
        CommitPendingTurn(SpeakerLabel.Interviewer, force: true);

        lock (_bufferLock)
        {
            _micBuffer.Clear();
            _systemBuffer.Clear();
        }

        _lastCandidatePartial = string.Empty;
        _lastSpeakerPartial = string.Empty;
        _lastCommittedTurn = null;
        _lastSystemSpeechAt = DateTime.MinValue;
        _candidateTurnStartedAt = null;
        _speakerTurnStartedAt = null;
        _candidateStartedDuringSystemAudio = false;
        _isSpeakerSpeechActive = false;
        _systemAudioLevel = 0f;
        _candidatePartialState.Reset();
        _speakerPartialState.Reset();
        _candidateTurn.Reset();
        _speakerTurn.Reset();
        IsListening = false;
    }

    public void Stop() => StopAsync().GetAwaiter().GetResult();

    public void Reset()
    {
        Interlocked.Increment(ref _sessionGeneration);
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
        _candidateTurnStartedAt = null;
        _speakerTurnStartedAt = null;
        _candidateStartedDuringSystemAudio = false;
        _isSpeakerSpeechActive = false;
        _systemAudioLevel = 0f;
        _candidatePartialState.Reset();
        _speakerPartialState.Reset();
        _candidateTurn.Reset();
        _speakerTurn.Reset();
        SpeechConfidenceAnalyzer.Shared.Reset();
    }

    private void StartSourceProcessors()
    {
        _microphoneChunks = new SerialAudioChunkQueue();
        _systemAudioChunks = new SerialAudioChunkQueue();
        _microphoneProcessor = ProcessSourceChunksAsync(
            _microphoneChunks,
            ProcessMicrophoneChunk,
            "microphone");
        _systemAudioProcessor = ProcessSourceChunksAsync(
            _systemAudioChunks,
            ProcessSystemAudioChunk,
            "system audio");
    }

    private void EnqueueMicrophoneChunk(AudioChunk chunk)
    {
        if (_microphoneChunks?.TryWrite(chunk) != true && IsListening)
        {
            AppLogger.STT.Warning("Microphone audio queue rejected a chunk");
        }
    }

    private void EnqueueSystemAudioChunk(AudioChunk chunk)
    {
        if (_systemAudioChunks?.TryWrite(chunk) != true && IsListening)
        {
            AppLogger.STT.Warning("System-audio queue rejected a chunk");
        }
    }

    private static async Task ProcessSourceChunksAsync(
        SerialAudioChunkQueue queue,
        Action<AudioChunk> process,
        string sourceName)
    {
        try
        {
            await queue.ProcessAsync(process).ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            AppLogger.STT.Error($"{sourceName} audio processing stopped unexpectedly", ex);
            EventBus.Shared.PublishError(new ErrorEvent("STT", $"{sourceName} audio processing failed", ex));
        }
    }

    private async Task DrainSourceProcessorsAsync()
    {
        _microphoneChunks?.Complete();
        _systemAudioChunks?.Complete();

        var processors = new[] { _microphoneProcessor, _systemAudioProcessor }
            .Where(task => task is not null)
            .Cast<Task>()
            .ToArray();
        if (processors.Length > 0)
        {
            await Task.WhenAll(processors).ConfigureAwait(false);
        }

        _microphoneChunks = null;
        _systemAudioChunks = null;
        _microphoneProcessor = null;
        _systemAudioProcessor = null;
    }

    private void StopSourceProcessorsWithoutDrain()
    {
        _microphoneChunks?.Complete();
        _systemAudioChunks?.Complete();
        _microphoneChunks = null;
        _systemAudioChunks = null;
        _microphoneProcessor = null;
        _systemAudioProcessor = null;
    }

    private void ProcessMicrophoneChunk(AudioChunk chunk)
    {
        _lastMicLevel = chunk.RMSEnergy;
        var vad = _micVad.Process(chunk.Samples);
        EventBus.Shared.PublishSpeechDetection(new SpeechDetectionEvent(vad.IsSpeech, SpeakerLabel.Candidate, vad.Energy));
        UpdateSpeechState(SpeakerLabel.Candidate, vad);

        // Drop only fresh bleed-through chunks. Never flush an in-progress mic turn:
        // that permanently loses candidate speech and made live transcripts vanish.
        if (IsSystemAudioDominant(chunk.RMSEnergy))
        {
            AppLogger.STT.Debug("Mic chunk suppressed while speaker owns the turn");
            return;
        }

        if (!vad.IsSpeech)
        {
            if (vad.Event == VADEvent.SpeechEnded)
            {
                FinishSpeechSegment(SpeakerLabel.Candidate);
            }
            return;
        }

        lock (_bufferLock)
        {
            _micBuffer.AddRange(chunk.Samples);
            TrimBuffer(_micBuffer);
        }

        SchedulePartial(SpeakerLabel.Candidate);
    }

    private void ProcessSystemAudioChunk(AudioChunk chunk)
    {
        if (!_systemAudioEnabled)
        {
            return;
        }

        var vad = _systemVad.Process(chunk.Samples);
        EventBus.Shared.PublishSpeechDetection(new SpeechDetectionEvent(vad.IsSpeech, SpeakerLabel.Interviewer, vad.Energy));
        UpdateSpeechState(SpeakerLabel.Interviewer, vad);

        if (!vad.IsSpeech)
        {
            // Clear speaker-active flag when system audio is silent
            if (_isSpeakerSpeechActive)
                _isSpeakerSpeechActive = false;
            if (vad.Event == VADEvent.SpeechEnded)
            {
                FinishSpeechSegment(SpeakerLabel.Interviewer);
            }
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

        SchedulePartial(SpeakerLabel.Interviewer);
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

        bool activeRecently = DateTime.UtcNow - _lastSystemSpeechAt < TimeSpan.FromSeconds(AppConfig.SystemAudioActiveWindowForSuppression);
        return ShouldDropMicrophoneChunkDuringSystemSpeech(new MicrophoneSuppressionContext(
            micEnergy,
            _systemAudioLevel,
            _systemAudioEnabled,
            activeRecently,
            HasBufferedAudio(SpeakerLabel.Candidate)));
    }

    private void UpdateSpeechState(SpeakerLabel speaker, VADResult vad)
    {
        var turn = TurnFor(speaker);
        turn.SetSpeechActive(vad.IsSpeech);

        if (vad.Event == VADEvent.SpeechStarted)
        {
            CancelCommitTimer(speaker);
            CommitPendingTurn(speaker);
            if (speaker == SpeakerLabel.Candidate && _candidateTurnStartedAt is null)
            {
                // Keep this window narrow: the normal reply immediately after a
                // speaker turn must remain Candidate, while true overlap/bleed is
                // held for system-source reconciliation.
                _candidateStartedDuringSystemAudio = _systemAudioEnabled &&
                    DateTime.UtcNow - _lastSystemSpeechAt < TimeSpan.FromMilliseconds(450);
                _candidateTurnStartedAt ??= DateTime.UtcNow;
            }
            else if (speaker == SpeakerLabel.Interviewer)
                _speakerTurnStartedAt ??= DateTime.UtcNow;
            AppLogger.STT.Debug($"{speaker}: speech started; pending turn commit cancelled");
        }
    }

    private void FinishSpeechSegment(SpeakerLabel speaker)
    {
        float[] audio = TakeBuffer(speaker);
        if (audio.Length == 0)
        {
            CommitDeferredTurnIfReady(speaker);
            return;
        }

        QueueFinalTranscription(speaker, audio);
        ScheduleCommit(speaker);
    }

    private void QueueBufferedFinalIfNeeded(SpeakerLabel speaker)
    {
        TurnFor(speaker).SetSpeechActive(false);
        float[] audio = TakeBuffer(speaker);
        if (audio.Length > 0)
        {
            QueueFinalTranscription(speaker, audio);
        }
    }

    private void ScheduleCommit(SpeakerLabel speaker, TimeSpan? delayOverride = null)
    {
        var cts = new CancellationTokenSource();
        var delay = delayOverride ?? TimeSpan.FromSeconds(
            UsesCloudTranscription ? AppConfig.CloudTurnCommitDelay : AppConfig.TurnCommitDelay);

        lock (_commitTimerGate)
        {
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
        }

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(delay, cts.Token);
                CommitPendingTurn(speaker);
            }
            catch (OperationCanceledException)
            {
            }
        }, cts.Token);
    }

    private void CancelCommitTimer(SpeakerLabel speaker)
    {
        lock (_commitTimerGate)
        {
            if (speaker == SpeakerLabel.Candidate)
            {
                _micCommitCts?.Cancel();
                _micCommitCts?.Dispose();
                _micCommitCts = null;
            }
            else
            {
                _systemCommitCts?.Cancel();
                _systemCommitCts?.Dispose();
                _systemCommitCts = null;
            }
        }
    }

    private void SchedulePartial(SpeakerLabel speaker)
    {
        float[] audio = SnapshotBuffer(speaker);
        if (audio.Length < AppConfig.MinPartialAudioSeconds * AppConfig.AudioSampleRate)
        {
            return;
        }

        var state = PartialStateFor(speaker);
        int minNewSamples = (int)Math.Ceiling(AppConfig.StreamingInterval * AppConfig.AudioSampleRate);
        int generation;

        lock (state.Gate)
        {
            int newSamples = Math.Max(0, audio.Length - state.LastSubmittedSampleCount);
            if (state.LastSubmittedSampleCount > 0 && newSamples < minNewSamples)
            {
                return;
            }

            if (state.IsInFlight)
            {
                state.HasQueuedRefresh = true;
                return;
            }

            state.IsInFlight = true;
            state.HasQueuedRefresh = false;
            state.LastSubmittedSampleCount = audio.Length;
            generation = state.Generation;
            state.InFlightGeneration = generation;
        }

        _ = Task.Run(() => RunPartialAsync(speaker, audio, state, generation));
    }

    private async Task RunPartialAsync(
        SpeakerLabel speaker,
        float[] audio,
        PartialTranscriptionState state,
        int generation)
    {
        try
        {
            await PublishPartialAsync(speaker, audio, state, generation);
        }
        finally
        {
            bool shouldRefresh;
            lock (state.Gate)
            {
                if (state.InFlightGeneration == generation)
                {
                    state.IsInFlight = false;
                }

                shouldRefresh = state.HasQueuedRefresh;
                state.HasQueuedRefresh = false;
            }

            if (shouldRefresh && IsListening)
            {
                SchedulePartial(speaker);
            }
        }
    }

    private async Task PublishPartialAsync(
        SpeakerLabel speaker,
        float[] audio,
        PartialTranscriptionState state,
        int generation)
    {
        try
        {
            var (text, _) = await _whisper.TranscribeAsync(audio);
            if (string.IsNullOrWhiteSpace(text))
            {
                return;
            }

            if (IsStalePartial(state, generation))
            {
                return;
            }

            string confirmed = TurnFor(speaker).ConfirmedText;
            string displayText = string.IsNullOrWhiteSpace(confirmed)
                ? text.Trim()
                : $"{confirmed} {text.Trim()}";
            if (!AcceptPartial(displayText, speaker)) return;

            EventBus.Shared.PublishPartialTranscription(new PartialTranscriptionEvent(displayText, speaker, true));
        }
        catch (Exception ex)
        {
            AppLogger.STT.Debug($"Partial transcription skipped: {ex.Message}");
        }
    }

    private bool AcceptPartial(string text, SpeakerLabel speaker)
    {
        if (speaker == SpeakerLabel.Candidate)
        {
            return AcceptCandidatePartial(text);
        }

        if (text == _lastSpeakerPartial) return false;
        _lastSpeakerPartial = text;
        return true;
    }

    private bool AcceptCandidatePartial(string text)
    {
        if (text == _lastCandidatePartial || ShouldSuppressCandidatePartial()) return false;
        _lastCandidatePartial = text;
        return true;
    }

    private bool ShouldSuppressCandidatePartial()
    {
        if (!_systemAudioEnabled) return false;

        bool awaitingSpeakerText = _isSpeakerSpeechActive && string.IsNullOrEmpty(_lastSpeakerPartial);
        bool systemSpeechRecent = DateTime.UtcNow - _lastSystemSpeechAt < TimeSpan.FromMilliseconds(450);
        if (!awaitingSpeakerText && !systemSpeechRecent) return false;

        float micRms = ComputeRms(SnapshotBuffer(SpeakerLabel.Candidate));
        return !IsMicDominantForSpeakerPriority(micRms, _systemAudioLevel);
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

    private void QueueFinalTranscription(SpeakerLabel speaker, float[] audio)
    {
        var turn = TurnFor(speaker);
        long sequence = turn.BeginFinal();
        int generation = Volatile.Read(ref _sessionGeneration);

        if (turn.PendingFinalCount == 1)
        {
            EventBus.Shared.PublishTranscriptionState(
                new TranscriptionStateEvent(speaker, true, UsesCloudTranscription));
        }

        var task = RunFinalTranscriptionAsync(speaker, audio, sequence, generation);
        lock (_finalTasksGate)
        {
            _finalTasks.Add(task);
        }

        _ = task.ContinueWith(
            completed =>
            {
                lock (_finalTasksGate)
                {
                    _finalTasks.Remove(completed);
                }
            },
            CancellationToken.None,
            TaskContinuationOptions.ExecuteSynchronously,
            TaskScheduler.Default);
    }

    private async Task RunFinalTranscriptionAsync(
        SpeakerLabel speaker,
        float[] audio,
        long sequence,
        int generation)
    {
        var result = new FinalTranscriptResult(
            string.Empty,
            0,
            WhisperService.GetCurrentLanguageCode(),
            audio.Length / (double)AppConfig.AudioSampleRate);

        try
        {
            var (text, confidence, language) = await TranscribeFinalAsync(speaker, audio);
            if (!string.IsNullOrWhiteSpace(text) && !IsHallucination(text, language))
            {
                result = new FinalTranscriptResult(
                    text.Trim(),
                    confidence,
                    language,
                    audio.Length / (double)AppConfig.AudioSampleRate);
            }
        }
        catch (Exception ex)
        {
            EventBus.Shared.PublishError(new ErrorEvent("STT", ex.Message, ex));
        }
        finally
        {
            CompleteFinalTranscription(speaker, sequence, generation, result);
        }
    }

    private void CompleteFinalTranscription(
        SpeakerLabel speaker,
        long sequence,
        int generation,
        FinalTranscriptResult result)
    {
        if (generation != Volatile.Read(ref _sessionGeneration))
        {
            // Reset establishes a new sequence space. Never feed an old final
            // into the new coordinator: a stale sequence zero could otherwise
            // advance its cursor and cause the first new sentence to be missed.
            AppLogger.STT.Debug($"{speaker}: discarded stale final segment #{sequence}");
            return;
        }

        var turn = TurnFor(speaker);
        var completion = turn.CompleteFinal(sequence, result);
        if (!string.IsNullOrWhiteSpace(completion.NewlyConfirmedText))
        {
            EventBus.Shared.PublishPartialTranscription(
                new PartialTranscriptionEvent(turn.ConfirmedText, speaker, true));
            AppLogger.STT.Debug($"{speaker}: final segment #{sequence} applied in capture order");
        }

        if (completion.PendingFinalCount == 0)
        {
            EventBus.Shared.PublishTranscriptionState(
                new TranscriptionStateEvent(speaker, false, UsesCloudTranscription));
        }

        if (completion.ShouldCommitDeferred)
        {
            CommitDeferredTurnIfReady(speaker);
        }
        else if (!string.IsNullOrWhiteSpace(completion.NewlyConfirmedText))
        {
            ScheduleCommit(
                speaker,
                TimeSpan.FromSeconds(AppConfig.PostTranscriptionCommitDelay));
        }
    }

    private static bool IsHallucination(string text, string language)
    {
        if (!string.Equals(language, "en", StringComparison.OrdinalIgnoreCase) &&
            WhisperService.GetCurrentLanguageCode() != "en")
        {
            return false;
        }

        string normalized = NormalizeForHallucinationFilter(text);
        if (!IsBlockedHallucination(normalized))
        {
            return false;
        }

        AppLogger.STT.Info($"Filtered Whisper hallucination ({text.Length} chars)");
        return true;
    }

    private void CommitPendingTurn(SpeakerLabel speaker, bool force = false)
    {
        var turn = TurnFor(speaker);
        if (force)
        {
            turn.SetSpeechActive(false);
        }

        var attempt = turn.RequestCommit();
        if (!attempt.HasText)
        {
            if (attempt.WasDeferred)
            {
                AppLogger.STT.Info($"{speaker}: commit deferred while speech or final transcription is active");
            }
            return;
        }

        if (speaker == SpeakerLabel.Candidate && !force)
        {
            var startedAt = _candidateAttributionDeferralStartedAt ?? DateTime.UtcNow;
            _candidateAttributionDeferralStartedAt = startedAt;
            var elapsed = DateTime.UtcNow - startedAt;
            bool unresolvedSystemFinal = _isSpeakerSpeechActive || _speakerTurn.PendingFinalCount > 0;
            bool recentSystemActivity = DateTime.UtcNow - _lastSystemSpeechAt < TimeSpan.FromMilliseconds(450);
            bool micClearlyDominant = IsMicClearlyDominantForAttribution(_lastMicLevel, _systemAudioLevel);
            bool shouldHold = _systemAudioEnabled &&
                ((unresolvedSystemFinal && elapsed < TimeSpan.FromSeconds(AppConfig.SpeakerAttributionPendingFinalWindow)) ||
                 (_candidateStartedDuringSystemAudio && elapsed < TimeSpan.FromSeconds(AppConfig.SpeakerAttributionResolutionWindow)) ||
                 (!micClearlyDominant && recentSystemActivity && elapsed < TimeSpan.FromSeconds(AppConfig.SpeakerAttributionResolutionWindow)));
            if (shouldHold)
            {
                AppLogger.STT.Debug("Candidate attribution held for system-audio reconciliation");
                // Put the drained attempt back before retrying the bounded gate.
                _candidateTurn.Restore(attempt);
                ScheduleCommit(
                    SpeakerLabel.Candidate,
                    TimeSpan.FromSeconds(AppConfig.SpeakerAttributionPollInterval));
                return;
            }

            bool resolveAsInterviewer = _systemAudioEnabled &&
                (_candidateStartedDuringSystemAudio || unresolvedSystemFinal || (!micClearlyDominant && recentSystemActivity));
            if (resolveAsInterviewer)
            {
                _candidateAttributionDeferralStartedAt = null;
                AppLogger.STT.Info("Candidate attribution timeout resolved as Interviewer");
                PublishCommittedTurn(SpeakerLabel.Candidate, attempt, SpeakerLabel.Interviewer);
                return;
            }
        }
        if (speaker == SpeakerLabel.Candidate)
        {
            _candidateAttributionDeferralStartedAt = null;
        }

        PublishCommittedTurn(speaker, attempt);
    }

    private void CommitDeferredTurnIfReady(SpeakerLabel speaker)
    {
        var attempt = TurnFor(speaker).CommitDeferredIfReady();
        if (attempt.HasText)
        {
            AppLogger.STT.Info($"{speaker}: queued final segments completed; committing deferred turn");
            PublishCommittedTurn(speaker, attempt);
        }
    }

    private void PublishCommittedTurn(
        SpeakerLabel sourceSpeaker,
        CommitAttempt attempt,
        SpeakerLabel? resolvedSpeaker = null)
    {
        var speaker = resolvedSpeaker ?? sourceSpeaker;
        CancelCommitTimer(sourceSpeaker);
        var audioStartedAt = sourceSpeaker == SpeakerLabel.Candidate
            ? _candidateTurnStartedAt
            : _speakerTurnStartedAt;
        if (sourceSpeaker == SpeakerLabel.Candidate)
        {
            _candidateTurnStartedAt = null;
            _candidateStartedDuringSystemAudio = false;
        }
        else
            _speakerTurnStartedAt = null;

        if (IsDuplicateOfRecent(attempt.Text, speaker))
        {
            AppLogger.STT.Info($"Dropped duplicate {speaker} turn ({attempt.Text.Length} chars)");
            return;
        }

        if (sourceSpeaker == SpeakerLabel.Candidate)
        {
            _lastCandidatePartial = string.Empty;
            if (speaker == SpeakerLabel.Candidate)
            {
                SpeechConfidenceAnalyzer.Shared.Analyze(attempt.Text, attempt.DurationSeconds);
            }
        }
        else
        {
            _lastSpeakerPartial = string.Empty;
        }

        var evt = new TranscriptionEvent(
            attempt.Text,
            speaker,
            attempt.Confidence,
            attempt.Language,
            audioStartedAt ?? DateTime.UtcNow);
        _lastCommittedTurn = (attempt.Text, speaker, DateTime.UtcNow);
        EventBus.Shared.PublishTranscription(evt);
    }

    private TranscriptTurnCoordinator TurnFor(SpeakerLabel speaker) =>
        speaker == SpeakerLabel.Candidate ? _candidateTurn : _speakerTurn;

    private async Task DrainFinalTasksAsync()
    {
        while (true)
        {
            Task[] pending;
            lock (_finalTasksGate)
            {
                pending = _finalTasks.ToArray();
            }

            if (pending.Length == 0)
            {
                return;
            }

            await Task.WhenAll(pending).ConfigureAwait(false);
        }
    }

    private async Task<(string Text, float Confidence, string Language)> TranscribeFinalAsync(SpeakerLabel speaker, float[] audio)
    {
        string langCode = WhisperService.GetCurrentLanguageCode();
        double durationSeconds = audio.Length / (double)AppConfig.AudioSampleRate;
        float rms = ComputeRms(audio);

        if (UsesCloudTranscription)
        {
            return await TranscribeCloudPrimaryAsync(audio, langCode, durationSeconds, rms);
        }

        var localResult = await TranscribeLocalAsync(audio, langCode);
        return await TryCloudRescueAsync(speaker, audio, localResult, durationSeconds, rms);
    }

    private async Task<(string Text, float Confidence, string Language)> TranscribeCloudPrimaryAsync(
        float[] audio,
        string languageCode,
        double durationSeconds,
        float rms)
    {
        if (!ShouldRequestCloudTranscription(durationSeconds, rms, isFinal: true))
        {
            AppLogger.STT.Debug("Cloud STT gate rejected final audio; using local fallback");
            return await TranscribeLocalAsync(audio, languageCode);
        }

        try
        {
            var cloudResult = await _cloudTranscription.TranscribeAsync(audio);
            if (!string.IsNullOrWhiteSpace(cloudResult.Text)) return cloudResult;
            AppLogger.STT.Warning("Cloud STT returned empty text; using local fallback");
        }
        catch (Exception ex)
        {
            AppLogger.STT.Warning($"Cloud STT failed; using local fallback: {ex.Message}");
        }

        return await TranscribeLocalAsync(audio, languageCode);
    }

    private async Task<(string Text, float Confidence, string Language)> TryCloudRescueAsync(
        SpeakerLabel speaker,
        float[] audio,
        (string Text, float Confidence, string Language) localResult,
        double durationSeconds,
        float rms)
    {
        if (!SupabaseService.Shared.IsAuthenticated || !SubscriptionService.Shared.CanStartBillableRequest)
        {
            return localResult;
        }

        var context = new CloudRescueContext(
            speaker,
            localResult.Text,
            localResult.Confidence,
            localResult.Language,
            durationSeconds,
            rms,
            _systemAudioEnabled,
            DateTime.UtcNow - _lastSystemSpeechAt < TimeSpan.FromMilliseconds(450));
        string? reason = ShouldUseCloudRescue(context);
        if (reason is null) return localResult;

        try
        {
            var cloudResult = await _cloudTranscription.TranscribeAsync(audio);
            if (string.IsNullOrWhiteSpace(cloudResult.Text)) return localResult;
            AppLogger.STT.Info($"Cloud rescue succeeded ({reason})");
            return cloudResult;
        }
        catch (Exception ex)
        {
            AppLogger.STT.Debug($"Cloud rescue skipped after local Whisper result ({reason}): {ex.Message}");
            return localResult;
        }
    }

    private async Task<(string Text, float Confidence, string Language)> TranscribeLocalAsync(
        float[] audio,
        string languageCode)
    {
        var (text, confidence) = await _whisper.TranscribeAsync(audio);
        return (text, confidence, languageCode);
    }

    internal static bool ShouldRequestCloudTranscription(
        double durationSeconds,
        float rms,
        bool isFinal)
    {
        double minimumDuration = isFinal
            ? AppConfig.CloudMinFinalAudioDurationSeconds
            : AppConfig.CloudMinAudioDurationSeconds;
        return durationSeconds + 0.001 >= minimumDuration && rms >= AppConfig.CloudMinRmsThreshold;
    }

    internal readonly record struct CloudRescueContext(
        SpeakerLabel speaker,
        string text,
        float confidence,
        string languageCode,
        double durationSeconds,
        float rms,
        bool systemAudioEnabled,
        bool recentSystemActivity);

    internal static string? ShouldUseCloudRescue(CloudRescueContext context)
    {
        if (!ShouldRequestCloudTranscription(context.durationSeconds, context.rms, isFinal: false))
        {
            return null;
        }

        if (string.IsNullOrWhiteSpace(context.text))
        {
            return "empty_local_result";
        }

        if (context.confidence < 0.55f)
        {
            return "low_confidence";
        }

        if (HasCandidateSpeakerConflict(context))
        {
            return "speaker_conflict";
        }

        if (LikelyTechnicalTranscript(context.text) && context.confidence < 0.78f)
        {
            return "technical_terms";
        }

        if (IsNonLatinLanguageCode(context.languageCode) && LatinCharacterRatio(context.text) > 0.7)
        {
            return "romanized_non_latin";
        }

        return null;
    }

    private static bool HasCandidateSpeakerConflict(CloudRescueContext context)
        => context.speaker == SpeakerLabel.Candidate &&
           context.systemAudioEnabled &&
           context.recentSystemActivity;

    internal static bool IsMicDominantForSpeakerPriority(float micEnergy, float systemAudioLevel)
    {
        bool micHasAbsoluteSpeech = micEnergy > AppConfig.VadThreshold * 2.0f;
        bool micIsDominant = micEnergy > systemAudioLevel * 1.2f;
        return micHasAbsoluteSpeech || micIsDominant;
    }

    internal static bool IsMicClearlyDominantForAttribution(float micEnergy, float systemAudioLevel)
        => micEnergy > AppConfig.VadThreshold * 2.0f &&
           micEnergy > Math.Max(systemAudioLevel * 1.35f, AppConfig.SystemAudioEnergyThreshold);

    internal readonly record struct MicrophoneSuppressionContext(
        float micEnergy,
        float systemAudioLevel,
        bool systemAudioEnabled,
        bool systemSpeechActive,
        bool micHasSpeechInProgress);

    internal static bool ShouldDropMicrophoneChunkDuringSystemSpeech(MicrophoneSuppressionContext context)
    {
        if (!context.systemAudioEnabled || !context.systemSpeechActive || context.micHasSpeechInProgress)
        {
            return false;
        }

        return !IsMicDominantForSpeakerPriority(context.micEnergy, context.systemAudioLevel);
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
        if (!TryGetRecentOppositeSpeakerTurn(speaker, out var previous)) return false;

        bool isEnglish = WhisperService.GetCurrentLanguageCode() == "en";
        double threshold = isEnglish ? 0.65 : 0.92;
        return JaccardSimilarity(previous.Text, text) >= threshold ||
            HasEnglishFragmentContainment(text, previous.Text, isEnglish);
    }

    private bool TryGetRecentOppositeSpeakerTurn(
        SpeakerLabel speaker,
        out (string Text, SpeakerLabel Speaker, DateTime Timestamp) previous)
    {
        previous = default;
        if (_lastCommittedTurn is not { } candidate) return false;
        if (candidate.Speaker == speaker) return false;
        if (DateTime.UtcNow - candidate.Timestamp > TimeSpan.FromSeconds(3)) return false;

        previous = candidate;
        return true;
    }

    private static bool HasEnglishFragmentContainment(
        string candidateText,
        string speakerText,
        bool isEnglish)
    {
        if (!isEnglish) return false;

        var candidateWords = Tokenize(candidateText);
        if (candidateWords.Count < 3) return false;

        var speakerWords = Tokenize(speakerText);
        int overlap = candidateWords.Count(word => speakerWords.Contains(word));
        return (double)overlap / candidateWords.Count >= 0.60;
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

    private bool HasBufferedAudio(SpeakerLabel speaker)
    {
        lock (_bufferLock)
        {
            return speaker == SpeakerLabel.Candidate
                ? _micBuffer.Count > 0
                : _systemBuffer.Count > 0;
        }
    }

    private float[] TakeBuffer(SpeakerLabel speaker)
    {
        lock (_bufferLock)
        {
            var source = speaker == SpeakerLabel.Candidate ? _micBuffer : _systemBuffer;
            var copy = source.ToArray();
            source.Clear();
            PartialStateFor(speaker).Reset();
            return copy;
        }
    }

    private PartialTranscriptionState PartialStateFor(SpeakerLabel speaker)
        => speaker == SpeakerLabel.Candidate ? _candidatePartialState : _speakerPartialState;

    private static bool IsStalePartial(PartialTranscriptionState state, int generation)
    {
        lock (state.Gate)
        {
            return state.Generation != generation;
        }
    }

    private void CancelCommitTimers()
    {
        CancelCommitTimer(SpeakerLabel.Candidate);
        CancelCommitTimer(SpeakerLabel.Interviewer);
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

    private sealed class PartialTranscriptionState
    {
        public readonly object Gate = new();
        public bool IsInFlight;
        public bool HasQueuedRefresh;
        public int LastSubmittedSampleCount;
        public int Generation;
        public int InFlightGeneration;

        public void Reset()
        {
            lock (Gate)
            {
                Generation += 1;
                HasQueuedRefresh = false;
                LastSubmittedSampleCount = 0;
            }
        }
    }

    private sealed class SerialAudioChunkQueue
    {
        private readonly object _gate = new();
        private readonly Queue<AudioChunk> _chunks = new();
        private readonly SemaphoreSlim _available = new(0);
        private bool _isCompleted;

        public bool TryWrite(AudioChunk chunk)
        {
            lock (_gate)
            {
                if (_isCompleted)
                {
                    return false;
                }

                bool shouldSignal = _chunks.Count == 0;
                _chunks.Enqueue(chunk);
                if (shouldSignal)
                {
                    _available.Release();
                }
                return true;
            }
        }

        public void Complete()
        {
            lock (_gate)
            {
                if (_isCompleted)
                {
                    return;
                }

                _isCompleted = true;
                _available.Release();
            }
        }

        public async Task ProcessAsync(Action<AudioChunk> process)
        {
            while (true)
            {
                await _available.WaitAsync().ConfigureAwait(false);
                while (true)
                {
                    AudioChunk chunk;
                    lock (_gate)
                    {
                        if (_chunks.Count == 0)
                        {
                            if (_isCompleted)
                            {
                                return;
                            }
                            break;
                        }
                        chunk = _chunks.Dequeue();
                    }
                    process(chunk);
                }
            }
        }
    }
}
