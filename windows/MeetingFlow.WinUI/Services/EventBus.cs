using System;
using System.Collections.Generic;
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

    /// <summary>AI response fully generated.</summary>
    public event Action<ResponseCompleteEvent>? OnResponseComplete;

    /// <summary>Follow-up suggestions updated after background generation completes.</summary>
    public event Action<FollowUpSuggestionsEvent>? OnFollowUpSuggestionsUpdated;

    /// <summary>Error occurred in any service.</summary>
    public event Action<ErrorEvent>? OnError;

    /// <summary>Network status changed.</summary>
    public event Action<bool>? OnNetworkStatusChanged;

    /// <summary>Speech detection state changed (VAD).</summary>
    public event Action<SpeechDetectionEvent>? OnSpeechDetection;

    /// <summary>Session lifecycle events.</summary>
    public event Action<SessionEvent>? OnSessionEvent;

    /// <summary>Manual screen capture has been requested (hotkey or button).</summary>
    public event Action? OnScreenCaptureRequested;

    /// <summary>User requested a follow-up question (interaction bubble tap).</summary>
    public event Action<string>? OnFollowUpRequested;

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

    /// <summary>Auth window open requested (from settings, deep link, etc.).</summary>
    public event Action? OnOpenAuthRequested;

    /// <summary>App is about to terminate.</summary>
    public event Action? OnAppWillTerminate;

    /// <summary>Prefetch started for a question key.</summary>
    public event Action<string>? OnPrefetchStarted;

    /// <summary>Prefetch completed for a question key (hit = was already cached).</summary>
    public event Action<string, bool>? OnPrefetchCompleted;

    // ── Publish Methods ───────────────────────────────────────

    public void PublishTranscription(TranscriptionEvent evt)
        => DispatchUI(() => OnTranscriptionComplete?.Invoke(evt));

    public void PublishPartialTranscription(PartialTranscriptionEvent evt)
        => DispatchUI(() => OnPartialTranscription?.Invoke(evt));

    public void PublishTranscriptionState(TranscriptionStateEvent evt)
        => DispatchUI(() => OnTranscriptionState?.Invoke(evt));

    public void PublishResponseStarted(Guid responseId)
        => DispatchUI(() => OnResponseGenerationStarted?.Invoke(responseId));

    public void PublishResponseToken(string token)
        => DispatchUI(() => OnResponseToken?.Invoke(token));

    public void PublishResponseComplete(ResponseCompleteEvent evt)
        => DispatchUI(() => OnResponseComplete?.Invoke(evt));

    public void PublishFollowUpSuggestionsUpdated(FollowUpSuggestionsEvent evt)
        => DispatchUI(() => OnFollowUpSuggestionsUpdated?.Invoke(evt));

    public void PublishError(ErrorEvent evt)
        => DispatchUI(() => OnError?.Invoke(evt));

    public void PublishNetworkStatus(bool isOnline)
        => DispatchUI(() => OnNetworkStatusChanged?.Invoke(isOnline));

    public void PublishSpeechDetection(SpeechDetectionEvent evt)
        => DispatchUI(() => OnSpeechDetection?.Invoke(evt));

    public void PublishSessionEvent(SessionEvent evt)
        => DispatchUI(() => OnSessionEvent?.Invoke(evt));

    public void PublishScreenCaptureRequested()
        => DispatchUI(() => OnScreenCaptureRequested?.Invoke());

    public void PublishFollowUpRequested(string text)
        => DispatchUI(() => OnFollowUpRequested?.Invoke(text));

    public void PublishScreenContextUpdated(string context)
        => DispatchUI(() => OnScreenContextUpdated?.Invoke(context));

    public void PublishCodeAnalysisComplete(bool containsCode)
        => DispatchUI(() => OnCodeAnalysisComplete?.Invoke(containsCode));

    public void PublishUsageWarning(double percent)
        => DispatchUI(() => OnUsageWarning?.Invoke(percent));

    public void PublishNetworkQualityChanged(NetworkQualityTier tier)
        => DispatchUI(() => OnNetworkQualityChanged?.Invoke(tier));

    public void PublishMemoryPressureChanged(MemoryPressureLevel level)
        => DispatchUI(() => OnMemoryPressureChanged?.Invoke(level));

    public void PublishSpeechStarted()
        => DispatchUI(() => OnSpeechStarted?.Invoke());

    public void PublishSpeechEnded(double durationSeconds)
        => DispatchUI(() => OnSpeechEnded?.Invoke(durationSeconds));

    public void PublishAudioLevel(float rms)
        => DispatchUI(() => OnAudioLevel?.Invoke(rms));

    public void PublishSystemAudioLevel(float rms)
        => DispatchUI(() => OnSystemAudioLevel?.Invoke(rms));

    public void PublishAudioPitchReady(float pitch)
        => DispatchUI(() => OnAudioPitchReady?.Invoke(pitch));

    public void PublishOverlayToggleRequested()
        => DispatchUI(() => OnOverlayToggleRequested?.Invoke());

    public void PublishSettingsOpenRequested(string? tab = null)
        => DispatchUI(() => OnSettingsOpenRequested?.Invoke(tab));

    public void PublishNewSessionRequested()
        => DispatchUI(() => OnNewSessionRequested?.Invoke());

    public void PublishOpenAuthRequested()
        => DispatchUI(() => OnOpenAuthRequested?.Invoke());

    public void PublishAppWillTerminate()
        => DispatchUI(() => OnAppWillTerminate?.Invoke());

    public void PublishPrefetchStarted(string questionKey)
        => DispatchUI(() => OnPrefetchStarted?.Invoke(questionKey));

    public void PublishPrefetchCompleted(string questionKey, bool hit)
        => DispatchUI(() => OnPrefetchCompleted?.Invoke(questionKey, hit));

    // ── Dispatcher ────────────────────────────────────────────

    private static void DispatchUI(Action action)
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
    string DetectedLanguage = "en");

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
    IReadOnlyList<string>? ReasoningHints = null);

/// <summary>Follow-up suggestions refreshed after the main response completes.</summary>
public record FollowUpSuggestionsEvent(
    Guid ResponseId,
    IReadOnlyList<string> Suggestions);

/// <summary>An error from any service layer.</summary>
public record ErrorEvent(
    string Source,
    string Message,
    Exception? Exception = null);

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
