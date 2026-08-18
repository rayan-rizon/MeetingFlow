using System;
using System.Collections.Concurrent;
using System.Diagnostics;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Lightweight performance measurement for tracking latencies and operation durations.
/// </summary>
public sealed class PerformanceProfiler
{
    public static readonly PerformanceProfiler Shared = new();

    private readonly ConcurrentDictionary<string, OperationStats> _stats = new();
    private readonly object _speculationGate = new();
    private int _speculativeAttempts;
    private int _speculativeHits;

    private PerformanceProfiler() { }

    public IDisposable Measure(string operation)
    {
        return new MeasureScope(this, operation);
    }

    public void Record(string operation, double milliseconds)
    {
        _stats.AddOrUpdate(operation,
            _ => new OperationStats { Count = 1, TotalMs = milliseconds, MinMs = milliseconds, MaxMs = milliseconds },
            (_, existing) =>
            {
                existing.Count++;
                existing.TotalMs += milliseconds;
                if (milliseconds < existing.MinMs) existing.MinMs = milliseconds;
                if (milliseconds > existing.MaxMs) existing.MaxMs = milliseconds;
                return existing;
            });
    }

    public OperationStats? GetStats(string operation) =>
        _stats.TryGetValue(operation, out var stats) ? stats : null;

    public void LogSummary()
    {
        foreach (var (op, stats) in _stats)
        {
            AppLogger.Core.Info(
                $"[Perf] {op}: count={stats.Count} avg={stats.AverageMs:F1}ms " +
                $"min={stats.MinMs:F1}ms max={stats.MaxMs:F1}ms");
        }
    }

    public void Reset()
    {
        _stats.Clear();
        lock (_speculationGate)
        {
            _speculativeAttempts = 0;
            _speculativeHits = 0;
        }
    }

    /// <summary>
    /// Mirrors the macOS cost guard: allow a short warm-up, then stop starting
    /// early AI calls when fewer than 40% can be reused by the final turn.
    /// </summary>
    public bool ShouldAllowSpeculation
    {
        get
        {
            lock (_speculationGate)
            {
                return _speculativeAttempts < AppConfig.SpeculativeMinAttemptsBeforeGating ||
                    (_speculativeAttempts > 0 &&
                     (_speculativeHits * 100.0 / _speculativeAttempts) >=
                     AppConfig.SpeculativeMinHitRatePercent);
            }
        }
    }

    public void RecordSpeculativeResult(bool hit)
    {
        lock (_speculationGate)
        {
            _speculativeAttempts += 1;
            if (hit)
            {
                _speculativeHits += 1;
            }
        }
    }

    public class OperationStats
    {
        public int Count { get; set; }
        public double TotalMs { get; set; }
        public double MinMs { get; set; } = double.MaxValue;
        public double MaxMs { get; set; }
        public double AverageMs => Count > 0 ? TotalMs / Count : 0;
    }

    private sealed class MeasureScope : IDisposable
    {
        private readonly PerformanceProfiler _profiler;
        private readonly string _operation;
        private readonly Stopwatch _sw;

        public MeasureScope(PerformanceProfiler profiler, string operation)
        {
            _profiler = profiler;
            _operation = operation;
            _sw = Stopwatch.StartNew();
        }

        public void Dispose()
        {
            _sw.Stop();
            _profiler.Record(_operation, _sw.Elapsed.TotalMilliseconds);
        }
    }
}
