using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

// The Device sync card is a status readout. The app also syncs on its own every time it becomes active, which is every
// time Settings opens. Playing "Syncing…" then "Synced" for those runs made the card flash (fixed on macOS in
// BasicSyncStatusView); the Windows card kept its "confirmed" flag per window, so every fresh Settings window flashed.
public sealed class SyncCardPolicyTests
{
    [Fact]
    public void ABackgroundRunAfterAConfirmedSyncStaysOutOfSight()
    {
        Assert.False(SyncCardPolicy.ShowsProgress(paid: true, serviceSyncing: true, userStarted: false, confirmed: true));
        Assert.True(SyncCardPolicy.IsHiddenBackgroundRun(paid: true, serviceSyncing: true, userStarted: false, confirmed: true));
    }

    [Fact]
    public void TheFirstRunOfASessionShowsWhatItIsWaitingFor()
    {
        Assert.True(SyncCardPolicy.ShowsProgress(paid: true, serviceSyncing: true, userStarted: false, confirmed: false));
    }

    [Fact]
    public void ARunTheUserStartedAlwaysShowsProgress()
    {
        Assert.True(SyncCardPolicy.ShowsProgress(paid: true, serviceSyncing: true, userStarted: true, confirmed: true));
        Assert.False(SyncCardPolicy.IsHiddenBackgroundRun(paid: true, serviceSyncing: true, userStarted: true, confirmed: true));
    }

    [Fact]
    public void AFreePlanNeverShowsProgress()
    {
        Assert.False(SyncCardPolicy.ShowsProgress(paid: false, serviceSyncing: true, userStarted: true, confirmed: false));
    }

    [Fact]
    public void TheTitleDoesNotSayingSyncingDuringAHiddenRun()
    {
        Assert.Equal("Synced across your devices.", SyncCardPolicy.Title(paid: true, showsProgress: false, hiddenRun: true, status: "Syncing…"));
        Assert.Equal("Syncing…", SyncCardPolicy.Title(paid: true, showsProgress: true, hiddenRun: false, status: "Syncing…"));
        Assert.Equal("Take your setup everywhere", SyncCardPolicy.Title(paid: false, showsProgress: false, hiddenRun: false, status: "x"));
    }
}
