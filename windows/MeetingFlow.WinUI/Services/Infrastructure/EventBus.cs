using System;
using System.Collections.Generic;
using System.Threading.Tasks;
using Microsoft.UI.Dispatching;
using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Typed pub/sub event bus for decoupled communication between services.
/// Port of EventBus.swift (macOS). WinUI 3 version.
///
/// All events are dispatched on the DispatcherQueue thread to ensure
/// UI-safe property updates.
/// </summary>
public sealed class EventBus
{
    // ── Singleton ─────────────────────────────────────────────
    public static readonly EventBus Shared = new();
    private EventBus() { }

    /// <summary>Capture the main DispatcherQueue on first use from the UI thread.</summary>
    private static DispatcherQueue? _dispatcher;
    public static void Initialize(DispatcherQueue dispatcher) => _dispatcher = dispatcher;

    // ── Events ────────────────────────────────────────────────

    /// <summary>Fired when a complete transcription turn is ready.</summary>
    public event Action<TranscriptionEvent>? OnTranscriptionComplete;

    /// <summary>Partial/live transcription text updates.</summary>
    public event Action<PartialTranscriptionEvent>? OnPartialTranscription;

    /// <summary>Transcription actively processing (spinner state).</summary>
    public event Action<TranscriptionStateEvent>? OnTranscriptionState;

    /// <summary>AI response generation started.</summary>
    public event Action<Guid>? OnResponseGenerationStarted;

    /// <summary>AI streaming token received.</summary>
    public event Action<string>? OnResponseToken;
    /// <summary>The full normalized preview of the streaming answer; replaces, not appends.</summary>
    public event Action<string>? OnResponseStreamText;
    /// <summary>Speaker capture was interrupted, recovered or given up on; status pills re-read it.</summary>
    public event Action? OnSystemAudioStateChanged;
    public void PublishSystemAudioStateChanged() => DispatchUI(() => OnSystemAudioStateChanged?.Invoke());

    /// <summary>AI response fully generated.</summary>
    public event Action<ResponseCompleteEvent>? OnResponseComplete;

    /// <summary>Follow-up suggestions updated after background generation completes.</summary>
    public event Action<FollowUpSuggestionsEvent>? OnFollowUpSuggestionsUpdated;

    /// <summary>User requested a retry of the last failed AI response.</summary>
    public event Action? OnRetryLastResponseRequested;
    public event Action? OnTranscriptionConfigurationChanged;
    public void PublishTranscriptionConfigurationChanged()
        => DispatchUI(() => OnTranscriptionConfigurationChanged?.Invoke());
    public event Action<Guid?>? OnExplicitReplyRequested;
    public event Action<string?>? OnReplyRoutingNotice;
    public void PublishExplicitReplyRequested(Guid? turnId = null) => DispatchUI(() => OnExplicitReplyRequested?.Invoke(turnId));
    public void PublishReplyRoutingNotice(string? message) => DispatchUI(() => OnReplyRoutingNotice?.Invoke(message));

    /// <summary>The active meeting has been quiet long enough to request contextual suggestions.</summary>
    public event Action? OnSilenceSuggestionsRequested;

    /// <summary>Contextual reply/question suggestions for a prolonged-silence state.</summary>
    public event Action<SilenceSuggestionsEvent>? OnSilenceSuggestionsUpdated;

    /// <summary>Error occurred in any service.</summary>
    public event Action<ErrorEvent>? OnError;

    /// <summary>Recoverable degraded-mode warning from a service.</summary>
    public event Action<WarningEvent>? OnWarning;
    public event Action? OnLiveTranscriptionRestored;

    /// <summary>Network status changed.</summary>
    public event Action<bool>? OnNetworkStatusChanged;

    /// <summary>Speech detection state changed (VAD).</summary>
    public event Action<SpeechDetectionEvent>? OnSpeechDetection;

    /// <summary>Session lifecycle events.</summary>
    public event Action<SessionEvent>? OnSessionEvent;
    public event Action<Guid, string, bool>? OnSpeakerLabelChanged;
    public void PublishSpeakerLabel(Guid turnId, string name, bool allVoice) => DispatchUI(() => OnSpeakerLabelChanged?.Invoke(turnId, name, allVoice));

    /// <summary>Manual screen capture has been requested (hotkey or button).</summary>
    public event Action? OnScreenCaptureRequested;

    /// <summary>User requested a follow-up question (interaction bubble tap).</summary>
    public event Action<string>? OnFollowUpRequested;

    /// <summary>User requested a focused rewrite of the current AI response.</summary>
    public event Action<IntentResponseRequest>? OnIntentResponseRequested;
    /// <summary>The user fixed misheard words in the question; answer the corrected text.</summary>
    public event Action<string>? OnQuestionCorrectionRequested;
    /// <summary>A question typed into the overlay before any answer exists.</summary>
    public event Action<string>? OnTypedQuestionRequested;
    /// <summary>A question about a selected screen area: (question, JPEG base64).</summary>
    public event Action<string, string>? OnImageQuestionRequested;
    public event Action<bool>? OnIntentGenerationStateChanged;
    public event Action<Guid>? OnAlternativesRequested;
    public event Action<AlternativesEvent>? OnAlternativesUpdated;

    /// <summary>Screen context text updated after a successful capture analysis.</summary>
    public event Action<string>? OnScreenContextUpdated;

    /// <summary>Code analysis complete; bool indicates whether code was detected.</summary>
    public event Action<bool>? OnCodeAnalysisComplete;

    /// <summary>Usage warning when approaching monthly limits (0.8, 0.9, 1.0).</summary>
    public event Action<double>? OnUsageWarning;

    /// <summary>Network quality tier changed (good/fair/poor/offline).</summary>
    public event Action<NetworkQualityTier>? OnNetworkQualityChanged;

    /// <summary>Memory pressure level changed.</summary>
    public event Action<MemoryPressureLevel>? OnMemoryPressureChanged;

    /// <summary>Speech started (VAD detected speech onset).</summary>
    public event Action? OnSpeechStarted;

    /// <summary>Speech ended with duration in seconds.</summary>
    public event Action<double>? OnSpeechEnded;

    /// <summary>Audio level (RMS) for UI meters.</summary>
    public event Action<float>? OnAudioLevel;

    /// <summary>System audio level (RMS) for speaker detection meters.</summary>
    public event Action<float>? OnSystemAudioLevel;

    /// <summary>Audio pitch data for confidence coach.</summary>
    public event Action<float>? OnAudioPitchReady;

    /// <summary>Overlay toggle requested (hotkey or system event).</summary>
    public event Action? OnOverlayToggleRequested;

    /// <summary>Settings open requested with optional tab name.</summary>
    public event Action<string?>? OnSettingsOpenRequested;

    /// <summary>New session requested.</summary>
    public event Action? OnNewSessionRequested;

    /// <summary>
    /// Meeting start/stop requested from the overlay's Start/Stop button.
    /// The App composition root owns the MeetingSessionService and handles this.
    /// </summary>
    public event Action<bool>? OnMeetingToggleRequested;
    public event Action? OnMeetingPauseRequested;

    /// <summary>
    /// Start pressed on a calendar event or reminder. Unlike <see cref="OnMeetingToggleRequested"/>, the
    /// overlay may be hidden or minimized, so the App brings the bar back first (macOS: ControlBarView
    /// <c>.startMeetingRequested</c>).
    /// </summary>
    public event Action? OnCalendarMeetingStartRequested;

    /// <summary>Auth window open requested (from settings, deep link, etc.).</summary>
    public event Action? OnOpenAuthRequested;

    /// <summary>App is about to terminate.</summary>
    public event Action? OnAppWillTerminate;

    /// <summary>Prefetch started for a question key.</summary>
    public event Action<string>? OnPrefetchStarted;

    /// <summary>Prefetch completed for a question key (hit = was already cached).</summary>
    public event Action<string, bool>? OnPrefetchCompleted;

    /// <summary>Fired when a session report is ready to display in the overlay.</summary>
    public event Action<MeetingReportModel>? OnMeetingReportReady;
    public event Action<MeetingReportModel>? OnFinalizeMeetingNotesRequested;
    public void PublishFinalizeMeetingNotesRequested(MeetingReportModel report)
        => DispatchUI(() => OnFinalizeMeetingNotesRequested?.Invoke(report));

    /// <summary>
    /// AI insights for a just-finished report started loading, arrived, or failed
    /// (macOS <c>MeetingReportService.isLoadingInsights / insightsError</c>).
    /// </summary>
    public event Action<MeetingInsightsUpdate>? OnMeetingInsightsChanged;

    // ── Publish Methods ───────────────────────────────────────

    public void PublishTranscription(TranscriptionEvent evt)
        => DispatchUI(() => OnTranscriptionComplete?.Invoke(evt));

    /// <summary>Publishes an interim/partial transcription result.</summary>
    public void PublishPartialTranscription(PartialTranscriptionEvent evt)
        => DispatchUI(() => OnPartialTranscription?.Invoke(evt));

    /// <summary>Publishes a change in the transcription engine state.</summary>
    public void PublishTranscriptionState(TranscriptionStateEvent evt)
        => DispatchUI(() => OnTranscriptionState?.Invoke(evt));

    /// <summary>Notifies that an AI response generation has started.</summary>
    public void PublishResponseStarted(Guid responseId)
        => DispatchUI(() => OnResponseGenerationStarted?.Invoke(responseId));

    /// <summary>Publishes an AI response token as it streams in.</summary>
    public void PublishResponseToken(string token)
        => DispatchUI(() => OnResponseToken?.Invoke(token));

    /// <summary>
    /// Publishes the whole markdown-stripped preview of the answer streamed so
    /// far (macOS <c>setStreamingText</c>). The overlay displays this rather than
    /// concatenating raw deltas, so bold markers and list prefixes never flash.
    /// </summary>
    public void PublishResponseStreamText(string previewText)
        => DispatchUI(() => OnResponseStreamText?.Invoke(previewText));

    /// <summary>Publishes the final complete AI response.</summary>
    public void PublishResponseComplete(ResponseCompleteEvent evt)
        => DispatchUI(() => OnResponseComplete?.Invoke(evt));

    /// <summary>Publishes newly generated follow-up suggestions.</summary>
    public void PublishFollowUpSuggestionsUpdated(FollowUpSuggestionsEvent evt)
        => DispatchUI(() => OnFollowUpSuggestionsUpdated?.Invoke(evt));

    /// <summary>Requests the same last failed interviewer turn again.</summary>
    public void PublishRetryLastResponseRequested()
        => DispatchUI(() => OnRetryLastResponseRequested?.Invoke());

    /// <summary>Esc: stop the answer being written. The overlay keeps what has streamed.</summary>
    public event Action? OnStopAnswerRequested;
    public void PublishStopAnswerRequested()
        => DispatchUI(() => OnStopAnswerRequested?.Invoke());

    public void PublishSilenceSuggestionsRequested()
        => DispatchUI(() => OnSilenceSuggestionsRequested?.Invoke());

    public void PublishSilenceSuggestionsUpdated(SilenceSuggestionsEvent evt)
        => DispatchUI(() => OnSilenceSuggestionsUpdated?.Invoke(evt));

    /// <summary>Publishes an error from any subsystem.</summary>
    public void PublishError(ErrorEvent evt)
        => DispatchUI(() => OnError?.Invoke(evt));

    /// <summary>Publishes a recoverable warning without presenting a fatal error state.</summary>
    public void PublishWarning(WarningEvent evt)
        => DispatchUI(() => OnWarning?.Invoke(evt));

    /// <summary>Every live lane that fell back to batch is streaming again.</summary>
    public void PublishLiveTranscriptionRestored()
        => DispatchUI(() => OnLiveTranscriptionRestored?.Invoke());

    /// <summary>Publishes a change in network connectivity status.</summary>
    public void PublishNetworkStatus(bool isOnline)
        => DispatchUI(() => OnNetworkStatusChanged?.Invoke(isOnline));

    /// <summary>Publishes a VAD speech detection event.</summary>
    public void PublishSpeechDetection(SpeechDetectionEvent evt)
        => DispatchUI(() => OnSpeechDetection?.Invoke(evt));

    /// <summary>Publishes a session lifecycle state change (e.g. Started, Stopped).</summary>
    public void PublishSessionEvent(SessionEvent evt)
        => DispatchUI(() => OnSessionEvent?.Invoke(evt));

    /// <summary>Triggered when user initiates a manual screen capture.</summary>
    public void PublishScreenCaptureRequested()
        => DispatchUI(() => OnScreenCaptureRequested?.Invoke());

    /// <summary>Triggered when user requests elaboration/follow-up on a topic.</summary>
    public void PublishFollowUpRequested(string text)
        => DispatchUI(() => OnFollowUpRequested?.Invoke(text));

    public void PublishAlternativesRequested(Guid responseId) => DispatchUI(() => OnAlternativesRequested?.Invoke(responseId));
    public void PublishAlternativesUpdated(AlternativesEvent state) => DispatchUI(() => OnAlternativesUpdated?.Invoke(state));

    public void PublishIntentGenerationState(bool running) => DispatchUI(() => OnIntentGenerationStateChanged?.Invoke(running));

    public void PublishIntentResponseRequested(string intent, string? displayedAnswer = null, Guid responseId = default)
        => DispatchUI(() => OnIntentResponseRequested?.Invoke(new(intent, displayedAnswer, responseId)));

    public void PublishQuestionCorrectionRequested(string corrected) => DispatchUI(() => OnQuestionCorrectionRequested?.Invoke(corrected));

    public void PublishTypedQuestionRequested(string question) => DispatchUI(() => OnTypedQuestionRequested?.Invoke(question));

    public void PublishImageQuestionRequested(string question, string imageBase64) => DispatchUI(() => OnImageQuestionRequested?.Invoke(question, imageBase64));

    /// <summary>Publishes extracted screen context text from OCR/Vision.</summary>
    public void PublishScreenContextUpdated(string context)
        => DispatchUI(() => OnScreenContextUpdated?.Invoke(context));

    /// <summary>Publishes the result of code analysis on the current screen.</summary>
    public void PublishCodeAnalysisComplete(bool containsCode)
        => DispatchUI(() => OnCodeAnalysisComplete?.Invoke(containsCode));

    /// <summary>Publishes a warning when user approaches API tier limits.</summary>
    public void PublishUsageWarning(double percent)
        => DispatchUI(() => OnUsageWarning?.Invoke(percent));

    /// <summary>Publishes a change in measured network quality.</summary>
    public void PublishNetworkQualityChanged(NetworkQualityTier tier)
        => DispatchUI(() => OnNetworkQualityChanged?.Invoke(tier));

    /// <summary>Publishes a memory pressure warning from the OS.</summary>
    public void PublishMemoryPressureChanged(MemoryPressureLevel level)
        => DispatchUI(() => OnMemoryPressureChanged?.Invoke(level));

    /// <summary>Triggered when VAD detects the start of speech.</summary>
    public void PublishSpeechStarted()
        => DispatchUI(() => OnSpeechStarted?.Invoke());

    /// <summary>Triggered when VAD detects the end of speech.</summary>
    public void PublishSpeechEnded(double durationSeconds)
        => DispatchUI(() => OnSpeechEnded?.Invoke(durationSeconds));

    /// <summary>Publishes raw audio RMS levels for microphone input.</summary>
    public void PublishAudioLevel(float rms)
        => DispatchUI(() => OnAudioLevel?.Invoke(rms));

    /// <summary>Publishes system audio RMS levels (e.g., meeting audio).</summary>
    public void PublishSystemAudioLevel(float rms)
        => DispatchUI(() => OnSystemAudioLevel?.Invoke(rms));

    /// <summary>Publishes audio pitch data for Confidence Coach analysis.</summary>
    public void PublishAudioPitchReady(float pitch)
        => DispatchUI(() => OnAudioPitchReady?.Invoke(pitch));

    /// <summary>Triggered to toggle the main overlay window visibility.</summary>
    public void PublishOverlayToggleRequested()
        => DispatchUI(() => OnOverlayToggleRequested?.Invoke());

    /// <summary>Triggered to open the Settings window, optionally to a specific tab.</summary>
    public void PublishSettingsOpenRequested(string? tab = null)
        => DispatchUI(() => OnSettingsOpenRequested?.Invoke(tab));

    /// <summary>Triggered to quickly start a new meeting session.</summary>
    public void PublishNewSessionRequested()
        => DispatchUI(() => OnNewSessionRequested?.Invoke());

    /// <summary>Request the App to start (true) or stop (false) the meeting session.</summary>
    public void PublishMeetingToggleRequested(bool start)
        => DispatchUI(() => OnMeetingToggleRequested?.Invoke(start));

    public void PublishCalendarMeetingStartRequested()
        => DispatchUI(() => OnCalendarMeetingStartRequested?.Invoke());

    public void PublishMeetingPauseRequested()
        => DispatchUI(() => OnMeetingPauseRequested?.Invoke());

    /// <summary>Triggered when authentication is required.</summary>
    public void PublishOpenAuthRequested()
        => DispatchUI(() => OnOpenAuthRequested?.Invoke());

    /// <summary>Triggered when the application is shutting down.</summary>
    public void PublishAppWillTerminate()
        => DispatchUI(() => OnAppWillTerminate?.Invoke());

    /// <summary>Triggered when prefetching an initial hint/answer begins.</summary>
    public void PublishPrefetchStarted(string questionKey)
        => DispatchUI(() => OnPrefetchStarted?.Invoke(questionKey));

    /// <summary>Triggered when prefetching finishes (hit indicates cache hit vs network).</summary>
    public void PublishPrefetchCompleted(string questionKey, bool hit)
        => DispatchUI(() => OnPrefetchCompleted?.Invoke(questionKey, hit));

    /// <summary>Publishes a completed session report for display in the overlay.</summary>
    public void PublishMeetingReportReady(MeetingReportModel report)
        => DispatchUI(() => OnMeetingReportReady?.Invoke(report));

    public void PublishMeetingInsightsChanged(MeetingInsightsUpdate update)
        => DispatchUI(() => OnMeetingInsightsChanged?.Invoke(update));

    // ── Dispatcher ────────────────────────────────────────────

    /// <summary>
    /// Await a dispatcher action behind previously queued transcript events.
    /// Used by shutdown before snapshotting session history; queueing an action
    /// without awaiting it can save a report before the last final is committed.
    /// </summary>
    internal static Task DispatchUIAsync(Action action)
    {
        if (_dispatcher is not { } dispatcher || dispatcher.HasThreadAccess)
        {
            action();
            return Task.CompletedTask;
        }
        var completion = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        if (!dispatcher.TryEnqueue(() =>
        {
            try { action(); completion.TrySetResult(); }
            catch (Exception ex) { completion.TrySetException(ex); }
        }))
            completion.TrySetException(new InvalidOperationException("The UI dispatcher is unavailable during session shutdown."));
        return completion.Task;
    }

    internal static void DispatchUI(Action action)
    {
        if (_dispatcher is { } dq)
        {
            if (dq.HasThreadAccess)
                action();
            else
                dq.TryEnqueue(() => action());
        }
        else
        {
            // No dispatcher available (unit tests, console) — call directly
            action();
        }
    }
}

// ── Event Types ───────────────────────────────────────────────

/// <summary>A complete transcription turn ready for AI processing.</summary>
public record TranscriptionEvent(
    string Text,
    SpeakerLabel Speaker,
    float Confidence,
    string DetectedLanguage = "en",
    DateTime? AudioStartedAt = null,
    TranscriptSource Source = TranscriptSource.Microphone,
    string? SpeakerIdentityId = null,
    Guid? TurnId = null,
    // Silence before the turn on the live provider's clock, when it reports one.
    double? PauseBefore = null);

/// <summary>Live partial transcription update.</summary>
public record PartialTranscriptionEvent(
    string Text,
    SpeakerLabel Speaker,
    bool IsInterimResult);

/// <summary>Indicates if transcription is actively running behind the scenes.</summary>
public record TranscriptionStateEvent(
    SpeakerLabel Speaker,
    bool IsTranscribing,
    bool IsCloudProcessing);

/// <summary>AI response completed.</summary>
public record ResponseCompleteEvent(
    Guid ResponseId,
    string FullText,
    string QuestionCategory,
    double LatencyMs,
    int EstimatedInputTokens,
    int EstimatedOutputTokens,
    IReadOnlyList<string> AlternativeTexts,
    IReadOnlyList<string> FollowUpSuggestions,
    IReadOnlyList<string>? ReasoningHints = null,
    bool IsRefinement = false,
    // The answer to a continued question: it takes the place of the answer its
    // first half got, rather than adding a second one.
    bool ReplacesPrevious = false);

/// <summary>Follow-up suggestions refreshed after the main response completes.</summary>
public record FollowUpSuggestionsEvent(
    Guid ResponseId,
    IReadOnlyList<string> Suggestions);

public record SilenceSuggestionsEvent(IReadOnlyList<string> Suggestions);

/// <summary>An error from any service layer.</summary>
public record ErrorEvent(
    string Source,
    string Message,
    Exception? Exception = null);

/// <summary>A recoverable degraded-mode warning from a service layer.</summary>
public record WarningEvent(
    string Source,
    string Message);

/// <summary>VAD speech detection state change.</summary>
public record SpeechDetectionEvent(
    bool IsSpeechActive,
    SpeakerLabel Speaker,
    float Energy);

/// <summary>Session lifecycle event.</summary>
public record SessionEvent(SessionEventType Type);

/// <summary>Memory pressure levels for resource management.</summary>
public enum MemoryPressureLevel
{
    Normal,
    Warning,
    Critical
}

public record AlternativesEvent(Guid ResponseId, bool IsLoading, IReadOnlyList<string> Texts, string? Error = null);

/// <summary>State of the paid AI-insights request for a finished meeting report.</summary>
public record MeetingInsightsUpdate(MeetingReportModel Report, bool IsLoading, string? Error = null);

public record IntentResponseRequest(string Intent, string? DisplayedAnswer, Guid ResponseId);
