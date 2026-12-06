using System.Collections.Generic;
using System.Collections.ObjectModel;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Brings an observable list to a wanted order with the fewest inserts, moves and removals, matching items by
/// reference. The live transcript used to Clear() and re-add every row on each new line: the ItemsRepeater
/// rebuilt every row and the whole transcript blinked (seen in a live Windows meeting, 2026-12-06).
/// </summary>
public static class CollectionSync
{
    public static void SyncTo<T>(ObservableCollection<T> target, IReadOnlyList<T> wanted) where T : class
    {
        for (int i = 0; i < wanted.Count; i++)
        {
            var item = wanted[i];
            if (i < target.Count && ReferenceEquals(target[i], item)) continue;
            int found = -1;
            for (int j = i + 1; j < target.Count; j++)
            {
                if (ReferenceEquals(target[j], item)) { found = j; break; }
            }
            if (found >= 0) target.Move(found, i);
            else target.Insert(i, item);
        }
        while (target.Count > wanted.Count) target.RemoveAt(target.Count - 1);
    }
}
