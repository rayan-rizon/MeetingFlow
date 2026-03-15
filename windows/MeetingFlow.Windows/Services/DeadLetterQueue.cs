using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Queues failed API requests during transient network transitions for automatic retry.
/// Entries expire after a configurable timeout (default: 60s) to avoid stale context.
/// Port of DeadLetterQueue.swift (macOS).
/// </summary>
public sealed class DeadLetterQueue
{
    public static readonly DeadLetterQueue Shared = new();

    private readonly object _lock = new();
    private readonly List<Entry> _queue = [];
    private CancellationTokenSource? _retryCts;

    private DeadLetterQueue() { }

    /// <summary>A failed request entry awaiting retry.</summary>
    public sealed class Entry
    {
        public Guid Id { get; } = Guid.NewGuid();
        public string Prompt { get; init; } = "";
        public string SystemPrompt { get; init; } = "";
        public string Model { get; init; } = "";
        public double Temperature { get; init; }
        public int MaxTokens { get; init; }
        public DateTime CreatedAt { get; } = DateTime.UtcNow;
        public int RetryCount { get; set; }

        public bool IsExpired =>
            (DateTime.UtcNow - CreatedAt).TotalSeconds > AppConfig.DeadLetterExpirySeconds;
    }

    /// <summary>
    /// Add a failed request to the dead letter queue.
    /// </summary>
    public void Enqueue(string prompt, string systemPrompt, string model, double temperature, int maxTokens)
    {
        lock (_lock)
        {
            PruneExpired();

            _queue.Add(new Entry
            {
                Prompt = prompt,
                SystemPrompt = systemPrompt,
                Model = model,
                Temperature = temperature,
                MaxTokens = maxTokens
            });

            AppLogger.Net.Info($"DeadLetterQueue: enqueued request ({_queue.Count} pending)");
        }
    }

    /// <summary>
    /// Attempt to retry all queued requests. Called when network reconnects.
    /// </summary>
    /// <param name="retryFunc">
    /// Async function that attempts the API call. Returns true on success, false on failure.
    /// </param>
    public void RetryAll(Func<Entry, CancellationToken, Task<bool>> retryFunc)
    {
        _retryCts?.Cancel();
        _retryCts?.Dispose();
        _retryCts = new CancellationTokenSource();
        var ct = _retryCts.Token;

        _ = Task.Run(async () =>
        {
            List<Entry> snapshot;
            lock (_lock)
            {
                PruneExpired();
                snapshot = _queue.ToList();
                _queue.Clear();
            }

            var remaining = new List<Entry>();

            foreach (var entry in snapshot)
            {
                if (ct.IsCancellationRequested) break;
                if (entry.IsExpired) continue;
                if (entry.RetryCount >= AppConfig.DeadLetterMaxRetries)
                {
                    AppLogger.Net.Warning($"DeadLetterQueue: entry {entry.Id} exceeded max retries");
                    continue;
                }

                entry.RetryCount++;

                try
                {
                    var success = await retryFunc(entry, ct);
                    if (success)
                    {
                        AppLogger.Net.Info($"DeadLetterQueue: retry succeeded for {entry.Id}");
                    }
                    else if (!entry.IsExpired && entry.RetryCount < AppConfig.DeadLetterMaxRetries)
                    {
                        remaining.Add(entry);
                    }
                }
                catch (OperationCanceledException)
                {
                    remaining.Add(entry);
                    break;
                }
                catch
                {
                    if (!entry.IsExpired && entry.RetryCount < AppConfig.DeadLetterMaxRetries)
                    {
                        remaining.Add(entry);
                    }
                }
            }

            lock (_lock)
            {
                _queue.AddRange(remaining);
                AppLogger.Net.Info($"DeadLetterQueue: {_queue.Count} entries remaining after retry");
            }
        }, ct);
    }

    /// <summary>Number of pending entries.</summary>
    public int Count
    {
        get { lock (_lock) { return _queue.Count; } }
    }

    /// <summary>Whether there are any pending retries.</summary>
    public bool HasPendingRetries
    {
        get { lock (_lock) { return _queue.Count > 0; } }
    }

    /// <summary>Clear all entries (e.g., on new session).</summary>
    public void ClearAll()
    {
        _retryCts?.Cancel();
        lock (_lock)
        {
            _queue.Clear();
        }
    }

    private void PruneExpired()
    {
        var before = _queue.Count;
        _queue.RemoveAll(e => e.IsExpired);
        var pruned = before - _queue.Count;
        if (pruned > 0)
        {
            AppLogger.Net.Debug($"DeadLetterQueue: pruned {pruned} expired entries");
        }
    }
}
