using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Threading;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Centralized performance benchmarking service.
/// Tracks latency metrics, memory usage, and cache/prefetch hit rates
/// across the entire pipeline (STT → AI → UI) with rolling averages.
/// Port of PerformanceProfiler.swift (macOS).
/// </summary>
public sealed class PerformanceProfiler
{
    // ── Singleton ──────────────────────────────────────────────
    public static readonly PerformanceProfiler Shared = new();
    private PerformanceProfiler() { }

    // ── Metric Types ───────────────────────────────────────────

    public enum MetricKind
    {
        SttLatency,
        ApiLatency,
        EndToEndLatency,
        CacheHitLatency,
        PrefetchLatency,
        Ttft,
        ResponseQuality,
        ProxyOverhead,
        TokenGenerationRate
    }

    // ── Snapshot ────────────────────────────────────────────────

    public sealed record PerformanceSnapshot(
        double AvgSttLatencyMs,
        double AvgApiLatencyMs,
        double AvgE2ELatencyMs,
        double CacheHitRate,
        double PrefetchHitRate,
        int MemoryUsageMB,
        int TotalRequests);

    // ── Storage ────────────────────────────────────────────────

    private readonly object _lock = new();
    private readonly Dictionary<MetricKind, List<double>> _metrics = [];
    private const int MaxSamplesPerMetric = 100;

    private int _cacheHits;
    private int _cacheMisses;
    private int _prefetchHits;
    private int _prefetchTotal;
    private int _totalRequests;
    private int _cleanStreamCompletions;
    private int _totalStreamAttempts;
    private int _speculativeHits;
    private int _speculativeAttempts;

    // ── Recording ──────────────────────────────────────────────

    /// <summary>Record a latency sample for the given metric kind.</summary>
    public void Record(MetricKind kind, double valueMs)
    {
        lock (_lock)
        {
            if (!_metrics.TryGetValue(kind, out var samples))
            {
                samples = [];
                _metrics[kind] = samples;
            }

            samples.Add(valueMs);
            if (samples.Count > MaxSamplesPerMetric)
            {
                samples.RemoveAt(0);
            }
        }

        Interlocked.Increment(ref _totalRequests);
    }

    /// <summary>Record a cache hit or miss.</summary>
    public void RecordCacheAccess(bool hit)
    {
        if (hit)
            Interlocked.Increment(ref _cacheHits);
        else
            Interlocked.Increment(ref _cacheMisses);
    }

    /// <summary>Record a prefetch result.</summary>
    public void RecordPrefetchResult(bool hit)
    {
        Interlocked.Increment(ref _prefetchTotal);
        if (hit) Interlocked.Increment(ref _prefetchHits);
    }

    /// <summary>Record a stream completion result.</summary>
    public void RecordStreamCompletion(bool clean)
    {
        Interlocked.Increment(ref _totalStreamAttempts);
        if (clean) Interlocked.Increment(ref _cleanStreamCompletions);
    }

    /// <summary>Record a speculative generation result.</summary>
    public void RecordSpeculativeResult(bool hit)
    {
        Interlocked.Increment(ref _speculativeAttempts);
        if (hit) Interlocked.Increment(ref _speculativeHits);
    }

    /// <summary>Stream completion rate as a percentage (0-100).</summary>
    public double StreamCompletionRate
    {
        get
        {
            var total = _totalStreamAttempts;
            return total > 0 ? (double)_cleanStreamCompletions / total * 100.0 : 100;
        }
    }

    /// <summary>Speculative response hit rate as a percentage (0-100).</summary>
    public double SpeculativeHitRate
    {
        get
        {
            var total = _speculativeAttempts;
            return total > 0 ? (double)_speculativeHits / total * 100.0 : 0;
        }
    }

    /// <summary>Whether speculative generation should be attempted based on rolling hit rate.</summary>
    public bool ShouldAllowSpeculation =>
        _speculativeAttempts < AppConfig.SpeculativeMinAttemptsBeforeGating ||
        SpeculativeHitRate >= AppConfig.SpeculativeMinHitRatePercent;

    // ── Querying ───────────────────────────────────────────────

    /// <summary>Rolling average for a metric kind (in ms).</summary>
    public double Average(MetricKind kind)
    {
        lock (_lock)
        {
            if (!_metrics.TryGetValue(kind, out var samples) || samples.Count == 0)
                return 0;
            return samples.Average();
        }
    }

    /// <summary>P90 (90th percentile) for a metric kind.</summary>
    public double P90(MetricKind kind)
    {
        lock (_lock)
        {
            if (!_metrics.TryGetValue(kind, out var samples) || samples.Count == 0)
                return 0;

            var sorted = samples.OrderBy(x => x).ToList();
            var index = (int)Math.Ceiling(sorted.Count * 0.9) - 1;
            return sorted[Math.Min(index, sorted.Count - 1)];
        }
    }

    /// <summary>Current cache hit rate as a percentage (0–100).</summary>
    public double CacheHitRate
    {
        get
        {
            var total = _cacheHits + _cacheMisses;
            return total > 0 ? (double)_cacheHits / total * 100.0 : 0;
        }
    }

    /// <summary>Current prefetch hit rate as a percentage (0–100).</summary>
    public double PrefetchHitRate
    {
        get
        {
            var total = _prefetchTotal;
            return total > 0 ? (double)_prefetchHits / total * 100.0 : 0;
        }
    }

    /// <summary>Get current resident memory usage in MB.</summary>
    public static int CurrentMemoryUsageMB()
    {
        using var process = Process.GetCurrentProcess();
        return (int)(process.WorkingSet64 / (1024 * 1024));
    }

    /// <summary>Produce a full performance snapshot.</summary>
    public PerformanceSnapshot Snapshot()
    {
        return new PerformanceSnapshot(
            AvgSttLatencyMs: Average(MetricKind.SttLatency),
            AvgApiLatencyMs: Average(MetricKind.ApiLatency),
            AvgE2ELatencyMs: Average(MetricKind.EndToEndLatency),
            CacheHitRate: CacheHitRate,
            PrefetchHitRate: PrefetchHitRate,
            MemoryUsageMB: CurrentMemoryUsageMB(),
            TotalRequests: _totalRequests);
    }

    /// <summary>Reset all collected metrics (e.g., new session).</summary>
    public void Reset()
    {
        lock (_lock) { _metrics.Clear(); }
        _cacheHits = 0;
        _cacheMisses = 0;
        _prefetchHits = 0;
        _prefetchTotal = 0;
        _totalRequests = 0;
        _cleanStreamCompletions = 0;
        _totalStreamAttempts = 0;
        _speculativeHits = 0;
        _speculativeAttempts = 0;
    }
}
