using System;
using System.Threading;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Compatibility facade for the Windows runtime.
/// Owns orchestration only; STT and response work live in dedicated services.
/// </summary>
public sealed class MeetingSessionService : IDisposable
{
    private readonly CredentialService _credentials;
    private readonly NetworkMonitor _networkMonitor;
    private readonly WhisperService _whisper;
    private readonly WindowsSpeechPipeline _speechPipeline;
    private readonly WindowsResponseManager _responseManager;
    private readonly SemaphoreSlim _lifecycleLock = new(1, 1);
    private string? _runningTranscriptionConfiguration;
    private static string TranscriptionConfiguration => $"{AppPreferences.Shared.TranscriptionRoutingMode}:{AppPreferences.Shared.TranscriptionEngine}:{AppPreferences.Shared.EnableSystemAudio}:{AppPreferences.Shared.TranscribeMicrophone}";

    public event Action<string>? OnTranscription;
    public event Action<string>? OnPartialTranscription;
    public event Action<string>? OnResponseToken;
    public event Action<string>? OnResponseComplete;
    public event Action<string>? OnError;
    public event Action<string>? OnStatusChange;

    public MeetingSessionService()
        : this(
            new AudioCaptureService(),
            new SystemAudioService(),
            new WhisperService(),
            new CredentialService(),
            NetworkMonitor.Shared)
    {
    }

    public MeetingSessionService(
        AudioCaptureService microphone,
        SystemAudioService systemAudio,
        WhisperService whisper,
        CredentialService credentials,
        NetworkMonitor networkMonitor)
    {
        _credentials = credentials;
        _networkMonitor = networkMonitor;
        _whisper = whisper;
        _speechPipeline = new WindowsSpeechPipeline(microphone, systemAudio, whisper);
        _responseManager = new WindowsResponseManager(credentials, networkMonitor);

        EventBus.Shared.OnTranscriptionComplete += HandleTranscription;
        EventBus.Shared.OnPartialTranscription += HandlePartialTranscription;
        EventBus.Shared.OnResponseToken += HandleResponseToken;
        EventBus.Shared.OnResponseComplete += HandleResponseComplete;
        EventBus.Shared.OnRetryLastResponseRequested += HandleRetryLastResponseRequested;
        EventBus.Shared.OnStopAnswerRequested += HandleStopAnswerRequested;
        EventBus.Shared.OnExplicitReplyRequested += HandleExplicitReplyRequested;
        EventBus.Shared.OnTranscriptionConfigurationChanged += RefreshTranscriptionConfiguration;
        EventBus.Shared.OnFinalizeMeetingNotesRequested += _responseManager.FinalizeMeetingNotes;
        EventBus.Shared.OnIntentResponseRequested += HandleIntentResponseRequested;
        EventBus.Shared.OnQuestionCorrectionRequested += HandleQuestionCorrectionRequested;
        EventBus.Shared.OnTypedQuestionRequested += HandleTypedQuestionRequested;
        EventBus.Shared.OnImageQuestionRequested += HandleImageQuestionRequested;
        EventBus.Shared.OnAlternativesRequested += HandleAlternativesRequested;
        EventBus.Shared.OnSilenceSuggestionsRequested += HandleSilenceSuggestionsRequested;
        EventBus.Shared.OnError += HandleError;
        EventBus.Shared.OnSessionEvent += HandleSessionEvent;
        EventBus.Shared.OnMemoryPressureChanged += HandleMemoryPressure;
    }

    /// <summary>macOS: critical pressure releases the on-device speech model; the next turn reloads it lazily.</summary>
    private void HandleMemoryPressure(MemoryPressureLevel level)
    {
        if (level != MemoryPressureLevel.Critical) return;
        _ = Task.Run(async () =>
        {
            try { await _whisper.UnloadAsync(); }
            catch (Exception ex) { AppLogger.STT.Warning($"Whisper unload under memory pressure failed: {ex.Message}"); }
        });
    }

    public bool IsPaused { get; private set; }
    public bool IsRunning => _speechPipeline.IsListening || IsPaused;
    public bool IsListening => IsRunning;
    public bool IsMicrophoneCapturing => _speechPipeline.IsMicrophoneCapturing;
    public bool IsSystemAudioCapturing => _speechPipeline.IsSystemAudioCapturing;
    public bool IsMicrophonePausedForCallMute => _speechPipeline.IsMicrophonePausedForCallMute;

    /// <summary>Drafts the follow-up email through ai-proxy (metered like the notes).</summary>
    internal Task<string> GenerateFollowUpEmailAsync(string prompt, CancellationToken cancellationToken) =>
        _responseManager.GenerateFollowUpEmailAsync(prompt, cancellationToken);

    /// <summary>Muted in the call app: close the microphone lane (see MeetingDetectionService).</summary>
    public void SetMicrophoneMutedInCall(bool muted) =>
        _speechPipeline.SetMicrophoneMutedInCall(muted && !IsPaused, DateTime.UtcNow);
    public bool IsSystemAudioReconnecting => _speechPipeline.IsSystemAudioReconnecting;
    public bool IsSessionActive => IsRunning;

    /// <summary>Apply the System Audio switch to a meeting that is already running.</summary>
    public Task SetSystemAudioEnabledAsync(bool enabled) =>
        IsPaused ? Task.CompletedTask : _speechPipeline.SetSystemAudioEnabledAsync(enabled);
    public int QuestionsAnswered => _responseManager.QuestionsAnswered;
    public double SessionCost => _responseManager.SessionCost;



    public async Task InitializeAsync(Action<double>? progress = null)
    {
        // Whisper is also the native draft and safety fallback lane for Nova-3
        // and Flux. macOS prepares Apple Speech for the same reason: a cloud
        // socket that is still handshaking or has dropped must never turn into
        // an empty live transcript or an unusable local fallback.
        await _whisper.InitializeAsync(progress);
    }

    /// <summary>Pre-warm the Whisper model (macOS parity — Neural Engine warm-up at launch).</summary>
    public Task RetryOfflineModelAsync(bool repairDownload = false) => Task.Run(() => _whisper.InitializeAsync(retry: true, repairDownload: repairDownload));

    public Task WarmUpAsync() => _speechPipeline.WarmUpAsync();

    public async Task StartSessionAsync(bool enableSystemAudio = false)
    {
        await _lifecycleLock.WaitAsync();
        try
        {
            if (IsRunning)
            {
                return;
            }

            if (!SupabaseService.Shared.IsAuthenticated)
            {
                var message = "Sign in to start a session.";
                OnError?.Invoke(message);
                EventBus.Shared.PublishError(new ErrorEvent("Session", message));
                EventBus.Shared.PublishSessionEvent(new SessionEvent(SessionEventType.Stopped));
                return;
            }

            // macOS enableStealthForMeetingStart: hide the overlay from the share
            // before the first caption or answer can appear.
            if (AppPreferences.Shared.StealthOnMeetingStart && !AppPreferences.Shared.StealthMode)
            {
                AppPreferences.Shared.StealthMode = true;
                AppLogger.Core.Info("Stealth Mode turned on for meeting start");
            }

            try
            {
                await InitializeAsync();
                _networkMonitor.CheckConnectivity();
                _responseManager.BeginSession();
                await _speechPipeline.StartAsync(enableSystemAudio || AppPreferences.Shared.EnableSystemAudio);
                _runningTranscriptionConfiguration = TranscriptionConfiguration;
                SubscriptionService.Shared.IsLiveMeetingActive = true;
                MicrophoneMuteMonitor.Shared.Start(Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread());
                EventBus.Shared.PublishSessionEvent(new SessionEvent(SessionEventType.Started));
                // macOS MeetingWarmupService: run the server's admission checks and prime
                // the prompt cache now, so an account problem shows at the start of the
                // meeting instead of as a failed first answer.
                MeetingWarmupService.Shared.Start(
                    () => ConversationContextManager.Shared.BuildSystemInstruction(ProfileManager.Shared.ActiveProfile));
            }
            catch (Exception ex)
            {
                var message = ErrorPresentation.Message(ex, "Couldn’t start the meeting. Check microphone access and audio devices in Windows Settings, then try again.");
                OnError?.Invoke(message);
                EventBus.Shared.PublishError(new ErrorEvent("SessionStartup", message, ex));
                EventBus.Shared.PublishSessionEvent(new SessionEvent(SessionEventType.Stopped));
            }
        }
        finally
        {
            _lifecycleLock.Release();
        }
    }

    public async Task<string?> StopSessionAsync()
    {
        await _lifecycleLock.WaitAsync();
        try
        {
            if (!IsRunning) return null;

            await _speechPipeline.StopAsync().ConfigureAwait(false);
            IsPaused = false;
            MeetingWarmupService.Shared.Reset();
            SubscriptionService.Shared.IsLiveMeetingActive = false;
            string? notice = null;
            await EventBus.DispatchUIAsync(() =>
            {
                MicrophoneMuteMonitor.Shared.Stop();
                EventBus.Shared.PublishSessionEvent(new SessionEvent(SessionEventType.Stopped));

                // All queued finals have updated history before this snapshot.
                var profile = ProfileManager.Shared.ActiveProfile;
                var report = _responseManager.SaveAndReset(profile.ProfileName, profile.Role, profile.Industry);
                notice = ReportNotice(report);
            }).ConfigureAwait(false);
            return notice;
        }
        finally
        {
            _lifecycleLock.Release();
        }
    }

    private static string? ReportNotice((int Turns, int Captures) report) => report switch
    {
        (0, 0) => "No speech captured",
        (0, _) => "No speech captured · screen-only report",
        _ => null,
    };

    /// <summary>
    /// Stops the session without synchronously blocking the WinUI dispatcher.
    /// Callers must await this method so capture shutdown can complete its own
    /// dispatcher work instead of deadlocking behind a blocked UI thread.
    /// </summary>
    public Task StopSession() => StopSessionAsync();

    /// <summary>Close capture and paid streaming lanes without ending the meeting or its context.</summary>
    private void RefreshTranscriptionConfiguration() => _ = ReconfigureTranscriptionAsync();

    private async Task ReconfigureTranscriptionAsync() {
        await _lifecycleLock.WaitAsync();
        try {
            if (!IsRunning || IsPaused || _runningTranscriptionConfiguration == TranscriptionConfiguration) return;
            AppLogger.STT.Info("Reconfiguring live transcription after settings change");
            await _speechPipeline.StopAsync();
            _speechPipeline.Reset();
            await _speechPipeline.StartAsync(AppPreferences.Shared.EnableSystemAudio);
            _runningTranscriptionConfiguration = TranscriptionConfiguration;
        } catch (Exception ex) {
            IsPaused = true;
            EventBus.Shared.PublishError(new ErrorEvent("TranscriptionConfiguration", ex.Message, ex));
            EventBus.Shared.PublishSessionEvent(new SessionEvent(SessionEventType.Paused));
        } finally { _lifecycleLock.Release(); }
    }

    public async Task TogglePauseAsync()
    {
        await _lifecycleLock.WaitAsync();
        try
        {
            if (!IsRunning) return;
            if (IsPaused)
            {
                // Start only the audio lanes. BeginSession would lose the follow-up context.
                await _speechPipeline.StartAsync(AppPreferences.Shared.EnableSystemAudio);
                _runningTranscriptionConfiguration = TranscriptionConfiguration;
                IsPaused = false;
                MicrophoneMuteMonitor.Shared.Start(Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread());
                EventBus.Shared.PublishSessionEvent(new SessionEvent(SessionEventType.Resumed));
            }
            else
            {
                // StopAsync detaches capture, closes billed sockets and drains the last spoken turn.
                // It does not save/reset the response manager or publish a meeting Stopped event.
                await _speechPipeline.StopAsync();
                _speechPipeline.Reset();
                IsPaused = true;
                MicrophoneMuteMonitor.Shared.Stop();
                EventBus.Shared.PublishSessionEvent(new SessionEvent(SessionEventType.Paused));
            }
        }
        catch (Exception ex)
        {
            EventBus.Shared.PublishError(new ErrorEvent("MeetingPause", ex.Message, ex));
            EventBus.Shared.PublishSessionEvent(new SessionEvent(IsPaused ? SessionEventType.Paused : SessionEventType.Resumed));
        }
        finally { _lifecycleLock.Release(); }
    }

    public Action ClearHistoryWithUndo()
    {
        var restore = _responseManager.CaptureHistoryUndo();
        ClearHistory();
        return restore;
    }

    public void ClearHistory()
    {
        var profile = ProfileManager.Shared.ActiveProfile;
        _responseManager.SaveAndReset(profile.ProfileName, profile.Role, profile.Industry);
        _speechPipeline.Reset();
        if (IsRunning) _responseManager.BeginSession();
        EventBus.Shared.PublishSessionEvent(new SessionEvent(SessionEventType.Cleared));
    }

    public void Dispose()
    {
        EventBus.Shared.OnTranscriptionComplete -= HandleTranscription;
        EventBus.Shared.OnPartialTranscription -= HandlePartialTranscription;
        EventBus.Shared.OnResponseToken -= HandleResponseToken;
        EventBus.Shared.OnResponseComplete -= HandleResponseComplete;
        EventBus.Shared.OnRetryLastResponseRequested -= HandleRetryLastResponseRequested;
        EventBus.Shared.OnStopAnswerRequested -= HandleStopAnswerRequested;
        EventBus.Shared.OnExplicitReplyRequested -= HandleExplicitReplyRequested;
        EventBus.Shared.OnTranscriptionConfigurationChanged -= RefreshTranscriptionConfiguration;
        EventBus.Shared.OnFinalizeMeetingNotesRequested -= _responseManager.FinalizeMeetingNotes;
        EventBus.Shared.OnIntentResponseRequested -= HandleIntentResponseRequested;
        EventBus.Shared.OnQuestionCorrectionRequested -= HandleQuestionCorrectionRequested;
        EventBus.Shared.OnTypedQuestionRequested -= HandleTypedQuestionRequested;
        EventBus.Shared.OnImageQuestionRequested -= HandleImageQuestionRequested;
        EventBus.Shared.OnAlternativesRequested -= HandleAlternativesRequested;
        EventBus.Shared.OnSilenceSuggestionsRequested -= HandleSilenceSuggestionsRequested;
        EventBus.Shared.OnError -= HandleError;
        EventBus.Shared.OnSessionEvent -= HandleSessionEvent;
        EventBus.Shared.OnMemoryPressureChanged -= HandleMemoryPressure;

        _speechPipeline.Dispose();
        MicrophoneMuteMonitor.Shared.Stop();
        _responseManager.Dispose();
        _whisper.Dispose();
        _lifecycleLock.Dispose();
    }

    /// <summary>A turn is handled without awaiting it; a fault there used to vanish with the answer it was writing.</summary>
    private async Task HandleTurnLoggingFaultsAsync(TranscriptionEvent evt)
    {
        try { await _responseManager.HandleTurnAsync(evt); }
        catch (Exception ex) { AppLogger.AI.Error($"Turn handling failed: {ex.Message}", ex); }
    }

    private void HandleTranscription(TranscriptionEvent evt)
    {
        OnTranscription?.Invoke(evt.Text);
        _ = HandleTurnLoggingFaultsAsync(evt);
        OnStatusChange?.Invoke(evt.Speaker == SpeakerLabel.Interviewer ? "Generating response..." : "Listening...");
    }

    private void HandlePartialTranscription(PartialTranscriptionEvent evt)
    {
        OnPartialTranscription?.Invoke(evt.Text);
        _responseManager.HandlePartialTranscription(evt);
    }

    private void HandleResponseToken(string token)
    {
        OnResponseToken?.Invoke(token);
    }

    private void HandleResponseComplete(ResponseCompleteEvent evt)
    {
        OnResponseComplete?.Invoke(evt.FullText);
        OnStatusChange?.Invoke("Listening...");
    }

    private void HandleRetryLastResponseRequested()
    {
        _responseManager.RetryLastFailedResponse();
    }

    private void HandleStopAnswerRequested() => _responseManager.StopGenerating();

    private async void HandleExplicitReplyRequested(Guid? turnId) => await _responseManager.RequestReplyAsync(turnId);

    private async void HandleQuestionCorrectionRequested(string corrected) => await _responseManager.CorrectQuestionAsync(corrected);

    private async void HandleTypedQuestionRequested(string question) => await _responseManager.AnswerTypedQuestionAsync(question);

    private async void HandleImageQuestionRequested(string question, string imageBase64) => await _responseManager.AskAboutImageAsync(question, imageBase64);

    private void HandleAlternativesRequested(Guid responseId) => _responseManager.GenerateAlternatives(responseId);

    private void HandleIntentResponseRequested(IntentResponseRequest request)
    {
        _responseManager.GenerateIntentResponse(request.Intent, request.DisplayedAnswer, request.ResponseId);
    }

    private void HandleSilenceSuggestionsRequested()
    {
        if (IsPaused || !IsRunning) return;
        _responseManager.GenerateSilenceSuggestions();
    }

    private void HandleError(ErrorEvent evt)
    {
        OnError?.Invoke(evt.Message);
    }

    private void HandleSessionEvent(SessionEvent evt)
    {
        switch (evt.Type)
        {
            case SessionEventType.Started:
                OnStatusChange?.Invoke("Listening...");
                break;
            case SessionEventType.Stopped:
                OnStatusChange?.Invoke("Stopped");
                break;
            case SessionEventType.Cleared:
                OnStatusChange?.Invoke("New session");
                break;
        }
    }
}
