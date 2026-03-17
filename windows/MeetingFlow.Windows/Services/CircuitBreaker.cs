using System;
using System.Collections.Generic;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Industry-standard circuit breaker pattern for API resilience.
/// Prevents hammering a failing service by routing to fallback after repeated failures.
/// </summary>
public sealed class CircuitBreaker
{
    public enum BreakerState { Closed, Open, HalfOpen }

    private readonly object _lock = new();
    private BreakerState _state = BreakerState.Closed;
    private int _consecutiveFailures;
    private readonly List<DateTime> _failureTimestamps = new();
    private DateTime _openedAt;

    // Configuration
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
    }

    public BreakerState State
    {
        get { lock (_lock) { return _state; } }
    }

    /// <summary>
    /// Whether the circuit allows a request to the primary service.
    /// </summary>
    public bool ShouldAllowRequest()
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

    /// <summary>
    /// Record a successful request. Closes the circuit.
    /// </summary>
    public void RecordSuccess()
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

    /// <summary>
    /// Record a failed request. May open the circuit.
    /// </summary>
    public void RecordFailure()
    {
        lock (_lock)
        {
            _consecutiveFailures++;
            var now = DateTime.UtcNow;
            _failureTimestamps.Add(now);

            // Prune old timestamps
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

    /// <summary>
    /// Reset the circuit breaker to closed state.
    /// </summary>
    public void Reset()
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
