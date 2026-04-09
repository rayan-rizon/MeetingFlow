using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Token-bucket rate limiter for Gemini API requests.
/// Enforces per-minute and per-hour rolling windows, with exponential backoff on errors.
/// </summary>
public sealed class RateLimitManager
{
    public static readonly RateLimitManager Shared = new();

    private readonly object _lock = new();
    private readonly List<DateTime> _minuteTimestamps = new();
    private readonly List<DateTime> _hourTimestamps = new();
    private int _maxPerMinute = 14;
    private int _maxPerHour = 60;
    private int _consecutiveErrors;
    private DateTime? _backoffUntil;

    private RateLimitManager() { }

    public void SyncToSubscription(int maxRpm, int maxRph)
    {
        lock (_lock)
        {
            _maxPerMinute = maxRpm;
            _maxPerHour = maxRph;
        }
    }

    public void SetMaxRequestsPerMinute(int maxRpm)
    {
        lock (_lock) { _maxPerMinute = maxRpm; }
    }

    public void UpdateDetectedLimit(int detectedRpm)
    {
        lock (_lock)
        {
            if (detectedRpm > 0 && detectedRpm < _maxPerMinute)
                _maxPerMinute = detectedRpm;
        }
    }

    public Task WaitForAvailableSlotAsync(CancellationToken ct = default)
        => WaitForAvailableSlot(ct);

    /// <summary>No-op shim — the slot is already recorded by <see cref="WaitForAvailableSlot"/>.</summary>
    public void RecordRequest() { }

    public async Task WaitForAvailableSlot(CancellationToken ct = default)
    {
        while (!ct.IsCancellationRequested)
        {
            lock (_lock)
            {
                var now = DateTime.UtcNow;

                // Check backoff
                if (_backoffUntil.HasValue && now < _backoffUntil.Value)
                {
                    // Still in backoff — wait below
                }
                else
                {
                    _backoffUntil = null;
                    PruneTimestamps(now);

                    if (_minuteTimestamps.Count < _maxPerMinute && _hourTimestamps.Count < _maxPerHour)
                    {
                        _minuteTimestamps.Add(now);
                        _hourTimestamps.Add(now);
                        return;
                    }
                }
            }

            await Task.Delay(500, ct);
        }
    }

    public void RecordSuccess()
    {
        lock (_lock)
        {
            _consecutiveErrors = 0;
            _backoffUntil = null;
        }
    }

    public void RecordError()
    {
        lock (_lock)
        {
            _consecutiveErrors++;
            var backoffSeconds = Math.Min(30.0, Math.Pow(2, _consecutiveErrors));
            var jitter = Random.Shared.NextDouble() * 0.5;
            _backoffUntil = DateTime.UtcNow.AddSeconds(backoffSeconds + jitter);
            AppLogger.Core.Warning($"RateLimitManager: backoff {backoffSeconds:F1}s (error #{_consecutiveErrors})");
        }
    }

    public bool IsAvailable
    {
        get
        {
            lock (_lock)
            {
                var now = DateTime.UtcNow;
                if (_backoffUntil.HasValue && now < _backoffUntil.Value) return false;
                PruneTimestamps(now);
                return _minuteTimestamps.Count < _maxPerMinute && _hourTimestamps.Count < _maxPerHour;
            }
        }
    }

    private void PruneTimestamps(DateTime now)
    {
        var minuteAgo = now.AddMinutes(-1);
        var hourAgo = now.AddHours(-1);
        _minuteTimestamps.RemoveAll(t => t < minuteAgo);
        _hourTimestamps.RemoveAll(t => t < hourAgo);
    }
}
