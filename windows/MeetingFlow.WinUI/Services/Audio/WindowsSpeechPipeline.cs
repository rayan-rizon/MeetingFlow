using System;
using System.Diagnostics;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Models;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Windows speech pipeline: mic/system-audio capture, VAD, partial transcripts,
/// turn commit timing, and cross-source dedupe.
/// Mirrors the macOS split between local Whisper, batch Nova-3, and the
/// authenticated two-lane Deepgram Flux live transport.
/// </summary>
internal sealed partial class WindowsSpeechPipeline : IDisposable
{
    private readonly AudioCaptureService _microphone;
    private readonly SystemAudioService _systemAudio;
    private readonly WhisperService _whisper;
    private readonly OpenAITranscriptionService _cloudTranscription = OpenAITranscriptionService.Shared;
    private readonly DeepgramFluxEngine _candidateFlux = new(FluxAudioLane.Microphone);
    private readonly DeepgramFluxEngine _speakerFlux = new(FluxAudioLane.SystemAudio);
    private readonly VADProcessor _micVad = new();
    private readonly VADProcessor _systemVad = new(
        energyThreshold: AppConfig.SystemAudioVadThreshold,
        silenceHangoverMs: AppConfig.SystemAudioVadHangoverMs);
    private readonly object _bufferLock = new();
    private readonly object _commitTimerGate = new();
    private readonly PartialTranscriptionState _candidatePartialState = new();
    private readonly PartialTranscriptionState _speakerPartialState = new();
    private readonly TurnFinalization.Lanes _turns = new();
    private TurnFinalization _candidateTurn => _turns.Candidate;
    private TurnFinalization _speakerTurn => _turns.Speaker;
    private readonly TranscriptDraftStabilizer _candidateDraft = new();
    private readonly TranscriptDraftStabilizer _speakerDraft = new();
    // Routing is per lane: each lane is live, suspended, or on the batch engine
    // independently of the other.
    private readonly FluxLaneTracker _fluxLanes = new();

    // Idle lane suspension.
    //
    // Deepgram bills connected stream-time, so a socket held open over a silent
    // lane costs exactly as much as one carrying speech. In a two-party meeting
    // each lane is quiet for most of the call, which made live STT the single
    // largest line in the credit model by a wide margin.
    //
    // A lane whose local VAD has been quiet past AppConfig.FluxIdleSuspendSeconds
    // closes its socket; the relay finalizes its lease from server time and the
    // meter stops. Speech onset reopens it and replays the pre-roll ring.
    // Mirrors STTService.swift's idle audit.

    private CancellationTokenSource? _fluxIdleAuditCts;

    private readonly List<float> _micBuffer = [];
    private readonly List<float> _systemBuffer = [];

    private CancellationTokenSource? _micCommitCts;
    private CancellationTokenSource? _systemCommitCts;
    private readonly MeetingEchoFrontEnd _acousticEcho = new();
    private AudioOutputRouteWatcher? _outputRoute;
    private SerialAudioChunkQueue? _microphoneChunks;
    private SerialAudioChunkQueue? _systemAudioChunks;
    private Task? _microphoneProcessor;
    private Task? _systemAudioProcessor;
    // Per-lane so a lane taking over from batch retires only its own in-flight
    // finals; the other lane's batch work must survive the handoff.
    private int _candidateGeneration;
    private int _speakerGeneration;

    private string _lastCandidatePartial = string.Empty;
    private string _lastSpeakerPartial = string.Empty;
    private (string Text, SpeakerLabel Speaker, SpeakerLabel SourceSpeaker, DateTime Timestamp, bool CouldBeBleed)? _lastCommittedTurn;
    private DateTime _lastSystemSpeechAt = DateTime.MinValue;
    // When each side's current burst of speech began and was last heard (local
    // VAD only). Together they say whether the two overlapped, and when a
    // streamed turn really started. Mirrors macOS systemSpeechBurstStartedAt.
    private DateTime _systemSpeechBurstStartedAt = DateTime.MinValue;
    private DateTime _lastSystemVadSpeechAt = DateTime.MinValue;
    private DateTime _micSpeechBurstStartedAt = DateTime.MinValue;
    private DateTime _lastMicSpeechHeardAt = DateTime.MinValue;
    // macOS micSpeakerOverlapRun / micSpeakerOverlapAt: mic speech heard while the
    // speaker lane had sound, in consecutive chunks, and when that last ran long
    // enough to be their sound coming back through the room.
    private DateTime _lastSystemEnergyAt = DateTime.MinValue;
    private int _micSpeakerOverlapRun;
    private DateTime _micSpeakerOverlapAt = DateTime.MinValue;
    // When the speaker's lane last produced words, live or final.
    private DateTime _lastSpeakerTextAt = DateTime.MinValue;
    // When the speaker's lane last delivered a final.
    private DateTime _lastSpeakerFinalAt = DateTime.MinValue;
    private DateTime _candidateLastCommitAt = DateTime.MinValue;
    private DateTime _speakerLastCommitAt = DateTime.MinValue;
    private float _lastMicLevel;
    private float _systemAudioLevel;  // rolling RMS of most-recent system audio chunk
    private float _candidateTurnPeakRms;
    private float _speakerTurnPeakRms;
    private bool _systemAudioEnabled;
    private DateTime? _candidateTurnStartedAt;
    private DateTime? _speakerTurnStartedAt;
    private bool _candidateStartedDuringSystemAudio;
    private volatile bool _isLocalDraftLaneAvailable = true;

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
    private volatile bool _isStopping;
    public bool IsMicrophoneCapturing => _microphone.IsCapturing;
    public bool IsSystemAudioCapturing => _systemAudio.IsCapturing;

    /// <summary>
    /// Speaker capture was running and is being rebuilt after an interruption
    /// (macOS <c>SystemAudioStatus.degraded</c>, shown as "Reconnecting…").
    /// </summary>
    public bool IsSystemAudioReconnecting => IsListening && _systemAudioWanted && !_systemAudio.IsCapturing;

    private static bool UsesCloudTranscription =>
        UsesBatchNova || UsesFlux;

    private static bool UsesBatchNova =>
        UsesBatchNovaFor(SpeakerLabel.Candidate) || UsesBatchNovaFor(SpeakerLabel.Interviewer);

    private static bool UsesFluxFor(SpeakerLabel speaker) => SpeechLaneRouting.IsStreaming(
        AppPreferences.Shared.TranscriptionRoutingMode, AppPreferences.Shared.TranscriptionEngine, speaker == SpeakerLabel.Interviewer);
    private static bool UsesFlux => UsesFluxFor(SpeakerLabel.Candidate) || UsesFluxFor(SpeakerLabel.Interviewer);

    /// <summary>Either lane needs the network to caption (decides the offline banner's wording).</summary>
    internal static bool AnyLaneUsesCloudTranscription =>
        UsesCloudTranscriptionFor(SpeakerLabel.Candidate) || UsesCloudTranscriptionFor(SpeakerLabel.Interviewer);

    private static bool UsesCloudTranscriptionFor(SpeakerLabel speaker) =>
        CoreMethods.TranscriptionUsesCloud(AppPreferences.Shared.TranscriptionRoutingMode, speaker == SpeakerLabel.Interviewer);

    private static bool UsesBatchNovaFor(SpeakerLabel speaker) =>
        AppPreferences.Shared.TranscriptionRoutingMode switch
        {
            "smart_saver" => false,
            "cloud_quality" => string.Equals(AppPreferences.Shared.TranscriptionEngine, "nova_3", StringComparison.OrdinalIgnoreCase),
            _ => false,
        };

    /// <summary>True while this lane's audio belongs to its live socket (including
    /// while suspended); false when it connects, or after it fell back to batch.</summary>
    private bool IsFluxLaneLive(SpeakerLabel speaker) => _fluxLanes.IsLive(speaker);

    private int GenerationFor(SpeakerLabel speaker) => speaker == SpeakerLabel.Candidate
        ? Volatile.Read(ref _candidateGeneration)
        : Volatile.Read(ref _speakerGeneration);

    private void RetireGeneration(SpeakerLabel speaker)
    {
        if (speaker == SpeakerLabel.Candidate) Interlocked.Increment(ref _candidateGeneration);
        else Interlocked.Increment(ref _speakerGeneration);
    }

    public async Task StartAsync(bool enableSystemAudio)
    {
        if (IsListening)
        {
            return;
        }

        _systemAudioEnabled = enableSystemAudio;
        _isLocalDraftLaneAvailable = true;
        _fluxLanes.ResetSession();
        _fluxReconnect.Reset();
        AttachFluxReconnectObservers();

        StartSourceProcessors();

        _microphone.OnAudioChunk += EnqueueMicrophoneChunk;
        _systemAudio.OnAudioChunk += EnqueueSystemAudioChunk;
        _systemAudio.OnRenderReference += _acousticEcho.Render;
        AttachSystemAudioRecovery();

        try
        {
            var capture = await StartCaptureSourcesAsync();
            EnsureCaptureAvailable(capture);
            LogDegradedCaptureMode(capture);
            _systemAudioWanted = capture.SystemAudioStarted;
            IsListening = true;
            if (UsesFlux)
            {
                await ConnectFluxLanesAsync().ConfigureAwait(false);
            }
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
        throw new UserFacingException("Couldn’t start audio capture. Connect or enable a microphone or speaker in Windows Sound settings and allow microphone access in Privacy & security, then retry.");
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
        DetachSystemAudioRecovery();
        _microphone.OnAudioChunk -= EnqueueMicrophoneChunk;
        _systemAudio.OnAudioChunk -= EnqueueSystemAudioChunk;
        _systemAudio.OnRenderReference -= _acousticEcho.Render;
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

        _isStopping = true;
        try
        {
        DetachFluxReconnect();
        DetachSystemAudioRecovery();
        _microphone.OnAudioChunk -= EnqueueMicrophoneChunk;
        _systemAudio.OnAudioChunk -= EnqueueSystemAudioChunk;
        _systemAudio.OnRenderReference -= _acousticEcho.Render;

        _microphone.Stop();
        _systemAudio.Stop();
        CancelCommitTimers();
        await DisconnectFluxLanesAsync(refreshUsage: true).ConfigureAwait(false);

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
        ResetSpeechBursts();
        _candidateTurnStartedAt = null;
        _speakerTurnStartedAt = null;
        _candidateStartedDuringSystemAudio = false;
        _isSpeakerSpeechActive = false;
        _lastMicLevel = 0f;
        _systemAudioLevel = 0f;
        _candidateTurnPeakRms = 0f;
        _speakerTurnPeakRms = 0f;
        _candidatePartialState.Reset();
        _speakerPartialState.Reset();
        _candidateTurn.Reset();
        _speakerTurn.Reset();
        _candidateDraft.Reset();
        _speakerDraft.Reset();
        IsListening = false;
        ResetCallMute();
        }
        finally { _isStopping = false; }
    }

    public void Stop() => StopAsync().GetAwaiter().GetResult();

    public void Reset()
    {
        _voiceIdentities.Clear();
        _lastTurnSpeechEnd.Clear();
        _turnPauses.Clear();
        RetireGeneration(SpeakerLabel.Candidate);
        RetireGeneration(SpeakerLabel.Interviewer);
        CancelCommitTimers();

        lock (_bufferLock)
        {
            _micBuffer.Clear();
            _systemBuffer.Clear();
        }

        _micVad.Reset();
        _systemVad.Reset();
        _fluxLanes.ResetAccounting();
        _lastCandidatePartial = string.Empty;
        _lastSpeakerPartial = string.Empty;
        _lastCommittedTurn = null;
        _lastSystemSpeechAt = DateTime.MinValue;
        ResetSpeechBursts();
        _candidateTurnStartedAt = null;
        _speakerTurnStartedAt = null;
        _candidateStartedDuringSystemAudio = false;
        _isSpeakerSpeechActive = false;
        _lastMicLevel = 0f;
        _systemAudioLevel = 0f;
        _candidateTurnPeakRms = 0f;
        _speakerTurnPeakRms = 0f;
        _candidatePartialState.Reset();
        _speakerPartialState.Reset();
        _candidateTurn.Reset();
        _speakerTurn.Reset();
        _candidateDraft.Reset();
        _speakerDraft.Reset();
        SpeechConfidenceAnalyzer.Shared.Reset();
    }

    private void ResetSpeechBursts()
    {
        _acousticEcho.Reset();
        _systemSpeechBurstStartedAt = DateTime.MinValue;
        _lastSystemVadSpeechAt = DateTime.MinValue;
        _micSpeechBurstStartedAt = DateTime.MinValue;
        _lastMicSpeechHeardAt = DateTime.MinValue;
        _lastSystemEnergyAt = DateTime.MinValue;
        _micSpeakerOverlapRun = 0;
        _micSpeakerOverlapAt = DateTime.MinValue;
        _lastSpeakerTextAt = DateTime.MinValue;
        _lastSpeakerFinalAt = DateTime.MinValue;
        ResetEchoState();
        SpeakerLaneActivity.Reset();
        _candidateLastCommitAt = DateTime.MinValue;
        _speakerLastCommitAt = DateTime.MinValue;
        ClearSegmentState(SpeakerLabel.Candidate);
        ClearSegmentState(SpeakerLabel.Interviewer);
    }

    private void StartSourceProcessors()
    {
        _acousticEcho.BeginMeeting();
        _outputRoute ??= new AudioOutputRouteWatcher(_acousticEcho.SetOutputRoute);
        _outputRoute.Start();
        ConfigureEchoCancellation();
        _microphoneChunks = new SerialAudioChunkQueue();
        _systemAudioChunks = new SerialAudioChunkQueue();
        ResetPipelineLag();
        _microphoneProcessor = ProcessSourceChunksAsync(
            _microphoneChunks,
            ProcessMicrophoneChunk,
            "microphone",
            lag => RecordPipelineLag("microphone", lag));
        _systemAudioProcessor = ProcessSourceChunksAsync(
            _systemAudioChunks,
            ProcessSystemAudioChunk,
            "system audio",
            lag => RecordPipelineLag("system audio", lag));
    }

    private readonly PipelineLagMonitor _pipelineLag = new();
    private readonly object _pipelineLagGate = new();

    /// <summary>
    /// How long a chunk waited behind earlier ones before this worker reached it
    /// (macOS <c>recordPipelineLag</c>: capture-to-processing lag). Transcription
    /// cannot be faster than this, whatever the engine. Only a sustained backlog
    /// reaches the overlay, and only as a verdict change.
    /// </summary>
    private void RecordPipelineLag(string source, TimeSpan lag)
    {
        PipelineLagMonitor.Window? window;
        bool showing;
        lock (_pipelineLagGate)
        {
            window = _pipelineLag.Record(lag.TotalSeconds, DateTime.UtcNow);
            showing = _pipelineLag.IsShowingHint;
        }
        if (window is not { } closed) return;

        if (closed.IsBehind)
        {
            AppLogger.STT.Warning(
                $"Audio pipeline is {closed.Peak:F2}s behind real time ({source}). " +
                "Transcription cannot be faster than this — the worker is not keeping up with capture.");
        }
        else
        {
            AppLogger.STT.Info($"Audio pipeline lag peak {closed.Peak * 1000:F0}ms");
        }

        if (closed.VisibilityChanged)
        {
            AppLogger.STT.Info($"Falling-behind hint {(showing ? "shown" : "cleared")}");
            PipelineLagState.Shared.Set(showing);
        }
    }

    private void ResetPipelineLag()
    {
        lock (_pipelineLagGate) _pipelineLag.Reset();
        PipelineLagState.Shared.Set(false);
    }

    private void EnqueueMicrophoneChunk(AudioChunk chunk)
    {
        // Speaker-only transcript: the microphone never reaches an engine.
        if (!IsMicrophoneTranscriptionEnabled) return;
        // Muted in the call: nothing said reaches the meeting, so nothing is billed.
        if (IsMicrophoneMutedInCall(DateTime.UtcNow)) return;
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
        string sourceName,
        Action<TimeSpan> recordLag)
    {
        try
        {
            await queue.ProcessAsync(process, recordLag).ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            AppLogger.STT.Error($"{sourceName} audio processing stopped unexpectedly", ex);
            EventBus.Shared.PublishError(new ErrorEvent(
                "STT",
                $"{sourceName} audio processing failed",
                ex));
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
        ResetPipelineLag();
        _systemAudioProcessor = null;
    }

    private void StopSourceProcessorsWithoutDrain()
    {
        _acousticEcho.Reset();
        _microphoneChunks?.Complete();
        _systemAudioChunks?.Complete();
        _microphoneChunks = null;
        _systemAudioChunks = null;
        _microphoneProcessor = null;
        _systemAudioProcessor = null;
    }

    private void FinishSpeechSegment(SpeakerLabel speaker)
    {
        var audioEnd = SegmentAudioEnd(speaker);
        float[] audio = TakeBuffer(speaker);
        if (audio.Length == 0)
        {
            CommitDeferredTurnIfReady(speaker);
            return;
        }

        QueueFinalTranscription(speaker, audio, audioEnd);
        ScheduleCommit(speaker);
    }

    private void QueueBufferedFinalIfNeeded(SpeakerLabel speaker)
    {
        TurnFor(speaker).SetSpeechActive(false);
        var audioEnd = SegmentAudioEnd(speaker);
        float[] audio = TakeBuffer(speaker);
        if (audio.Length > 0)
        {
            QueueFinalTranscription(speaker, audio, audioEnd);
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

    private void QueueFinalTranscription(
        SpeakerLabel speaker,
        float[] audio,
        DateTime? audioEnd,
        string? headHypothesis = null)
    {
        var turn = TurnFor(speaker);
        long sequence = turn.BeginFinal();
        int generation = GenerationFor(speaker);

        if (turn.PendingFinalCount == 1)
        {
            EventBus.Shared.PublishTranscriptionState(
                new TranscriptionStateEvent(speaker, true, UsesCloudTranscriptionFor(speaker)));
        }

        _ = turn.Submit(sequence, headHypothesis,
            ticket => RunFinalTranscriptionAsync(new(speaker, audio, generation, audioEnd), ticket), () => { });
    }

    private readonly record struct FinalWork(SpeakerLabel Speaker, float[] Audio, int Generation, DateTime? AudioEnd);

    private async Task RunFinalTranscriptionAsync(FinalWork work, TurnFinalization.Ticket ticket)
    {
        var (speaker, audio, generation, audioEnd) = work;
        long sequence = ticket.Id;
        var result = new FinalTranscriptResult(
            string.Empty,
            0,
            WhisperService.GetCurrentLanguageCode(),
            audio.Length / (double)AppConfig.AudioSampleRate) { AudioEnd = audioEnd };

        try
        {
            var (text, confidence, language) = await TranscribeFinalAsync(speaker, audio);
            string processed = ProcessFinalText(new FinalTextInput(text));
            bool spokenStockPhrase = speaker == SpeakerLabel.Candidate && WhisperService.MicStockPhraseIsSpoken(
                audio,
                CandidateCouldBeBleed(DateTime.UtcNow - _lastSystemSpeechAt < TimeSpan.FromMilliseconds(450)));
            if (!UsesCloudTranscriptionFor(speaker) && !spokenStockPhrase && WhisperService.IsStockPhrase(processed))
            {
                AppLogger.STT.Info($"Filtered Whisper stock phrase ({processed.Length} chars)");
                processed = string.Empty;
            }
            if (processed.Length > 0)
            {
                result = new FinalTranscriptResult(
                    processed,
                    confidence,
                    language,
                    audio.Length / (double)AppConfig.AudioSampleRate) { AudioEnd = audioEnd };
            }
        }
        catch (Exception ex) when (MeetingCreditStages.CaptionsStoppedForCredits)
        {
            // One calm notice, not a red error for every refused segment.
            AppLogger.STT.Warning($"Batch transcription refused, out of credits: {ex.Message}");
            EventBus.Shared.PublishWarning(new WarningEvent("STT", MeetingCreditStages.CaptionsStoppedWarning));
        }
        catch (Exception ex)
        {
            EventBus.Shared.PublishError(new ErrorEvent("STT", ex.Message, ex));
        }
        finally
        {
            TurnFor(speaker).ApplyIfCurrent(ticket,
                () => CompleteFinalTranscription(speaker, sequence, generation, result));
        }
    }

    private void CompleteFinalTranscription(
        SpeakerLabel speaker,
        long sequence,
        int generation,
        FinalTranscriptResult result)
    {
        if (generation != GenerationFor(speaker))
        {
            // Reset establishes a new sequence space. Never feed an old final
            // into the new coordinator: a stale sequence zero could otherwise
            // advance its cursor and cause the first new sentence to be missed.
            AppLogger.STT.Debug($"{speaker}: discarded stale final segment #{sequence}");
            return;
        }

        var turn = TurnFor(speaker);
        turn.RetireHead(sequence);
        var completion = ApplyFinal(speaker, sequence, result);
        if (!string.IsNullOrWhiteSpace(completion.NewlyConfirmedText))
        {
            // A cut segment's head lands while the person is still talking: keep
            // showing what they have said since.
            string liveTail = HasBufferedAudio(speaker) ? DraftFor(speaker).Text : string.Empty;
            EventBus.Shared.PublishPartialTranscription(
                new PartialTranscriptionEvent((LiveTextPrefix(speaker) + liveTail).Trim(), speaker, true));
            AppLogger.STT.Debug($"{speaker}: final segment #{sequence} applied in capture order");
        }
        else if (completion.PendingFinalCount == 0 && string.IsNullOrWhiteSpace(turn.ConfirmedText))
        {
            // The segment was heard as nothing (a cough, a chair). Close the empty
            // turn so its start time is not inherited by the next real sentence.
            CommitPendingTurn(speaker);
            ClearStaleLiveText(speaker, completion.PendingFinalCount);
        }

        if (completion.PendingFinalCount == 0)
        {
            EventBus.Shared.PublishTranscriptionState(
                new TranscriptionStateEvent(speaker, false, UsesCloudTranscriptionFor(speaker)));
        }

        if (completion.ShouldCommitDeferred)
        {
            CommitDeferredTurnIfReady(speaker);
        }
        else if (!string.IsNullOrWhiteSpace(completion.NewlyConfirmedText))
        {
            var intent = QuestionClassifier.Shared.Analyze(turn.ConfirmedText).Intent;
            ScheduleCommit(
                speaker,
                TimeSpan.FromSeconds(PostFinalCommitDelaySeconds(new(
                    speaker == SpeakerLabel.Interviewer,
                    turn.ConfirmedText,
                    intent))));
        }
    }

    private void CommitPendingTurn(SpeakerLabel speaker, bool force = false, bool closedEarly = false)
    {
        var turn = TurnFor(speaker);
        if (force)
        {
            turn.SetSpeechActive(false);
        }

        bool resolveAsInterviewer = false;
        bool Hold(CommitAttempt candidate, TimeSpan elapsed) =>
            HoldCandidateForAttribution(candidate, elapsed, out resolveAsInterviewer);
        var attempt = turn.RequestCommit(new() { ClosedEarly = closedEarly, DetectorOnlySpeech = HasOnlyDetectorSpeech(speaker) },
            CandidateNeedsAttribution(speaker, force, closedEarly) ? Hold : null);
        if (!attempt.HasText)
        {
            if (turn.AttributionPending)
            {
                AppLogger.STT.Debug("Candidate attribution held for system-audio reconciliation");
                ScheduleCommit(speaker, TimeSpan.FromSeconds(AppConfig.SpeakerAttributionPollInterval));
            }
            else if (attempt.WasDeferred)
                AppLogger.STT.Info($"{speaker}: commit deferred while speech or final transcription is active");
            else ResetTurnTiming(speaker);
            return;
        }
        PublishCommittedTurn(speaker, attempt, resolveAsInterviewer ? SpeakerLabel.Interviewer : null);
    }

    private bool HoldCandidateForAttribution(CommitAttempt attempt, TimeSpan elapsed, out bool resolveAsInterviewer)
    {
        bool unresolvedSystemFinal = _isSpeakerSpeechActive || _speakerTurn.PendingFinalCount > 0;
        bool recentSystemActivity = DateTime.UtcNow - _lastSystemSpeechAt < TimeSpan.FromMilliseconds(450);
        var (micLevel, systemLevel) = AttributionLevels(new(
            _fluxLanes.AnyLive, _lastMicLevel, _systemAudioLevel, _candidateTurnPeakRms, _speakerTurnPeakRms));
        bool micClearlyDominant = IsMicClearlyDominantForAttribution(micLevel, systemLevel);
        bool textDistinct = !CandidateCouldBeBleed(recentSystemActivity) ||
            CandidateTurnHasOwnVoice() || CandidateTextIsDistinctFromSpeaker(attempt.Text);
        bool shouldHold = SpeakerAttributionPolicy.ShouldHoldCandidateAttribution(new(
            _systemAudioEnabled, unresolvedSystemFinal, _candidateStartedDuringSystemAudio,
            micClearlyDominant, recentSystemActivity, textDistinct, SystemSpeechOverlapsMicTurn(),
            HasCurrentSpeakerText(), elapsed.TotalSeconds, EchoAwaitsSpeakerText()));
        resolveAsInterviewer = !shouldHold && SpeakerAttributionPolicy.ShouldResolveCandidateAsInterviewer(new(
            _systemAudioEnabled, _candidateStartedDuringSystemAudio, unresolvedSystemFinal,
            micClearlyDominant, recentSystemActivity, textDistinct));
        return shouldHold;
    }

    private bool HasOnlyDetectorSpeech(SpeakerLabel speaker)
    {
        if (speaker != SpeakerLabel.Candidate || IsFluxLaneLive(speaker)) return false;
        var state = PartialStateFor(speaker);
        lock (state.Gate) return string.IsNullOrWhiteSpace(state.LastHypothesis);
    }

    private bool CandidateNeedsAttribution(SpeakerLabel speaker, bool force, bool closedEarly)
    {
        if (speaker != SpeakerLabel.Candidate) return false;
        if (force || closedEarly) return false;
        return !_candidateHoldsSpeechClearOfSpeaker || _candidateHoldsPossibleEcho;
    }

    private void CommitDeferredTurnIfReady(SpeakerLabel speaker)
    {
        if (TurnFor(speaker).DeferredCommitReady)
            CommitPendingTurn(speaker);
    }

    private void PublishCommittedTurn(
        SpeakerLabel sourceSpeaker,
        CommitAttempt attempt,
        SpeakerLabel? resolvedSpeaker = null)
    {
        var speaker = resolvedSpeaker ?? sourceSpeaker;
        CancelCommitTimer(sourceSpeaker);
        // Read before the turn's timing is reset below.
        bool couldBeBleed = sourceSpeaker == SpeakerLabel.Candidate &&
            CandidateCouldBeBleed(DateTime.UtcNow - _lastSystemSpeechAt < TimeSpan.FromMilliseconds(450));
        // Whether the user spoke in this line, and whether the mic heard the speaker
        // during it: both end with the turn's timing.
        bool userSpokeInIt = sourceSpeaker == SpeakerLabel.Candidate && _systemAudioEnabled && CandidateTurnHasOwnVoice();
        bool echoEvidence = sourceSpeaker == SpeakerLabel.Candidate && _systemAudioEnabled &&
            (couldBeBleed || _candidateHoldsPossibleEcho);
        // A line the mic heard echo in began where the user's own voice did: it was
        // stamped with the echo's start, or a burst held open since long before.
        if (echoEvidence && _candidateLastSegmentAudioEnd is null) AlignCandidateStartWithOwnVoice();
        var audioStartedAt = sourceSpeaker == SpeakerLabel.Candidate
            ? _candidateTurnStartedAt
            : _speakerTurnStartedAt;
        // The speaker's words can land only now, after the hold, on a lane that was
        // slow to open. Their sentences go and the candidate's stay: suppressing the
        // line whole lost the reply said over them.
        if (sourceSpeaker == SpeakerLabel.Candidate && _systemAudioEnabled &&
            (couldBeBleed || _candidateHoldsPossibleEcho) &&
            SpeakerAttributionPolicy.TextWithoutSpeakerBleed(attempt.Text, SpeakerTexts(DateTime.UtcNow)) is { } ownWords)
        {
            // Cut only now, after the hold, so the turn still starts where the echo
            // did. Live lanes carry no segment times to correct it with.
            if (_candidateLastSegmentAudioEnd is null &&
                SpeakerAttributionPolicy.SpeakerBleedOpensLine(attempt.Text, SpeakerTexts(DateTime.UtcNow)) &&
                audioStartedAt is { } cutStart)
            {
                audioStartedAt = _attribution.OnsetAfterEcho(cutStart);
            }
            attempt = attempt with { Text = ownWords };
            speaker = SpeakerLabel.Candidate;
        }
        ResetTurnTiming(sourceSpeaker);
        if (sourceSpeaker == SpeakerLabel.Candidate) _candidateLastCommitAt = DateTime.UtcNow;
        else _speakerLastCommitAt = DateTime.UtcNow;

        // The turn is over whether or not it is published: a stale live line
        // would otherwise keep the attribution hold thinking the speaker is
        // still mid-sentence.
        if (sourceSpeaker == SpeakerLabel.Candidate)
        {
            _lastCandidatePartial = string.Empty;
            _candidateDraft.Reset();
        }
        else
        {
            _lastSpeakerPartial = string.Empty;
            _speakerDraft.Reset();
        }

        // A final already in flight when the user turned their voice off.
        if (sourceSpeaker == SpeakerLabel.Candidate && !IsMicrophoneTranscriptionEnabled) return;

        if (IsDuplicateOfRecent(attempt.Text, sourceSpeaker, couldBeBleed, userSpokeInIt))
        {
            AppLogger.STT.Info($"Dropped duplicate {speaker} turn ({attempt.Text.Length} chars)");
            return;
        }

        if (sourceSpeaker == SpeakerLabel.Candidate && speaker == SpeakerLabel.Candidate)
        {
            SpeechConfidenceAnalyzer.Shared.Analyze(attempt.Text, attempt.DurationSeconds);
        }

        var evt = new TranscriptionEvent(
            attempt.Text,
            speaker,
            attempt.Confidence,
            attempt.Language,
            audioStartedAt ?? DateTime.UtcNow,
            CommittedTurnSource(sourceSpeaker),
            _voiceIdentities.GetValueOrDefault(sourceSpeaker), Guid.NewGuid(),
            _turnPauses.TryRemove(sourceSpeaker, out double pause) ? pause : null);
        _voiceIdentities.TryRemove(sourceSpeaker, out _);
        // The speaker's lane may deliver its words after this line is on screen.
        if (echoEvidence && speaker == SpeakerLabel.Candidate && evt.TurnId is { } suspectId)
            _echoSuspects[suspectId] = (userSpokeInIt, DateTime.UtcNow);
        if (sourceSpeaker == SpeakerLabel.Interviewer)
        {
            _lastSpeakerTextAt = DateTime.UtcNow;
            SpeakerLaneActivity.SetNewWords(false);
        }
        _lastCommittedTurn = (attempt.Text, speaker, sourceSpeaker, DateTime.UtcNow, couldBeBleed);
        EventBus.Shared.PublishTranscription(evt);
    }

    /// <summary>
    /// macOS <c>STTService</c> provenance: loopback audio is system audio; a
    /// microphone turn is only a plain microphone turn while speaker capture is
    /// running. Without it the mic may be hearing the call, so the turn is
    /// unattributed.
    /// </summary>
    internal static TranscriptSource ResolveTranscriptSource(SpeakerLabel sourceSpeaker, bool systemAudioRunning) =>
        sourceSpeaker == SpeakerLabel.Interviewer
            ? TranscriptSource.SystemAudio
            : systemAudioRunning ? TranscriptSource.Microphone : TranscriptSource.MicrophoneOnly;

    private TranscriptSource CommittedTurnSource(SpeakerLabel sourceSpeaker) =>
        ResolveTranscriptSource(sourceSpeaker, _systemAudioEnabled);

    private void ResetTurnTiming(SpeakerLabel speaker)
    {
        if (speaker == SpeakerLabel.Candidate)
        {
            _candidateTurnPeakRms = 0;
            _candidateTurnStartedAt = null;
            _candidateStartedDuringSystemAudio = false;
            _candidateTurn.EndAttributionWait();
            _candidateHoldsSpeechClearOfSpeaker = false;
            _candidateHoldsPossibleEcho = false;
            _candidateEvidenceStartedAt = null;
            _candidateProviderSpan = null;
        }
        else
        {
            _speakerTurnPeakRms = 0;
            _speakerTurnStartedAt = null;
        }
    }

    private TurnFinalization TurnFor(SpeakerLabel speaker) =>
        speaker == SpeakerLabel.Candidate ? _candidateTurn : _speakerTurn;

    private async Task DrainFinalTasksAsync()
    {
        while (true)
        {
            Task[] pending = _candidateTurn.Tasks.Concat(_speakerTurn.Tasks).ToArray();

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

        if (UsesCloudTranscriptionFor(speaker))
        {
            return await TranscribeCloudPrimaryAsync(audio, langCode, durationSeconds, rms);
        }

        var localResult = await TranscribeLocalAsync(audio, langCode);
        // macOS selectedWhisperPermitsCloudRescue is false: local Whisper
        // must not upload audio, including the Smart Saver microphone lane.
        return localResult;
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
            cloudResult = await ReconcileLanguageAsync(cloudResult, audio, isFinal: true, pinnedLocal: false);
            if (!string.IsNullOrWhiteSpace(cloudResult.Text)) return cloudResult;
            AppLogger.STT.Warning("Cloud STT returned empty text; using local fallback");
        }
        catch (Exception ex)
        {
            AppLogger.STT.Warning($"Cloud STT failed; using local fallback: {ex.Message}");
        }

        return await TranscribeLocalAsync(audio, languageCode);
    }

    private async Task<(string Text, float Confidence, string Language)> TranscribeLocalAsync(
        float[] audio,
        string languageCode)
    {
        var (text, confidence) = await _whisper.TranscribeAsync(audio);
        return await ReconcileLanguageAsync((text, confidence, languageCode), audio, isFinal: true, pinnedLocal: true);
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

    internal static bool IsMicClearlyDominantForAttribution(float micEnergy, float systemAudioLevel)
        => micEnergy > AppConfig.VadThreshold * 2.0f &&
           micEnergy > Math.Max(systemAudioLevel * 1.35f, AppConfig.SystemAudioEnergyThreshold);

    internal static bool LikelyTechnicalTranscript(string text)
    {
        if (string.IsNullOrWhiteSpace(text))
        {
            return false;
        }

        QuestionCategory category = QuestionClassifier.Shared.Analyze(text).Category;
        return category is QuestionCategory.Technical or
            QuestionCategory.SystemDesign or
            QuestionCategory.CaseStudy ||
            CoreMethods.TranscriptMentionsTechnicalTerms(text);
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


    /// <param name="couldBeBleed">For a microphone turn: whether it could be echo at
    /// all (<see cref="SpeakerAttributionPolicy.CandidateTurnCouldBeSpeakerBleed"/>).
    /// Word overlap alone deleted real answers that reuse the question's words.</param>
    private bool IsDuplicateOfRecent(string text, SpeakerLabel sourceSpeaker, bool couldBeBleed, bool userSpokeInIt = false)
    {
        if (sourceSpeaker == SpeakerLabel.Candidate && !couldBeBleed) return false;
        // A line the user spoke in is never removed whole as the speaker's echo.
        if (sourceSpeaker == SpeakerLabel.Candidate && !userSpokeInIt)
        {
            var now = DateTime.UtcNow;
            if (TranscriptSegmentReconciliation.MatchesCombined(text, _attribution.SpeakerFinalsAround(now))) return true;
            // Checked against every recent speaker sentence, not the last one:
            // the mic's single copy of a two-sentence question matched neither.
            var speakerTexts = SpeakerTexts(now);
            if (SpeakerAttributionPolicy.IsWhollySpeakerBleed(text, speakerTexts) ||
                SpeakerAttributionPolicy.IsSpeakerEchoFragment(text, speakerTexts)) return true;
        }
        if (!TryGetRecentOppositeSourceTurn(sourceSpeaker, out var previous)) return false;
        // A speaker turn duplicates a microphone turn only if that one was echo.
        if (sourceSpeaker == SpeakerLabel.Interviewer && !previous.CouldBeBleed) return false;
        if (sourceSpeaker == SpeakerLabel.Candidate && (userSpokeInIt || SpeakerAttributionPolicy.IsDistinctReply(text, previous.Text))) return false;

        bool isEnglish = WhisperService.GetCurrentLanguageCode() == "en";
        double threshold = isEnglish ? 0.65 : 0.92;
        return JaccardSimilarity(previous.Text, text) >= threshold ||
            HasEnglishFragmentContainment(text, previous.Text, isEnglish);
    }

    /// <summary>Whether the candidate's turn could be the speaker's echo at all.</summary>
    private bool CandidateCouldBeBleed(bool recentSystemActivity) =>
        SpeakerAttributionPolicy.CandidateTurnCouldBeSpeakerBleed(
            _candidateStartedDuringSystemAudio,
            recentSystemActivity,
            SpeakerAttributionPolicy.OverlapIsInTurn(_candidateTurnStartedAt, _micSpeakerOverlapAt),
            _candidateHoldsSpeechClearOfSpeaker);

    /// <summary>
    /// The mic overlapped the speaker and their lane has no words for it yet:
    /// nothing exists to compare the mic's words with.
    /// </summary>
    private bool EchoAwaitsSpeakerText() =>
        SpeakerAttributionPolicy.EchoAwaitsSpeakerText(
            _candidateTurnStartedAt, _micSpeakerOverlapAt,
            _lastSpeakerTextAt, _lastSpeakerFinalAt, _lastSystemEnergyAt);

    /// <summary>Whether the microphone said something the speaker has not.</summary>
    private bool CandidateTextIsDistinctFromSpeaker(string candidateText)
    {
        var speakerTexts = SpeakerTexts(DateTime.UtcNow);
        bool isEnglish = WhisperService.GetCurrentLanguageCode() == "en";
        return !string.IsNullOrWhiteSpace(candidateText) &&
            !SpeakerAttributionPolicy.CandidateTextMatchesSpeaker(candidateText, speakerTexts, isEnglish) &&
            SpeakerAttributionPolicy.TextWithoutSpeakerBleed(candidateText, speakerTexts) is null &&
            !SpeakerAttributionPolicy.IsWhollySpeakerBleed(candidateText, speakerTexts);
    }

    /// <summary>The speaker's turn is mid-sentence: it has live or confirmed words.</summary>
    private bool HasCurrentSpeakerText() =>
        !string.IsNullOrWhiteSpace(_lastSpeakerPartial) ||
        !string.IsNullOrWhiteSpace(_speakerTurn.ConfirmedText);

    /// <summary>
    /// Whether the speaker's current burst of speech began while the candidate was
    /// still talking. Only overlapping speech can have bled into the mic.
    /// </summary>
    private bool SystemSpeechOverlapsMicTurn()
    {
        var lastMic = _lastMicSpeechHeardAt;
        return SpeakerAttributionPolicy.SpeakerBurstOverlapsMicrophone(new(
            _systemSpeechBurstStartedAt, _lastSystemVadSpeechAt, _micSpeechBurstStartedAt,
            lastMic == DateTime.MinValue ? DateTime.UtcNow : lastMic));
    }

    /// <summary>Settings › Audio Sources › "Transcribe my voice".</summary>
    private bool IsMicrophoneTranscriptionEnabled => SpeakerAttributionPolicy.ShouldTranscribeMicrophone(
        AppPreferences.Shared.TranscribeMicrophone,
        _systemAudio.IsCapturing);

    private bool TryGetRecentOppositeSourceTurn(
        SpeakerLabel sourceSpeaker,
        out (string Text, SpeakerLabel Speaker, SpeakerLabel SourceSpeaker, DateTime Timestamp, bool CouldBeBleed) previous)
    {
        previous = default;
        if (_lastCommittedTurn is not { } candidate) return false;
        if (candidate.SourceSpeaker == sourceSpeaker) return false;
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
            SegmentLevelsFor(speaker).Clear();
            PartialStateFor(speaker).Reset();
            return copy;
        }
    }

    private PartialTranscriptionState PartialStateFor(SpeakerLabel speaker)
        => speaker == SpeakerLabel.Candidate ? _candidatePartialState : _speakerPartialState;

    private void CancelCommitTimers()
    {
        CancelCommitTimer(SpeakerLabel.Candidate);
        CancelCommitTimer(SpeakerLabel.Interviewer);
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

    private static HashSet<string> Tokenize(string text) => ComparisonTokens.Tokens(text).ToHashSet();


    public void Dispose()
    {
        Stop();
        _outputRoute?.Dispose();
        _acousticEcho.Dispose();
        // A start that failed before listening never reaches StopAsync's detach.
        DetachFluxReconnect();
    }

    private sealed class SerialAudioChunkQueue
    {
        private readonly object _gate = new();
        private readonly Queue<(AudioChunk Chunk, long EnqueuedAt)> _chunks = new();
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
                _chunks.Enqueue((chunk, Stopwatch.GetTimestamp()));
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

        public async Task ProcessAsync(Action<AudioChunk> process, Action<TimeSpan>? recordLag = null)
        {
            while (true)
            {
                await _available.WaitAsync().ConfigureAwait(false);
                while (true)
                {
                    (AudioChunk Chunk, long EnqueuedAt) next;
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
                        next = _chunks.Dequeue();
                    }
                    recordLag?.Invoke(Stopwatch.GetElapsedTime(next.EnqueuedAt));
                    process(next.Chunk);
                }
            }
        }
    }
}
