using System;
using System.Collections.Concurrent;
using System.Threading;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Dead-letter queue for retrying failed API requests.
/// Items are retried with exponential backoff when network recovers.
/// </summary>
public sealed class DeadLetterQueue
{
    public static readonly DeadLetterQueue Shared = new();

    private readonly ConcurrentQueue<DeadLetterItem> _queue = new();
    private readonly SemaphoreSlim _retryLock = new(1, 1);
    private bool _isRetrying;

    private DeadLetterQueue()
    {
        EventBus.Shared.OnNetworkStatusChanged += online =>
        {
            if (online) _ = RetryAllAsync();
        };
    }

    public void Enqueue(string label, Func<Task> action, int maxRetries = 3)
    {
        _queue.Enqueue(new DeadLetterItem
        {
            Label = label,
            Action = action,
            MaxRetries = maxRetries,
            Attempts = 0,
            EnqueuedAt = DateTime.UtcNow
        });
        AppLogger.Core.Info($"DeadLetterQueue: enqueued '{label}' (queue size: {_queue.Count})");
    }

    public async Task RetryAllAsync()
    {
        if (_isRetrying) return;
        if (!await _retryLock.WaitAsync(0)) return;

        try
        {
            _isRetrying = true;
            var retryItems = new ConcurrentQueue<DeadLetterItem>();

            while (_queue.TryDequeue(out var item))
            {
                if (item.Attempts >= item.MaxRetries)
                {
                    AppLogger.Core.Warning($"DeadLetterQueue: dropped '{item.Label}' after {item.Attempts} attempts");
                    continue;
                }

                try
                {
                    item.Attempts++;
                    await item.Action();
                    AppLogger.Core.Info($"DeadLetterQueue: '{item.Label}' succeeded on retry #{item.Attempts}");
                }
                catch (Exception ex)
                {
                    AppLogger.Core.Error($"DeadLetterQueue: '{item.Label}' retry #{item.Attempts} failed", ex);
                    retryItems.Enqueue(item);

                    // Exponential backoff between retries
                    var delay = Math.Min(30_000, 1000 * Math.Pow(2, item.Attempts));
                    await Task.Delay((int)delay);
                }
            }

            // Re-enqueue failed items
            while (retryItems.TryDequeue(out var failed))
                _queue.Enqueue(failed);
        }
        finally
        {
            _isRetrying = false;
            _retryLock.Release();
        }
    }

    public int Count => _queue.Count;

    private class DeadLetterItem
    {
        public string Label { get; set; } = "";
        public Func<Task> Action { get; set; } = () => Task.CompletedTask;
        public int MaxRetries { get; set; }
        public int Attempts { get; set; }
        public DateTime EnqueuedAt { get; set; }
    }
}
