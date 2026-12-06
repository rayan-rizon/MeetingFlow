using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// Classic with the transcript hidden hugs its buttons (user decision 2026-12-06): at the overlay's 880 the
/// bar's ~690 of buttons stretched Start, Screen and Show across the spare room.
public sealed class ClassicBarHugWidthTests
{
    [Theory]
    [InlineData(687.0, 880, 691)]   // the PC's idle bar: measured need 687
    [InlineData(703.2, 880, 708)]   // live bar, rounded up
    [InlineData(950.0, 880, 880)]   // never wider than the overlay it replaces
    [InlineData(120.0, 880, 360)]   // never a stub
    public void ClassicBarIsAsWideAsItsButtons(double need, int overlay, int expected)
    {
        Assert.Equal(expected, OverlayLayoutPolicy.ClassicBarHugWidth(need, overlay));
    }

    [Fact]
    public void TheBarWindowTakesTheHugWidthOnlyInClassic()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Views"))) dir = dir.Parent;
        var source = File.ReadAllText(Path.Combine(dir!.FullName, "MeetingFlow.WinUI", "Views", "OverlayWindow.xaml.cs"));
        Assert.Contains("private int CompactBarWidth => ClassicBarHugWidth ?? LegacyCompactBarWidth;", source);
        Assert.Contains("!IsRefinedLayout && _classicBarNeed > 0", source);
    }
}
