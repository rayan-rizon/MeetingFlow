using System;
using System.Collections.Generic;

namespace MeetingFlow.WinUI.Services;

/// <summary>Atomic, per-action rolling-hour admission matching macOS SubscriptionService.</summary>
internal sealed class FeatureActionLimiter
{
    private readonly object _gate = new();
    private readonly Dictionary<string, Queue<DateTimeOffset>> _actions = new(StringComparer.Ordinal);

    public bool TryBegin(string action, int hourlyCap, DateTimeOffset now)
    {
        lock (_gate)
        {
            if (!_actions.TryGetValue(action, out var timestamps))
                _actions[action] = timestamps = new Queue<DateTimeOffset>();
            var cutoff = now.AddHours(-1);
            while (timestamps.TryPeek(out var first) && first <= cutoff)
                timestamps.Dequeue();
            if (timestamps.Count >= hourlyCap) return false;
            timestamps.Enqueue(now);
            return true;
        }
    }
}
