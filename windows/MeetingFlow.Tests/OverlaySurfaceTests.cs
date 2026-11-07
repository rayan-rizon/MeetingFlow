using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>The overlay glass recipe; the Swift twin is OverlaySurface in LiquidGlassSupport.swift.</summary>
public sealed class OverlaySurfaceTests
{
    [Theory]
    [InlineData(0.2, 0.0)]
    [InlineData(0.6, 0.5)]
    [InlineData(1.0, 1.0)]
    [InlineData(0.0, 0.0)]   // below the floor clamps
    [InlineData(2.0, 1.0)]   // above the top clamps
    public void WeightRunsFromTheFloorToTheTop(double opacity, double expected) =>
        Assert.Equal(expected, OverlaySurface.Weight(opacity), 6);

    [Fact]
    public void AtTheFloorThePanelIsClearGlassWithAFaintTint()
    {
        Assert.Equal(0.08, OverlaySurface.SurfaceAlpha(0.2), 6);
        Assert.Equal(0.0, OverlaySurface.MaterialOpacity(0.2), 6);
    }

    [Theory]
    [InlineData(0.2)]
    [InlineData(0.4)]
    [InlineData(0.6)]
    public void ThereIsNoBlurUpToSixtyPercent(double opacity) =>
        Assert.Equal(0.0, OverlaySurface.MaterialOpacity(opacity), 6);

    [Fact]
    public void BlurCrossfadesInAboveSixtyPercentAndCapsAtHalf()
    {
        Assert.Equal(0.25, OverlaySurface.MaterialOpacity(0.8), 6);
        Assert.Equal(0.5, OverlaySurface.MaterialOpacity(1.0), 6);
    }

    [Fact]
    public void TheSurfaceTintGrowsToSeventyFourPercent()
    {
        Assert.Equal(0.575, OverlaySurface.SurfaceAlpha(0.8), 6);
        Assert.Equal(0.74, OverlaySurface.SurfaceAlpha(1.0), 6);
    }

    [Theory]
    [InlineData(0.2, true, 0.58)]
    [InlineData(1.0, true, 0.88)]
    [InlineData(0.2, false, 0.56)]
    [InlineData(1.0, false, 0.88)]
    public void ReadingCardsKeepAFloorThatStaysLegible(double opacity, bool dark, double expected) =>
        Assert.Equal(expected, OverlaySurface.ReadingSurfaceAlpha(opacity, dark), 6);

    [Fact]
    public async Task DismissibleBannersAutoClearAfterConfiguredDelayAndResetOnReplacement()
    {
        Assert.Equal(TimeSpan.FromSeconds(6), OverlayViewModel.BannerAutoDismissDelay);

        CancellationTokenSource? slot = null;
        var current = "First warning";
        var firstFired = false;

        OverlayViewModel.ScheduleBannerAutoDismiss(ref slot, current, TimeSpan.FromMilliseconds(80), () =>
        {
            firstFired = true;
            if (current == "First warning") current = string.Empty;
        });

        // Replacing the message before expiry cancels the previous timer and starts a fresh one.
        current = "Second warning";
        OverlayViewModel.ScheduleBannerAutoDismiss(ref slot, current, TimeSpan.FromMilliseconds(45), () =>
        {
            if (current == "Second warning") current = string.Empty;
        });

        var deadline = DateTime.UtcNow.AddSeconds(2);
        while (!string.IsNullOrEmpty(current) && DateTime.UtcNow < deadline)
            await Task.Delay(15);

        Assert.False(firstFired);
        Assert.Equal(string.Empty, current);
        OverlayViewModel.ScheduleBannerAutoDismiss(ref slot, string.Empty, TimeSpan.FromMilliseconds(45), () => { });
        Assert.Null(slot);
    }
}
