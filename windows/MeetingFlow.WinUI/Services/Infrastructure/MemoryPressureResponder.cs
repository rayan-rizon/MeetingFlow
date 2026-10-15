using System;
using System.Collections.Generic;
using System.Linq;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// A single piece of memory the app is willing to give back under pressure.
/// Modelled as data so the policy (what is dropped at which level) can be
/// asserted without a live event bus or the singletons the actions touch.
/// </summary>
public enum MemoryPressureReliefAction
{
    /// <summary>Stop starting speculative work and cancel what is in flight.</summary>
    PausePrefetching,
    /// <summary>Let speculative work start again.</summary>
    ResumePrefetching,
    /// <summary>Drop the cached readings of the user's screen (up to 24 analyses).</summary>
    DropScreenReadingCache,
    /// <summary>Drop the follow-up/silence suggestion caches. Costs API calls to refill, so critical only.</summary>
    DropSuggestionCaches,
}

/// <summary>
/// Applies the app's memory-relief policy when pressure is reported. Port of
/// macOS <c>MemoryPressureResponder</c>: <see cref="MemoryPressureHandler"/>
/// decides that pressure happened and performs the cleanups it owns (response
/// cache, speech model); this decides what everything else gives up.
/// </summary>
public sealed class MemoryPressureResponder
{
    public static readonly MemoryPressureResponder Shared = new();

    private readonly object _lock = new();
    private bool _started;

    /// <summary>
    /// The level whose relief was last applied. The OS repeats Warning for as long
    /// as the condition holds; relief must not re-run for a level already in effect.
    /// </summary>
    private MemoryPressureLevel _lastAppliedLevel = MemoryPressureLevel.Normal;

    private MemoryPressureResponder() { }

    /// <summary>
    /// Warning gives up only what costs nothing to rebuild: prefetching stops and
    /// screen readings are dropped. Critical additionally gives up caches that cost
    /// real money to refill. Normal lifts the restraint; dropped caches simply refill.
    /// </summary>
    public static IReadOnlyList<MemoryPressureReliefAction> ActionsFor(MemoryPressureLevel level) => level switch
    {
        MemoryPressureLevel.Warning => new[]
        {
            MemoryPressureReliefAction.PausePrefetching,
            MemoryPressureReliefAction.DropScreenReadingCache,
        },
        MemoryPressureLevel.Critical => new[]
        {
            MemoryPressureReliefAction.PausePrefetching,
            MemoryPressureReliefAction.DropScreenReadingCache,
            MemoryPressureReliefAction.DropSuggestionCaches,
        },
        _ => new[] { MemoryPressureReliefAction.ResumePrefetching },
    };

    /// <summary>Begin responding to pressure events. Idempotent.</summary>
    public void Start()
    {
        lock (_lock)
        {
            if (_started) return;
            _started = true;
        }
        EventBus.Shared.OnMemoryPressureChanged += OnPressureChanged;
    }

    /// <summary>Stop responding. Any restraint applied is lifted first so teardown cannot leave prefetching paused forever.</summary>
    public void Stop()
    {
        lock (_lock)
        {
            if (!_started) return;
            _started = false;
        }
        EventBus.Shared.OnMemoryPressureChanged -= OnPressureChanged;

        bool wasElevated;
        lock (_lock)
        {
            wasElevated = _lastAppliedLevel != MemoryPressureLevel.Normal;
            _lastAppliedLevel = MemoryPressureLevel.Normal;
        }
        if (wasElevated) Apply(ActionsFor(MemoryPressureLevel.Normal));
    }

    private void OnPressureChanged(MemoryPressureLevel level) => Handle(level);

    /// <returns>True if this was a real transition and relief was applied; false if the level was already in effect.</returns>
    internal bool Handle(MemoryPressureLevel level)
    {
        IReadOnlyList<MemoryPressureReliefAction> actions;
        lock (_lock)
        {
            if (level == _lastAppliedLevel) return false;
            _lastAppliedLevel = level;
            actions = ActionsFor(level);
        }

        AppLogger.Core.Info($"Memory relief ({level}): {string.Join(", ", actions.Select(a => a.ToString()))}");
        Apply(actions);
        return true;
    }

    private static void Apply(IEnumerable<MemoryPressureReliefAction> actions)
    {
        foreach (var action in actions)
        {
            try
            {
                switch (action)
                {
                    case MemoryPressureReliefAction.PausePrefetching:
                        PrefetchManager.Shared.Pause();
                        break;
                    case MemoryPressureReliefAction.ResumePrefetching:
                        PrefetchManager.Shared.Resume();
                        break;
                    case MemoryPressureReliefAction.DropScreenReadingCache:
                        CodeAnalysisService.Shared.ClearAnalysisCache();
                        break;
                    case MemoryPressureReliefAction.DropSuggestionCaches:
                        PrefetchManager.Shared.ClearSuggestionCaches();
                        break;
                }
            }
            catch (Exception ex)
            {
                AppLogger.Core.Warning($"Memory relief action {action} failed: {ex.Message}");
            }
        }
    }
}
