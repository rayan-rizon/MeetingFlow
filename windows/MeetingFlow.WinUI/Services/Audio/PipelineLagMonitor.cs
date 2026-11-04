using System;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Decides when live audio is persistently arriving late, so the overlay can say
/// so once, quietly, and take it back when the device recovers. Mirror of macOS
/// <c>PipelineLagMonitor.swift</c>; keep the constants and the state machine
/// identical.
///
/// Lag is noisy on a healthy machine (one chunk of scheduling jitter, a GC
/// pause, an indexer burst). Only a backlog that stays is worth a user's
/// attention, and it must never flicker mid-sentence:
/// lag is judged per 5 s window by its peak; the hint appears after 3 behind
/// windows in a row (about 15 s) and clears after 2 healthy windows in a row
/// (about 10 s).
/// </summary>
public sealed class PipelineLagMonitor
{
    /// <summary>Length of one judging window.</summary>
    public const double WindowSeconds = 5;

    /// <summary>Peak lag above which a window counts as behind real time.</summary>
    public const double BehindLagSeconds = AppConfig.AudioPipelineLagWarningSeconds;

    /// <summary>Consecutive behind windows before the hint shows.</summary>
    public const int WindowsToShow = 3;

    /// <summary>Consecutive healthy windows before the hint clears.</summary>
    public const int WindowsToClear = 2;

    /// <summary>What one finished window decided.</summary>
    public readonly record struct Window(double Peak, bool IsBehind, bool VisibilityChanged);

    private DateTime? _windowStart;
    private double _windowPeak;
    private int _behindWindows;
    private int _healthyWindows;

    /// <summary>Whether the user should currently be told the device is falling behind.</summary>
    public bool IsShowingHint { get; private set; }

    /// <summary>
    /// Feed one chunk's lag in seconds. Returns a verdict when this chunk closes a
    /// window, otherwise null.
    /// </summary>
    public Window? Record(double lagSeconds, DateTime now)
    {
        if (_windowStart is not { } start)
        {
            _windowStart = now;
            _windowPeak = Math.Max(0, lagSeconds);
            return null;
        }

        double elapsed = (now - start).TotalSeconds;
        // Audio stopped for a while (pause, device switch). The old window says
        // nothing about now, and a stale peak must not count against the device.
        if (elapsed >= WindowSeconds * 2)
        {
            _windowStart = now;
            _windowPeak = Math.Max(0, lagSeconds);
            return null;
        }

        _windowPeak = Math.Max(_windowPeak, lagSeconds);
        if (elapsed < WindowSeconds) return null;

        double peak = _windowPeak;
        bool isBehind = peak > BehindLagSeconds;
        _windowStart = now;
        _windowPeak = 0;

        bool wasShowing = IsShowingHint;
        if (isBehind)
        {
            _behindWindows++;
            _healthyWindows = 0;
            if (_behindWindows >= WindowsToShow) IsShowingHint = true;
        }
        else
        {
            _healthyWindows++;
            _behindWindows = 0;
            if (_healthyWindows >= WindowsToClear) IsShowingHint = false;
        }
        return new Window(peak, isBehind, wasShowing != IsShowingHint);
    }

    /// <summary>A new meeting or a stop: nothing measured before applies.</summary>
    public void Reset()
    {
        _windowStart = null;
        _windowPeak = 0;
        _behindWindows = 0;
        _healthyWindows = 0;
        IsShowingHint = false;
    }
}
