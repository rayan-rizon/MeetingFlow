using System;
using System.Collections.Generic;

namespace MeetingFlow.WinUI.Services;

public enum InterviewPreflightState
{
    Ready,
    Limited,
    NeedsAttention,
}

public sealed record InterviewPreflightCheck(
    string Title,
    string Detail,
    InterviewPreflightState State);

public sealed record InterviewPreflightSnapshot(IReadOnlyList<InterviewPreflightCheck> Checks)
{
    public InterviewPreflightState OverallState
    {
        get
        {
            foreach (var check in Checks)
                if (check.State == InterviewPreflightState.NeedsAttention)
                    return InterviewPreflightState.NeedsAttention;
            foreach (var check in Checks)
                if (check.State == InterviewPreflightState.Limited)
                    return InterviewPreflightState.Limited;
            return InterviewPreflightState.Ready;
        }
    }

    public string StatusLabel => OverallState switch
    {
        InterviewPreflightState.Ready => "Ready for interview",
        InterviewPreflightState.Limited => "Ready with limitations",
        _ => "Needs attention before you start",
    };
}

/// <summary>
/// Non-invasive start checks. It never opens a capture stream, requests a
/// permission dialog, or consumes credits; actual capture remains the final
/// authority when the user confirms the start.
/// </summary>
public static class InterviewPreflightService
{
    public static InterviewPreflightSnapshot Current()
    {
        var checks = new List<InterviewPreflightCheck>
        {
            new(
                "Microphone",
                "Windows will verify the default capture endpoint when the interview starts.",
                InterviewPreflightState.Limited),
            new(
                "Interview audio",
                AppPreferences.Shared.EnableSystemAudio
                    ? "System-audio capture is enabled; the selected endpoint will be checked on start."
                    : "System-audio capture is off; interviewer audio may be unavailable.",
                AppPreferences.Shared.EnableSystemAudio
                    ? InterviewPreflightState.Ready
                    : InterviewPreflightState.Limited),
            new(
                "Transcription",
                UsesLocalDraftLane()
                    ? (UsesCloudInterviewerLane()
                        ? (WhisperState.Shared.IsModelReady
                            ? "Smart Saver: microphone uses local Whisper; interviewer audio uses Nova-3 credits."
                            : "Smart Saver is selected; local Whisper is still loading.")
                        : (WhisperState.Shared.IsModelReady
                            ? "On-device Whisper is ready · no credits."
                            : "Whisper is still loading; the first turn may be delayed."))
                    : "Cloud transcription is selected · uses credits.",
                UsesLocalDraftLane() && WhisperState.Shared.IsModelReady
                    ? InterviewPreflightState.Ready
                    : InterviewPreflightState.Limited),
            new(
                "Internet",
                NetworkMonitor.Shared.IsConnected
                    ? (NetworkMonitor.Shared.LastLatencyMs > 0
                        ? $"Online · {NetworkMonitor.Shared.LastLatencyMs} ms."
                        : "Online · latency not measured yet.")
                    : "Reconnect before using cloud AI responses.",
                NetworkMonitor.Shared.IsConnected
                    ? (NetworkMonitor.Shared.LastLatencyMs >= 300 ? InterviewPreflightState.Limited : InterviewPreflightState.Ready)
                    : InterviewPreflightState.NeedsAttention),
            new(
                "AI response",
                SupabaseService.Shared.IsAuthenticated && SubscriptionService.Shared.CanStartBillableRequest
                    ? "Account and available credits are ready."
                    : "Sign in or resolve the current usage limit before starting.",
                SupabaseService.Shared.IsAuthenticated && SubscriptionService.Shared.CanStartBillableRequest
                    ? InterviewPreflightState.Ready
                    : InterviewPreflightState.NeedsAttention),
            new(
                "Screen context",
                "Optional · use the capture control after starting if you need code context.",
                InterviewPreflightState.Limited),
        };

        return new InterviewPreflightSnapshot(checks);
    }

    private static bool UsesLocalDraftLane() =>
        !string.Equals(AppPreferences.Shared.TranscriptionRoutingMode, "cloud_quality", StringComparison.OrdinalIgnoreCase);

    private static bool UsesCloudInterviewerLane() =>
        string.Equals(AppPreferences.Shared.TranscriptionRoutingMode, "smart_saver", StringComparison.OrdinalIgnoreCase);

}
