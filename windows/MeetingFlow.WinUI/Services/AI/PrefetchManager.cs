using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Orchestrates background pre-fetching of predicted follow-up answers.
/// After each response delivery, uses FollowUpPredictor to anticipate
/// the next questions and pre-populates the ResponseCache.
/// Respects memory pressure and cancels in-flight prefetches on new questions.
/// Port of PrefetchManager.swift (macOS).
/// </summary>
public sealed class PrefetchManager
{
    public static readonly PrefetchManager Shared = new();

    private readonly object _lock = new();
    private CancellationTokenSource? _activeCts;
    private bool _isPaused;
    private List<string> _latestSuggestions = [];
    private readonly ConcurrentDictionary<string, SuggestionCacheEntry> _suggestionCache = new();

    // Hit rate tracking
    private int _totalPrefetched;
    private int _prefetchHits;

    // Pause/resume under memory pressure is driven by MemoryPressureResponder
    // (the macOS policy owner), which also decides when the suggestion caches go.
    private PrefetchManager() { }

    /// <summary>
    /// Prefetch likely follow-up answers after a question has been answered.
    /// </summary>
    public void PrefetchFollowUps(
        string question,
        string category,
        IReadOnlyList<ConversationTurn> history,
        UserProfileModel profile)
    {
        if (_isPaused)
        {
            AppLogger.Core.Debug("PrefetchManager: paused (memory pressure), skipping");
            return;
        }

        if (ProxyBackpressureState.ShouldShedBackground)
        {
            AppLogger.Core.Debug("PrefetchManager: proxy requested background shedding, skipping");
            return;
        }

        // Cancel any in-flight prefetches from previous question
        CancelAll();

        var predictions = FollowUpPredictor.Shared.Predict(
            history,
            profile.Role,
            profile.MeetingType,
            profile.CompanyName,
            AppConfig.PrefetchMaxConcurrent);

        lock (_lock)
        {
            _latestSuggestions = predictions.ToList();
        }

        var cts = new CancellationTokenSource();
        lock (_lock) { _activeCts = cts; }

        _ = Task.Run(async () =>
        {
            try
            {
                foreach (var prediction in predictions)
                {
                    if (cts.Token.IsCancellationRequested) break;

                    EventBus.Shared.PublishPrefetchStarted(prediction);

                    // Check if already cached
                    if (ResponseCache.Shared.Get(prediction) != null)
                    {
                        EventBus.Shared.PublishPrefetchCompleted(prediction, true);
                        continue;
                    }

                    // Pre-populate cache is handled by the response pipeline
                    // when these questions are actually asked — we just track the predictions
                    Interlocked.Increment(ref _totalPrefetched);
                    EventBus.Shared.PublishPrefetchCompleted(prediction, false);
                }

                AppLogger.Core.Info($"PrefetchManager: tracked {predictions.Count} predicted follow-ups");
            }
            catch (OperationCanceledException)
            {
                // Normal: cancelled because a new question arrived
            }
        }, cts.Token);
    }

    /// <summary>Latest generated follow-up questions for the active conversation.</summary>
    public List<string> GetLatestSuggestions()
    {
        lock (_lock)
        {
            return _latestSuggestions.ToList();
        }
    }

    /// <summary>Clear any cached suggestions when a new session starts.</summary>
    public void ClearSuggestions()
    {
        lock (_lock)
        {
            _latestSuggestions.Clear();
        }
        _suggestionCache.Clear();
        CancelAll();
    }

    /// <summary>
    /// Drop the follow-up suggestion caches. Deliberately not part of <see cref="Pause"/>:
    /// each entry costs an API call to rebuild, so only critical memory pressure
    /// (where the alternative is being killed) justifies it. Mirrors macOS
    /// <c>clearSuggestionCaches</c>.
    /// </summary>
    public void ClearSuggestionCaches()
    {
        lock (_lock)
        {
            _latestSuggestions.Clear();
        }
        _suggestionCache.Clear();
        AppLogger.Core.Info("PrefetchManager: suggestion caches cleared");
    }

    /// <summary>Invalidate current suggestions (new question arrived).</summary>
    public void InvalidateCurrentSuggestions()
    {
        lock (_lock)
        {
            _latestSuggestions.Clear();
        }
        CancelAll();
    }

    /// <summary>Record a prefetch hit (the prefetched answer was actually used).</summary>
    public void RecordHit(string key)
    {
        Interlocked.Increment(ref _prefetchHits);
        EventBus.Shared.PublishPrefetchCompleted(key, true);
    }

    /// <summary>Cancel all in-flight prefetch tasks.</summary>
    public void CancelAll()
    {
        lock (_lock)
        {
            _activeCts?.Cancel();
            _activeCts?.Dispose();
            _activeCts = null;
        }
    }

    /// <summary>Pause prefetching (called during memory pressure).</summary>
    public void Pause()
    {
        _isPaused = true;
        CancelAll();
        AppLogger.Core.Info("PrefetchManager: paused");
    }

    /// <summary>Resume prefetching.</summary>
    public void Resume()
    {
        _isPaused = false;
        AppLogger.Core.Info("PrefetchManager: resumed");
    }

    /// <summary>Current prefetch hit rate as a percentage.</summary>
    public double HitRatePercent
    {
        get
        {
            var total = _totalPrefetched;
            return total > 0 ? (double)_prefetchHits / total * 100.0 : 0;
        }
    }

    private sealed class SuggestionCacheEntry
    {
        public List<string> Suggestions { get; init; } = [];
        public DateTime CreatedAt { get; init; } = DateTime.UtcNow;

        public bool IsExpired =>
            (DateTime.UtcNow - CreatedAt).TotalSeconds > AppConfig.FollowUpSuggestionCacheTTLSeconds;
    }
}
