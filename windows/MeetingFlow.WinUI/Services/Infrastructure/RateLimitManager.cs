using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using CoreRateLimiter = uniffi.meeting_flow_core.RateLimitManager;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Token-bucket rate limiter for Gemini API requests.
/// Enforces per-minute and per-hour rolling windows, with exponential backoff on errors.
///
/// The two-window state machine + jittered backoff live in the shared Rust core
/// (<see cref="CoreRateLimiter"/>); this class is a thin platform façade. The
/// cancellable async wait stays native (it loops on the core's
/// <c>WaitDurationIfCapped()</c> with <see cref="Task.Delay"/> so cancellation
/// keeps working). Mirrors macOS 4deb8b1a.
///
/// The WinUI app limits by an explicit per-minute cap derived from the
/// subscription plan, whereas the core keys its baked caps by a plan sort-order.
/// The setters below translate the explicit RPM to the closest core plan tier
/// via <c>UpdateForPlan</c> so the shared state machine governs slot tracking and
/// backoff. The native fields/logic are retained (as <c>*Native</c>) for
/// WinUIParityTests comparison and as a fallback.
/// </summary>
public sealed class RateLimitManager
{
    public static readonly RateLimitManager Shared = new();

    // Core per-minute burst caps, indexed by plan sort-order
    // (mirrors Rust BURST_LIMITS_PER_MINUTE = [10, 20, 40, 60]).
    private static readonly int[] CoreBurstPerMinute = { 10, 20, 40, 60 };

    private readonly object _lock = new();

    // ── Rust core delegate (shared two-window limiter + jittered backoff) ──
    private CoreRateLimiter _core = new CoreRateLimiter(0);
    private int _planSortOrder;

    // ── Native (pre-Rust) state — retained for parity tests / fallback ──
    private readonly List<DateTime> _minuteTimestamps = new();
    private readonly List<DateTime> _hourTimestamps = new();
    private int _maxPerMinute = 14;
    private int _maxPerHour = 60;
    private int _consecutiveErrors;
    private DateTime? _backoffUntil;

    private RateLimitManager() { }

    /// <summary>Map an explicit per-minute cap to the closest core plan sort-order.</summary>
    private static int SortOrderForRpm(int maxRpm)
    {
        int best = 0;
        int bestDelta = int.MaxValue;
        for (int i = 0; i < CoreBurstPerMinute.Length; i++)
        {
            int delta = Math.Abs(CoreBurstPerMinute[i] - maxRpm);
            if (delta < bestDelta)
            {
                bestDelta = delta;
                best = i;
            }
        }
        return best;
    }

    private void ApplyPlanLocked(int maxRpm)
    {
        int sortOrder = SortOrderForRpm(maxRpm);
        if (sortOrder != _planSortOrder)
        {
            _planSortOrder = sortOrder;
            _core.UpdateForPlan(sortOrder);
        }
    }

    public void SyncToSubscription(int maxRpm, int maxRph)
    {
        lock (_lock)
        {
            _maxPerMinute = maxRpm;
            _maxPerHour = maxRph;
            ApplyPlanLocked(maxRpm);
        }
    }

    public void SetMaxRequestsPerMinute(int maxRpm)
    {
        lock (_lock)
        {
            _maxPerMinute = maxRpm;
            ApplyPlanLocked(maxRpm);
        }
    }

    public void UpdateDetectedLimit(int detectedRpm)
    {
        lock (_lock)
        {
            if (detectedRpm > 0 && detectedRpm < _maxPerMinute)
            {
                _maxPerMinute = detectedRpm;
                ApplyPlanLocked(detectedRpm);
            }
        }
    }

    public Task WaitForAvailableSlotAsync(CancellationToken ct = default)
        => WaitForAvailableSlot(ct);

    public Task ReserveRequestSlotAsync(CancellationToken ct = default)
        => ReserveRequestSlot(ct);

    /// <summary>
    /// Record that a request was made. Delegates to the shared core so its
    /// rolling windows advance. Mirrors macOS 4deb8b1a.
    /// </summary>
    public void RecordRequest()
    {
        lock (_lock) { _core.RecordRequest(); }
    }

    /// <summary>
    /// Wait until a burst slot is available. Cooperative cancellation supported.
    /// The core decides the per-iteration wait via <c>WaitDurationIfCapped()</c>;
    /// the delay stays native so the <see cref="CancellationToken"/> keeps working.
    /// Mirrors macOS 4deb8b1a (sleep-loop on the core's wait-duration).
    /// </summary>
    public async Task WaitForAvailableSlot(CancellationToken ct = default)
    {
        while (!ct.IsCancellationRequested)
        {
            double? waitSeconds;
            lock (_lock) { waitSeconds = _core.WaitDurationIfCapped(); }

            if (waitSeconds is not double seconds)
                return; // a slot is free

            AppLogger.Core.Info($"Burst protection: waiting {seconds:F1}s");
            await Task.Delay(TimeSpan.FromSeconds(seconds), ct);
        }
    }

    /// <summary>
    /// Wait until a slot is available and reserve it while holding the same
    /// lock as the availability check. This closes the check-then-record race
    /// when several response pipelines wake at the same time.
    /// </summary>
    public async Task ReserveRequestSlot(CancellationToken ct = default)
    {
        while (true)
        {
            ct.ThrowIfCancellationRequested();

            double? waitSeconds;
            lock (_lock)
            {
                if (_core.CanMakeRequest())
                {
                    _core.RecordRequest();
                    return;
                }

                waitSeconds = _core.WaitDurationIfCapped();
            }

            var delaySeconds = waitSeconds is double seconds ? Math.Max(seconds, 0.05) : 0.05;
            AppLogger.Core.Info($"Burst protection: waiting {delaySeconds:F1}s");
            await Task.Delay(TimeSpan.FromSeconds(delaySeconds), ct);
        }
    }

    public void RecordSuccess()
    {
        lock (_lock) { _core.RecordSuccess(); }
    }

    /// <summary>Record an API error. Jitter/backoff live in the core — do not re-jitter here.</summary>
    public void RecordError()
    {
        lock (_lock) { _core.RecordError(); }
    }

    public bool IsAvailable
    {
        get
        {
            lock (_lock) { return _core.CanMakeRequest(); }
        }
    }

    // ──────────────────────────────────────────────────────────────────────
    // Native (pre-Rust) implementation — retained for WinUIParityTests
    // comparison and as a fallback if the core is unavailable.
    // ──────────────────────────────────────────────────────────────────────

    private async Task WaitForAvailableSlotNative(CancellationToken ct = default)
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

    private void RecordSuccessNative()
    {
        lock (_lock)
        {
            _consecutiveErrors = 0;
            _backoffUntil = null;
        }
    }

    private void RecordErrorNative()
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

    private bool IsAvailableNative()
    {
        lock (_lock)
        {
            var now = DateTime.UtcNow;
            if (_backoffUntil.HasValue && now < _backoffUntil.Value) return false;
            PruneTimestamps(now);
            return _minuteTimestamps.Count < _maxPerMinute && _hourTimestamps.Count < _maxPerHour;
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
