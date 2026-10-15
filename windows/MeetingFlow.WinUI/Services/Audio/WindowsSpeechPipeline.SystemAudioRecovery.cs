using System;
using System.Threading;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Keeps speaker (loopback) capture alive through the interruptions Windows
/// produces: the render endpoint being invalidated, or the default output
/// switching (headphones plugged in or out). Mirrors the bounded recovery in
/// macOS <c>AppDelegate.scheduleSystemAudioRecovery</c>; without it an
/// interviewer who stops coming through the speakers ended the transcript for
/// the rest of the meeting with no message at all.
/// </summary>
internal sealed partial class WindowsSpeechPipeline
{
    private CancellationTokenSource? _systemAudioRecoveryCts;
    private int _systemAudioRestartAttempt;
    private volatile bool _systemAudioWanted;

    /// <summary>Same bounded schedule as macOS: 0.5 s, 1 s, 2 s, then give up.</summary>
    internal const int SystemAudioMaxRecoveryAttempts = 3;

    internal static double? SystemAudioRecoveryDelaySeconds(int attempt) =>
        attempt >= 1 && attempt <= SystemAudioMaxRecoveryAttempts
            ? Math.Pow(2, attempt - 1) * 0.5
            : null;

    private void AttachSystemAudioRecovery()
    {
        _systemAudio.OnUnexpectedStop -= HandleUnexpectedSystemAudioStop;
        _systemAudio.OnUnexpectedStop += HandleUnexpectedSystemAudioStop;
    }

    private void DetachSystemAudioRecovery()
    {
        _systemAudio.OnUnexpectedStop -= HandleUnexpectedSystemAudioStop;
        _systemAudioWanted = false;
        _systemAudioRestartAttempt = 0;
        CancellationTokenSource? cts = Interlocked.Exchange(ref _systemAudioRecoveryCts, null);
        cts?.Cancel();
        cts?.Dispose();
    }

    /// <summary>
    /// Start or stop speaker capture while a meeting is running (the Settings
    /// popover switch; macOS <c>startSystemAudioCapture</c> /
    /// <c>stopSystemAudioCapture</c>). Streaming lanes depend on whether the
    /// speaker lane exists, so they are reopened the same way a lease renewal
    /// reopens them.
    /// </summary>
    internal async Task SetSystemAudioEnabledAsync(bool enabled)
    {
        if (!IsListening || _isStopping) return;

        CancellationTokenSource? pending = Interlocked.Exchange(ref _systemAudioRecoveryCts, null);
        pending?.Cancel();
        pending?.Dispose();
        _systemAudioRestartAttempt = 0;

        if (enabled)
        {
            if (_systemAudio.IsCapturing) return;
            bool started = await TryStartSystemAudioAsync().ConfigureAwait(false);
            _systemAudioWanted = started;
            _systemAudioEnabled = started;
            if (!started)
            {
                EventBus.Shared.PublishWarning(new WarningEvent("SystemAudio", "Speaker audio could not start. Check the selected playback device."));
                EventBus.Shared.PublishSystemAudioStateChanged();
                return;
            }
            AppLogger.Audio.Info("System audio capture started mid-meeting");
        }
        else
        {
            _systemAudioWanted = false;
            _systemAudioEnabled = false;
            _systemAudio.Stop();
            AppLogger.Audio.Info("System audio capture stopped mid-meeting");
        }

        EventBus.Shared.PublishSystemAudioStateChanged();
        if (UsesFlux)
        {
            await DisconnectFluxLanesAsync(refreshUsage: false).ConfigureAwait(false);
            if (IsListening && !_isStopping) await ConnectFluxLanesAsync().ConfigureAwait(false);
        }
    }

    private void HandleUnexpectedSystemAudioStop(string reason)
    {
        if (!IsListening || _isStopping || !_systemAudioWanted) return;

        AppLogger.Audio.Warning($"System audio interrupted; scheduling recovery: {reason}");
        // A default-device change leaves the old tap running on the wrong endpoint,
        // so always rebuild from a stopped state.
        _systemAudio.Stop();
        _systemAudioEnabled = false;
        EventBus.Shared.PublishWarning(new WarningEvent("SystemAudio", "Speaker audio stopped. Meeting Flow is reconnecting."));
        EventBus.Shared.PublishSystemAudioStateChanged();
        ScheduleSystemAudioRecovery();
    }

    private void ScheduleSystemAudioRecovery()
    {
        _systemAudioRestartAttempt++;
        if (SystemAudioRecoveryDelaySeconds(_systemAudioRestartAttempt) is not { } delay)
        {
            AppLogger.Audio.Error($"System audio recovery exhausted after {SystemAudioMaxRecoveryAttempts} attempts");
            // Given up: no longer "reconnecting". The user toggles System Audio to retry.
            _systemAudioWanted = false;
            EventBus.Shared.PublishWarning(new WarningEvent(
                "SystemAudio",
                "System audio stopped. Toggle System Audio in Settings to retry."));
            EventBus.Shared.PublishSystemAudioStateChanged();
            return;
        }

        var cts = new CancellationTokenSource();
        CancellationTokenSource? previous = Interlocked.Exchange(ref _systemAudioRecoveryCts, cts);
        previous?.Cancel();
        previous?.Dispose();
        _ = RecoverSystemAudioAsync(delay, cts.Token);
    }

    private async Task RecoverSystemAudioAsync(double delaySeconds, CancellationToken cancellationToken)
    {
        try
        {
            await Task.Delay(TimeSpan.FromSeconds(delaySeconds), cancellationToken).ConfigureAwait(false);
            if (!IsListening || _isStopping || !_systemAudioWanted) return;

            if (await TryStartSystemAudioAsync().ConfigureAwait(false))
            {
                _systemAudioEnabled = true;
                _systemAudioRestartAttempt = 0;
                AppLogger.Audio.Info("System audio capture recovered");
                EventBus.Shared.PublishSystemAudioStateChanged();
                return;
            }

            ScheduleSystemAudioRecovery();
        }
        catch (OperationCanceledException)
        {
            // The meeting ended, paused, or a newer attempt replaced this one.
        }
        catch (Exception ex)
        {
            AppLogger.Audio.Warning($"System audio recovery attempt failed: {ex.Message}");
            ScheduleSystemAudioRecovery();
        }
    }
}
