using System;
using System.Collections.Generic;
using System.Linq;

namespace MeetingFlow.WinUI.Services;

/// <summary>What a running microphone capture is recording from (macOS <c>ActiveInput</c>).</summary>
public sealed record ActiveMicrophone(bool Pinned, string Id)
{
    /// <summary>WASAPI capture opened on the system default, which it does not follow once open.</summary>
    public static ActiveMicrophone FollowingDefault(string id) => new(false, id);

    /// <summary>Capture opened on one specific endpoint.</summary>
    public static ActiveMicrophone PinnedTo(string id) => new(true, id);
}

/// <summary>
/// When and how to bring a microphone back after the audio route changes: a
/// headset connecting or disconnecting, a USB mic pulled out. Mirrors
/// <c>MicrophoneRouting.shouldReopen</c>, <c>MicrophoneRecoveryPolicy</c> and
/// <c>MicrophoneRestartLimiter</c> in macOS <c>MicrophoneRouting.swift</c>.
///
/// Pure, so every plug / unplug case is tested without audio hardware.
/// </summary>
public static class MicrophoneRecoveryPolicy
{
    /// <summary>Seconds before each attempt to reopen a lost microphone: quick at first, then spaced out.</summary>
    public static readonly IReadOnlyList<double> Delays = new double[] { 1, 2, 4, 8, 15, 15, 15, 15, 15, 15 };

    /// <summary>Failures in a row before anything is reported. A short blip stays silent.</summary>
    public const int FailuresBeforeWarning = 3;

    /// <summary>Wait after a route event so the burst a connecting headset produces is handled once.</summary>
    public const double SettleSeconds = 1;

    /// <summary>
    /// A capture that delivers no buffers at all for this long has lost its device.
    /// Longer than macOS (5 s): WASAPI can hold packets back on a muted endpoint,
    /// and a needless restart is itself an audible gap.
    /// </summary>
    public const double StaleInputSeconds = 10;

    public static double? DelaySeconds(int attempt) =>
        attempt >= 1 && attempt <= Delays.Count ? Delays[attempt - 1] : null;

    /// <summary>
    /// Whether the running capture should be reopened, given what the system
    /// would choose right now. Comparing against the live choice, instead of
    /// reacting to every event, keeps a headset that connects, disconnects and
    /// reconnects from restarting the microphone each time.
    /// </summary>
    /// <param name="active">What is open now.</param>
    /// <param name="defaultId">The system default capture endpoint, or null mid-switch.</param>
    /// <param name="chosenId">The endpoint routing would record from instead of the default, or null.</param>
    public static bool ShouldReopen(ActiveMicrophone active, string? defaultId, string? chosenId)
    {
        if (chosenId is not null) return !(active.Pinned && active.Id == chosenId);
        // No default at all (mid-switch): nothing better to open yet.
        if (defaultId is null) return false;
        // Pinned to the endpoint that has become the default: already right.
        if (active.Pinned && active.Id == defaultId) return false;
        return !(!active.Pinned && active.Id == defaultId);
    }

    /// <summary>
    /// Failures that retrying cannot fix: Windows microphone privacy access was
    /// turned off. Retrying would only repeat the failure ten times.
    /// </summary>
    public static bool IsPermanentFailure(Exception ex) =>
        ex is UnauthorizedAccessException ||
        (ex is System.Runtime.InteropServices.COMException com && com.HResult == unchecked((int)0x80070005));
}

/// <summary>
/// Stops a route-change recovery from turning into a loop: restarting the
/// microphone can itself change the route, and every restart is an audible gap.
/// </summary>
public sealed class MicrophoneRestartLimiter
{
    public static readonly TimeSpan Window = TimeSpan.FromSeconds(60);
    public const int MaximumRestarts = 3;

    private readonly List<DateTime> _restarts = new();

    public bool AllowRestart(DateTime? now = null)
    {
        var at = now ?? DateTime.UtcNow;
        _restarts.RemoveAll(restart => at - restart >= Window);
        if (_restarts.Count >= MaximumRestarts) return false;
        _restarts.Add(at);
        return true;
    }

    public void Reset() => _restarts.Clear();
}

/// <summary>
/// Speaker (loopback) recovery: how long to wait before each rebuild, and when the
/// capture no longer matches the playback device. Mirrors macOS
/// <c>SystemAudioCaptureRetryPolicy</c> and the tap's route check.
/// </summary>
public static class SystemAudioRecoveryPolicy
{
    /// <summary>
    /// Early attempts are quick so a normal headset switch costs little speaker
    /// audio; later ones are spaced out for a Bluetooth output that takes several
    /// seconds to settle. Three attempts (3.5 s) gave up on exactly that.
    /// </summary>
    public static readonly IReadOnlyList<double> Delays = new double[] { 0.5, 1, 2, 4, 8, 15, 15, 15 };

    public static double? DelaySeconds(int attempt) =>
        attempt >= 1 && attempt <= Delays.Count ? Delays[attempt - 1] : null;

    /// <summary>
    /// Whether the default playback endpoint is no longer the one the capture was
    /// built against. No endpoint right now (mid-switch) is not a change yet.
    /// </summary>
    public static bool OutputChanged(string? boundId, string? currentId) =>
        currentId is not null && currentId != boundId;
}

/// <summary>
/// What Settings says about audio routing (macOS <c>OutputRouting</c> and <c>InputSummary</c>).
/// Pure, so the rules are tested without hardware.
/// </summary>
public static class AudioRouteSummaryPolicy
{
    /// <summary>PKEY_AudioEndpoint_FormFactor values: Headphones and Headset.</summary>
    public const uint HeadphonesFormFactor = 3;
    public const uint HeadsetFormFactor = 5;

    /// <summary>Bluetooth output, or an endpoint Windows classifies as headphones or a headset.</summary>
    public static bool IsHeadphones(uint? formFactor, bool isBluetooth) =>
        isBluetooth || formFactor is HeadphonesFormFactor or HeadsetFormFactor;

    /// <summary>
    /// Whether the meeting records a different microphone than the one selected. The headset stays the
    /// selection; the built-in mic is what the Bluetooth swap records so the headset keeps playing in
    /// high quality. A picked microphone is both selected and recorded, so no note.
    /// </summary>
    public static bool RecordsAnotherMicrophone(string? pickedId, string? recordingId) =>
        recordingId is not null && recordingId != pickedId;
}
