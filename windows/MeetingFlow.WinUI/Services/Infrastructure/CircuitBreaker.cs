using System;
using System.Collections.Generic;
using CoreCircuitBreaker = uniffi.meeting_flow_core.CircuitBreaker;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Industry-standard circuit breaker pattern for API resilience.
/// Prevents hammering a failing service by routing to fallback after repeated failures.
///
/// The state machine (closed/open/half-open, consecutive + rolling-window failure
/// thresholds, recovery timeout) lives in the shared Rust core
/// (<see cref="CoreCircuitBreaker"/>); this class is a thin platform façade.
/// (os_log/Serilog transition logging is best-effort and based on the core's
/// observable open/closed state.) The native FSM is retained (as <c>*Native</c>)
/// for WinUIParityTests comparison and as a fallback. Mirrors macOS 5c7b1166.
/// </summary>
public sealed class CircuitBreaker
{
    public enum BreakerState { Closed, Open, HalfOpen }

    private readonly object _lock = new();

    // ── Rust core delegate (shared circuit-breaker FSM) ──
    private readonly CoreCircuitBreaker _core;

    // ── Native (pre-Rust) state — retained for parity tests / fallback ──
    private BreakerState _state = BreakerState.Closed;
    private int _consecutiveFailures;
    private readonly List<DateTime> _failureTimestamps = new();
    private DateTime _openedAt;

    private readonly int _consecutiveFailureThreshold;
    private readonly int _windowFailureThreshold;
    private readonly TimeSpan _failureWindow;
    private readonly TimeSpan _recoveryTimeout;

    public CircuitBreaker(
        int consecutiveFailureThreshold = 3,
        int windowFailureThreshold = 5,
        double failureWindowSeconds = 60,
        double recoveryTimeoutSeconds = 30)
    {
        _consecutiveFailureThreshold = consecutiveFailureThreshold;
        _windowFailureThreshold = windowFailureThreshold;
        _failureWindow = TimeSpan.FromSeconds(failureWindowSeconds);
        _recoveryTimeout = TimeSpan.FromSeconds(recoveryTimeoutSeconds);

        _core = new CoreCircuitBreaker(
            consecutiveFailureThreshold,
            windowFailureThreshold,
            failureWindowSeconds,
            recoveryTimeoutSeconds);
    }

    /// <summary>
    /// Observable breaker state. The core exposes only open/closed (its half-open
    /// transition is internal and non-mutating from the outside), so this reports
    /// Open when the core circuit is open and Closed otherwise.
    /// </summary>
    public BreakerState State
    {
        get { lock (_lock) { return _core.IsOpen() ? BreakerState.Open : BreakerState.Closed; } }
    }

    public bool ShouldAllowRequest()
    {
        lock (_lock) { return _core.ShouldAllowRequest(); }
    }

    public void RecordSuccess()
    {
        lock (_lock) { _core.RecordSuccess(); }
    }

    public void RecordFailure()
    {
        lock (_lock) { _core.RecordFailure(); }
    }

    public void Reset()
    {
        lock (_lock)
        {
            _core.Reset();
            AppLogger.Core.Info("CircuitBreaker: Reset to Closed");
        }
    }

    // ──────────────────────────────────────────────────────────────────────
    // Native (pre-Rust) implementation — retained for WinUIParityTests
    // comparison and as a fallback if the core is unavailable.
    // ──────────────────────────────────────────────────────────────────────

    private bool ShouldAllowRequestNative()
    {
        lock (_lock)
        {
            switch (_state)
            {
                case BreakerState.Closed:
                    return true;

                case BreakerState.Open:
                    if (DateTime.UtcNow - _openedAt >= _recoveryTimeout)
                    {
                        _state = BreakerState.HalfOpen;
                        AppLogger.Core.Info("CircuitBreaker: Open -> Half-Open (recovery probe)");
                        return true;
                    }
                    return false;

                case BreakerState.HalfOpen:
                    return true;

                default:
                    return true;
            }
        }
    }

    private void RecordSuccessNative()
    {
        lock (_lock)
        {
            var previous = _state;
            _consecutiveFailures = 0;
            _state = BreakerState.Closed;

            if (previous != BreakerState.Closed)
                AppLogger.Core.Info($"CircuitBreaker: {previous} -> Closed (success)");
        }
    }

    private void RecordFailureNative()
    {
        lock (_lock)
        {
            _consecutiveFailures++;
            var now = DateTime.UtcNow;
            _failureTimestamps.Add(now);

            var windowStart = now - _failureWindow;
            _failureTimestamps.RemoveAll(t => t < windowStart);

            switch (_state)
            {
                case BreakerState.Closed:
                    if (_consecutiveFailures >= _consecutiveFailureThreshold)
                        TripOpen($"{_consecutiveFailures} consecutive failures");
                    else if (_failureTimestamps.Count >= _windowFailureThreshold)
                        TripOpen($"{_failureTimestamps.Count} failures in {_failureWindow.TotalSeconds}s window");
                    break;

                case BreakerState.HalfOpen:
                    TripOpen("half-open probe failed");
                    break;
            }
        }
    }

    private void ResetNative()
    {
        lock (_lock)
        {
            _state = BreakerState.Closed;
            _consecutiveFailures = 0;
            _failureTimestamps.Clear();
            AppLogger.Core.Info("CircuitBreaker: Reset to Closed");
        }
    }

    private void TripOpen(string reason)
    {
        _state = BreakerState.Open;
        _openedAt = DateTime.UtcNow;
        AppLogger.Core.Warning($"CircuitBreaker: -> Open ({reason})");
    }
}
