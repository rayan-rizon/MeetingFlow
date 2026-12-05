using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// Low-density displays get an app-level zoom so text, icons and edges have the pixels they have at 125%.
/// Measured 2026-12-05: the overlay at 125% looked sharp on a 24" 1080p screen, at 100% pixelated.
public sealed class UiZoomPolicyTests
{
    [Theory]
    [InlineData(1.00, 1920, 1032, 1.25)]   // 24" 1080p at 100%: lifted to the 125% look
    [InlineData(1.25, 1920, 1032, 1.0)]    // already 125%: nothing to add
    [InlineData(1.50, 2560, 1400, 1.0)]    // 150% and above: untouched
    [InlineData(2.00, 3840, 2100, 1.0)]    // 4K at 200%
    [InlineData(1.10, 2112, 1150, 1.125)]  // custom 110%: the step that stays at or under 1.25 overall
    [InlineData(1.00, 2560, 1400, 1.25)]   // 1440p at 100%
    public void ZoomBringsEveryDisplayUpToTheTargetScale(double raster, int workW, int workH, double expected)
    {
        Assert.Equal(expected, UiZoomPolicy.Zoom(raster, workW, workH));
    }

    [Theory]
    [InlineData(1.00, 1366, 728, 1.0)]     // 1366x768 laptop: 1.25 would leave too little room, 1.125 too
    [InlineData(1.00, 1280, 680, 1.0)]     // 720p
    [InlineData(1.00, 1600, 860, 1.125)]   // 1600x900: room for 1.125, not 1.25
    public void SmallWorkAreasStepTheZoomDownSoTheOverlayStillFits(double raster, int workW, int workH, double expected)
    {
        Assert.Equal(expected, UiZoomPolicy.Zoom(raster, workW, workH));
    }

    [Theory]
    [InlineData("1", 1.0)]
    [InlineData("1.25", 1.25)]
    [InlineData("3", 1.5)]      // clamped
    [InlineData("0.5", 1.0)]    // never shrinks
    public void AnExplicitOverrideIsClampedToASafeRange(string value, double expected)
    {
        Assert.Equal(expected, UiZoomPolicy.ParseOverride(value));
    }

    [Fact]
    public void AMissingOrBrokenOverrideIsIgnored()
    {
        Assert.Null(UiZoomPolicy.ParseOverride(null));
        Assert.Null(UiZoomPolicy.ParseOverride("auto"));
    }
}
