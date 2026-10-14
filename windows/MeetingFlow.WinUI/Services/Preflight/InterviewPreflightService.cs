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
        var microphone = MicrophoneCheck();
        var interviewAudio = InterviewAudioCheck();
        bool online = NetworkMonitor.Shared.IsConnected;
        int latencyMs = NetworkMonitor.Shared.LastLatencyMs;
        bool aiReady = SupabaseService.Shared.IsAuthenticated && SubscriptionService.Shared.CanStartBillableRequest;
        bool screenContext = ScreenContextAvailable();

        var checks = new List<InterviewPreflightCheck>
        {
            microphone,
            interviewAudio,
            new(
                "Transcription",
                UsesLocalDraftLane()
                    ? (UsesCloudInterviewerLane()
                        ? (WhisperState.Shared.IsModelReady
                            ? "Local microphone · Soniox speaker credits."
                            : "Smart Saver is selected; local Whisper is still loading.")
                        : (WhisperState.Shared.IsModelReady
                            ? "On-device Whisper is ready · no credits."
                            : "Whisper is still loading; the first turn may be delayed."))
                    : "Cloud transcription is selected · uses credits.",
                UsesLocalDraftLane() && WhisperState.Shared.IsModelReady
                    ? InterviewPreflightState.Ready
                    : InterviewPreflightState.Limited),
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
            new(
                "AI access",
                aiReady
                    ? "Account and credits ready · model checked when needed"
                    : "Account or available credits need attention",
                aiReady ? InterviewPreflightState.Ready : InterviewPreflightState.Limited),
            new(
                "Screen context",
                screenContext ? "Optional context capture ready" : "Optional · screen capture is unavailable on this device",
                screenContext ? InterviewPreflightState.Ready : InterviewPreflightState.Limited),
        };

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
            return new("Microphone", "Allow microphone access in Windows Settings › Privacy & security", InterviewPreflightState.NeedsAttention);
        }

        return ActiveEndpointCount(NAudio.CoreAudioApi.DataFlow.Capture) switch
        {
            0 => new("Microphone", "No microphone found. Connect or enable one in Windows Sound settings", InterviewPreflightState.NeedsAttention),
            < 0 => new("Microphone", "Default microphone is checked on start", InterviewPreflightState.Limited),
            _ => new("Microphone", "Microphone detected", InterviewPreflightState.Ready),
        };
    }

    private static InterviewPreflightCheck InterviewAudioCheck()
    {
        if (!AppPreferences.Shared.EnableSystemAudio)
        {
            return new("Interview audio", "System-audio capture is off", InterviewPreflightState.Limited);
        }

        return ActiveEndpointCount(NAudio.CoreAudioApi.DataFlow.Render) == 0
            ? new("Interview audio", "No speaker output is available to capture the other speaker", InterviewPreflightState.NeedsAttention)
            : new("Interview audio", "System audio can be captured", InterviewPreflightState.Ready);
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

    private static bool ScreenContextAvailable()
    {
        try { return Windows.Graphics.Capture.GraphicsCaptureSession.IsSupported(); }
        catch { return false; }
    }

    private static bool UsesLocalDraftLane() =>
        !string.Equals(AppPreferences.Shared.TranscriptionRoutingMode, "cloud_quality", StringComparison.OrdinalIgnoreCase);

    private static bool UsesCloudInterviewerLane() =>
        string.Equals(AppPreferences.Shared.TranscriptionRoutingMode, "smart_saver", StringComparison.OrdinalIgnoreCase);

}
