using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Sliding-window token-bucket rate limiter with exponential backoff.
/// Port of RateLimitManager.swift (macOS) for parity.
/// Enforces max requests per minute and backs off on API errors.
/// </summary>
internal sealed class RateLimitManager
{
    private readonly object _lock = new();
    private readonly List<DateTime> _requestTimestamps = [];
    private int _maxRequestsPerMinute;
    private double _backoffDelay;
    private int _consecutiveErrors;

    public RateLimitManager(
        int maxRequestsPerMinute = AppConfig.MaxRequestsPerMinute,
        double initialBackoff = AppConfig.InitialBackoffSeconds)
    {
        _maxRequestsPerMinute = maxRequestsPerMinute;
        _backoffDelay = initialBackoff;
    }

    /// <summary>
    /// Whether the rate limiter allows another request right now.
    /// </summary>
    public bool CanMakeRequest()
    {
        lock (_lock)
        {
            PruneOldTimestamps();
            return _requestTimestamps.Count < _maxRequestsPerMinute;
        }
    }

    /// <summary>
    /// Asynchronously wait until a request slot is available, respecting backoff.
    /// </summary>
    public async Task WaitForAvailableSlotAsync(CancellationToken cancellationToken = default)
    {
        while (true)
        {
            cancellationToken.ThrowIfCancellationRequested();

            lock (_lock)
            {
                PruneOldTimestamps();
                if (_requestTimestamps.Count < _maxRequestsPerMinute)
                {
                    return;
                }
            }

            double delay;
            lock (_lock)
            {
                delay = _backoffDelay;
            }

            await Task.Delay(TimeSpan.FromSeconds(delay), cancellationToken);
        }
    }

    /// <summary>
    /// Record that a request was made (call before the request).
    /// </summary>
    public void RecordRequest()
    {
        lock (_lock)
        {
            _requestTimestamps.Add(DateTime.UtcNow);
        }
    }

    /// <summary>
    /// Record a successful response — resets backoff to initial value.
    /// </summary>
    public void RecordSuccess()
    {
        lock (_lock)
        {
            _consecutiveErrors = 0;
            _backoffDelay = AppConfig.InitialBackoffSeconds;
        }
    }

    /// <summary>
    /// Record a failed response — doubles backoff delay up to max.
    /// </summary>
    public void RecordError()
    {
        lock (_lock)
        {
            _consecutiveErrors++;
            var jitter = 0.75 + Random.Shared.NextDouble() * 0.5; // 0.75..1.25
            _backoffDelay = Math.Min(_backoffDelay * 2 * jitter, AppConfig.MaxBackoffSeconds);
        }
    }

    /// <summary>
    /// Number of remaining request slots in the current 60-second window.
    /// </summary>
    public int RemainingSlots
    {
        get
        {
            lock (_lock)
            {
                PruneOldTimestamps();
                return Math.Max(0, _maxRequestsPerMinute - _requestTimestamps.Count);
            }
        }
    }

    /// <summary>
    /// Seconds until the oldest request in the window expires, freeing a slot.
    /// Returns 0 if slots are available.
    /// </summary>
    public double SecondsUntilNextSlot
    {
        get
        {
            lock (_lock)
            {
                PruneOldTimestamps();
                if (_requestTimestamps.Count < _maxRequestsPerMinute)
                {
                    return 0;
                }

                var oldest = _requestTimestamps[0];
                var expiresAt = oldest.AddSeconds(60);
                return Math.Max(0, (expiresAt - DateTime.UtcNow).TotalSeconds);
            }
        }
    }

    /// <summary>
    /// Sync the rate limit to the user's subscription plan RPM.
    /// </summary>
    public void SetMaxRequestsPerMinute(int limit)
    {
        lock (_lock)
        {
            var newLimit = Math.Max(1, limit);
            if (newLimit != _maxRequestsPerMinute)
            {
                AppLogger.AI.Info($"RateLimitManager: plan RPM updated {_maxRequestsPerMinute} → {newLimit}");
                _maxRequestsPerMinute = newLimit;
            }
        }
    }

    /// <summary>
    /// Update the detected rate limit from API response headers (auto-upgrade).
    /// </summary>
    public void UpdateDetectedLimit(int limit)
    {
        if (limit <= 0)
        {
            return;
        }

        lock (_lock)
        {
            if (limit > _maxRequestsPerMinute)
            {
                AppLogger.AI.Info($"Rate limit auto-detected: {_maxRequestsPerMinute} → {limit} RPM");
                _maxRequestsPerMinute = limit;
            }
        }
    }

    // Remove timestamps older than 60 seconds
    private void PruneOldTimestamps()
    {
        var cutoff = DateTime.UtcNow.AddSeconds(-60);
        _requestTimestamps.RemoveAll(ts => ts < cutoff);
    }
}
