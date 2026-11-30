using System;
using System.Collections.Generic;

namespace MeetingFlow.WinUI.Services;

public enum InterviewPreflightState
{
    Ready,
    /// <summary>Not known yet (the account is still loading). Neutral: it neither warns nor blocks.</summary>
    Checking,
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
        InterviewPreflightState.Ready or InterviewPreflightState.Checking => "Ready for meeting",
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
    public static InterviewPreflightSnapshot Current(ShortcutConflictSnapshot? shortcutConflicts = null)
    {
        var microphone = MicrophoneCheck();
        var interviewAudio = InterviewAudioCheck();
        bool online = NetworkMonitor.Shared.IsConnected;
        int latencyMs = NetworkMonitor.Shared.LastLatencyMs;
        bool aiReady = SupabaseService.Shared.IsAuthenticated && SubscriptionService.Shared.CanStartBillableRequest;
        // Plan and usage load after launch; until then "no credits" is a guess, not a finding.
        bool aiChecking = !aiReady && SupabaseService.Shared.IsAuthenticated
            && (!SubscriptionService.Shared.HasLoadedInitialData || SubscriptionService.Shared.IsLoading);

        var checks = new List<InterviewPreflightCheck>
        {
            microphone,
            interviewAudio,
            new(
                "Transcription",
                UsesLocalDraftLane()
                    ? OfflineModelResources.SetupDetail(WhisperState.Shared.Phase, WhisperState.Shared.FailureMessage, UsesCloudInterviewerLane())
                    : online ? "Live cloud captions · uses credits" : "Waiting for an internet connection",
                UsesLocalDraftLane()
                    ? (WhisperState.Shared.IsModelReady ? InterviewPreflightState.Ready
                        : OfflineModelResources.IsPreparing(WhisperState.Shared.Phase) ? InterviewPreflightState.Checking : InterviewPreflightState.Limited)
                    : (online ? InterviewPreflightState.Ready : InterviewPreflightState.NeedsAttention)),
            // macOS: a latency that has not been measured yet is the app's own
            // outstanding work, not a limitation of the user's setup, so "Online"
            // is Ready rather than an orange "limited" on every launch.
            new(
                "Internet",
                !online
                    ? "Reconnect before using AI responses"
                    : latencyMs > 0 ? $"Online · {latencyMs} ms" : "Online",
                !online
                    ? InterviewPreflightState.NeedsAttention
                    : latencyMs >= 300 ? InterviewPreflightState.Limited : InterviewPreflightState.Ready),
            // An account or credit problem limits the meeting but must not block
            // starting it (macOS reports this as limited, not needs-attention).
            aiChecking
                ? new("AI access", "Checking your account and credits…", InterviewPreflightState.Checking)
                : new(
                    "AI access",
                    aiReady
                        ? "Account and credits ready · model checked when needed"
                        : "Answers may not arrive — sign in or add credits",
                    aiReady ? InterviewPreflightState.Ready : InterviewPreflightState.Limited),
        };

        var conflicts = shortcutConflicts ?? ShortcutConflictService.Shared.Current;
        if (conflicts.HasConflicts)
        {
            checks.Add(new(
                "Shortcuts",
                conflicts.PreflightDetail(),
                InterviewPreflightState.Limited));
        }

        return new InterviewPreflightSnapshot(checks);
    }

    /// <summary>
    /// Mirrors the macOS permission check: a microphone that is switched off for
    /// apps, or missing altogether, needs attention before the meeting starts.
    /// Never opens a stream or shows a permission prompt.
    /// </summary>
    private static InterviewPreflightCheck MicrophoneCheck()
    {
        if (IsMicrophoneBlockedByPrivacySetting())
        {
            return new("Microphone", "Allow access in System Settings", InterviewPreflightState.NeedsAttention);
        }

        return ActiveEndpointCount(NAudio.CoreAudioApi.DataFlow.Capture) switch
        {
            0 => new("Microphone", "No microphone available — check Sound settings", InterviewPreflightState.NeedsAttention),
            < 0 => new("Microphone", "Permission will be requested when you start", InterviewPreflightState.Limited),
            _ => new("Microphone", "Permission granted", InterviewPreflightState.Ready),
        };
    }

    private static InterviewPreflightCheck InterviewAudioCheck()
    {
        return ActiveEndpointCount(NAudio.CoreAudioApi.DataFlow.Render) == 0
            ? new("Speaker audio", "No speaker output available to hear the other speaker", InterviewPreflightState.NeedsAttention)
            : new("Speaker audio", "System audio can be captured", InterviewPreflightState.Ready);
    }

    /// <summary>Active audio endpoints of one direction, or -1 when they cannot be listed.</summary>
    internal static int ActiveEndpointCount(NAudio.CoreAudioApi.DataFlow flow)
    {
        try
        {
            using var enumerator = new NAudio.CoreAudioApi.MMDeviceEnumerator();
            return enumerator.EnumerateAudioEndPoints(flow, NAudio.CoreAudioApi.DeviceState.Active).Count;
        }
        catch
        {
            return -1;
        }
    }

    /// <summary>Windows' "Let apps access your microphone" master switch (per user, then per device).</summary>
    internal static bool IsMicrophoneBlockedByPrivacySetting()
    {
        const string path = @"Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone";
        try
        {
            foreach (var hive in new[] { Microsoft.Win32.Registry.CurrentUser, Microsoft.Win32.Registry.LocalMachine })
            {
                using var key = hive.OpenSubKey(path);
                if (key?.GetValue("Value") is string value &&
                    string.Equals(value, "Deny", StringComparison.OrdinalIgnoreCase))
                {
                    return true;
                }
            }
        }
        catch
        {
            // Unreadable policy: treat as not blocked and let the start report it.
        }
        return false;
    }

    private static bool UsesLocalDraftLane() =>
        !string.Equals(AppPreferences.Shared.TranscriptionRoutingMode, "cloud_quality", StringComparison.OrdinalIgnoreCase);

    private static bool UsesCloudInterviewerLane() =>
        string.Equals(AppPreferences.Shared.TranscriptionRoutingMode, "smart_saver", StringComparison.OrdinalIgnoreCase);

}
