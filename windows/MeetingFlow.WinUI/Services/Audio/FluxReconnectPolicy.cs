using System;

namespace MeetingFlow.WinUI.Services;

/// <summary>Why the reconnect burst stopped trying.</summary>
internal enum FluxGiveUp
{
    /// <summary>Waits for the network to come back.</summary>
    Offline,
    /// <summary>Waits for credits to be added.</summary>
    OutOfCredits,
    /// <summary>Nothing will say the provider is back, so it keeps retrying slowly.</summary>
    ProviderUnavailable,
}

/// <summary>
/// When a live lane that fell back to batch tries to stream again. macOS parity:
/// <c>STTService.scheduleStreamingReconnect</c> and <c>streamingGiveUp</c>.
///
/// A dropped lane used to stay on batch for the rest of the meeting, so one
/// network blip cost every later caption its live speed. Retry quickly a few
/// times first (blips, a relay restart). Going online and adding credits each
/// restart the burst on their own; a provider outage has no such signal, so it
/// gets one attempt a minute, and a failed one lands back here.
///
/// One schedule serves every lane: two lanes that drop together reconnect on the
/// same attempt instead of spending the burst twice.
/// </summary>
internal sealed class FluxReconnectPolicy
{
    internal static readonly TimeSpan[] BurstDelays =
        [TimeSpan.FromSeconds(1.5), TimeSpan.FromSeconds(4), TimeSpan.FromSeconds(10)];

    /// <summary>Between single retries once the burst is spent on a provider outage.</summary>
    internal static readonly TimeSpan SlowRetryDelay = TimeSpan.FromSeconds(60);

    private readonly object _gate = new();
    private int _attempts;
    private bool _pending;
    private FluxGiveUp? _gaveUpFor;

    internal FluxGiveUp? GaveUpFor
    {
        get { lock (_gate) { return _gaveUpFor; } }
    }

    /// <summary>
    /// Reserve the next retry and return its delay, or null when nothing should be
    /// scheduled: a retry is already pending, or the burst is spent and only the
    /// network or a top-up can bring the lane back.
    /// </summary>
    internal TimeSpan? Next(bool isOnline, bool outOfCredits)
    {
        lock (_gate)
        {
            if (_pending) return null;
            TimeSpan delay;
            if (_attempts < BurstDelays.Length)
            {
                delay = BurstDelays[_attempts++];
                _gaveUpFor = null;
            }
            else
            {
                _gaveUpFor = !isOnline ? FluxGiveUp.Offline
                    : outOfCredits ? FluxGiveUp.OutOfCredits
                    : FluxGiveUp.ProviderUnavailable;
                if (_gaveUpFor != FluxGiveUp.ProviderUnavailable) return null;
                delay = SlowRetryDelay;
            }
            _pending = true;
            return delay;
        }
    }

    /// <summary>The pending retry is running (or was cancelled); another may be reserved.</summary>
    internal void Release()
    {
        lock (_gate) { _pending = false; }
    }

    /// <summary>A lane is streaming again: the next drop starts a fresh burst.</summary>
    internal void Succeeded()
    {
        lock (_gate)
        {
            _attempts = 0;
            _gaveUpFor = null;
        }
    }

    /// <summary>
    /// The network came back or credits were added. Returns true, with a fresh
    /// burst, when that is what the lanes were waiting for.
    /// </summary>
    internal bool Restart(FluxGiveUp cause)
    {
        lock (_gate)
        {
            if (_gaveUpFor != cause) return false;
            _attempts = 0;
            _gaveUpFor = null;
            return true;
        }
    }

    /// <summary>A new meeting, or the pipeline stopped.</summary>
    internal void Reset()
    {
        lock (_gate)
        {
            _attempts = 0;
            _pending = false;
            _gaveUpFor = null;
        }
    }

    /// <summary>The per-lane fallback banners, which a lane that streams again takes down.</summary>
    internal static bool IsLaneFallbackWarning(string? message) =>
        message is not null && message.StartsWith("Live transcription ", StringComparison.Ordinal);
}
