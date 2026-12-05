using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// Native size is the standard on every display (user decision 2026-12-06): the overlay keeps the Mac's
/// logical sizes and only Windows' own display scaling enlarges it. An explicit MF_UI_ZOOM still opts in.
public sealed class UiZoomPolicyTests
{
    [Theory]
    [InlineData(1.00, 1920, 1032)]   // 24" 1080p at 100%: was zoomed 1.25x, which made the bar look oversized
    [InlineData(1.25, 1920, 1032)]
    [InlineData(1.50, 2560, 1400)]
    [InlineData(2.00, 3840, 2100)]
    [InlineData(1.00, 1366, 728)]
    [InlineData(1.00, 2560, 1400)]
    public void EveryDisplayGetsNativeSize(double raster, int workW, int workH)
    {
        Assert.Equal(1.0, UiZoomPolicy.Zoom(raster, workW, workH));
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
