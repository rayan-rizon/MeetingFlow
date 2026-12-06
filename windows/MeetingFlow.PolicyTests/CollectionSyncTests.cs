using System.Collections.ObjectModel;
using System.Collections.Specialized;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// The live transcript list is updated in place. A Clear() + re-add made the ItemsRepeater rebuild every
/// row on each new line, and the whole transcript blinked (live Windows meeting, 2026-12-06).
public sealed class CollectionSyncTests
{
    private sealed class Row(string text) { public string Text { get; } = text; }

    private static (ObservableCollection<Row> list, List<NotifyCollectionChangedAction> actions) Watch(params Row[] rows)
    {
        var list = new ObservableCollection<Row>(rows);
        var actions = new List<NotifyCollectionChangedAction>();
        list.CollectionChanged += (_, e) => actions.Add(e.Action);
        return (list, actions);
    }

    [Fact]
    public void ANewNewestLineIsOneInsertNeverAReset()
    {
        Row a = new("a"), b = new("b"), c = new("c");
        var (list, actions) = Watch(b, a);
        CollectionSync.SyncTo(list, new[] { c, b, a });
        Assert.Equal(new[] { c, b, a }, list);
        Assert.Equal(new[] { NotifyCollectionChangedAction.Add }, actions);
    }

    [Fact]
    public void AFilterRemovesOnlyTheRowsItHides()
    {
        Row a = new("a"), b = new("b"), c = new("c");
        var (list, actions) = Watch(c, b, a);
        CollectionSync.SyncTo(list, new[] { c, a });
        Assert.Equal(new[] { c, a }, list);
        Assert.DoesNotContain(NotifyCollectionChangedAction.Reset, actions);
    }

    [Fact]
    public void ReorderingAndClearingStillLandOnTheWantedList()
    {
        Row a = new("a"), b = new("b"), c = new("c");
        var (list, actions) = Watch(a, b, c);
        CollectionSync.SyncTo(list, new[] { c, b, a });
        Assert.Equal(new[] { c, b, a }, list);
        CollectionSync.SyncTo(list, Array.Empty<Row>());
        Assert.Empty(list);
        Assert.DoesNotContain(NotifyCollectionChangedAction.Reset, actions);
    }
}
