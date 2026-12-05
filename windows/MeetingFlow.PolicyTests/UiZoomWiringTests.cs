using System.Text.RegularExpressions;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// Every app window takes the display zoom, and every DIP-to-pixel conversion includes it; otherwise a
/// window's content would draw 1.25x larger than the window sized for it on a 100% display.
public sealed class UiZoomWiringTests
{
    private static string Views()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Views"))) dir = dir.Parent;
        return Path.Combine(dir!.FullName, "MeetingFlow.WinUI");
    }

    [Fact]
    public void EveryWindowAttachesTheZoom()
    {
        var root = Views();
        var windows = Directory.GetFiles(Path.Combine(root, "Views"), "*.cs")
            .Where(f => Regex.IsMatch(File.ReadAllText(f), @"partial class \w+\s*:\s*Window\b|class \w+\s*:\s*Window\b"))
            .Select(Path.GetFileName).ToArray();
        Assert.NotEmpty(windows);
        foreach (var file in windows)
        {
            var name = file!.Split('.')[0];
            var sources = Directory.GetFiles(Path.Combine(root, "Views"), name + "*.cs").Select(File.ReadAllText);
            Assert.True(sources.Any(s => s.Contains("UiZoom.Attach(this)")), $"{name} does not call UiZoom.Attach(this)");
        }
    }

    [Fact]
    public void WindowScaleConversionsIncludeTheZoom()
    {
        var helper = File.ReadAllText(Path.Combine(Views(), "Services", "Platform", "WindowHelper.cs"));
        Assert.Contains("GetDisplayScale(window) * UiZoom.For(window)", helper);
        // No view converts window pixels with the raw XamlRoot scale, which leaves the zoom out.
        foreach (var file in Directory.GetFiles(Path.Combine(Views(), "Views"), "*.cs"))
            Assert.DoesNotContain("XamlRoot?.RasterizationScale", File.ReadAllText(file));
    }

    [Fact]
    public void AZoomedWindowIsRecomposedAfterEveryResize()
    {
        // 2 of 13 minimizes left an empty pill: the resize cleared the surface after the last change.
        var zoom = File.ReadAllText(Path.Combine(Views(), "Services", "UI", "UiZoom.cs"));
        Assert.Contains("if (args.DidSizeChange) RecomposeAfterResize(panel);", zoom);
    }

    [Fact]
    public void TheOverlayRootNeverShowsItsShortcutAsATooltip()
    {
        var init = File.ReadAllText(Path.Combine(Views(), "Views", "OverlayWindow.Initialization.cs"));
        Assert.Contains("RootGrid.KeyboardAcceleratorPlacementMode = KeyboardAcceleratorPlacementMode.Hidden;", init);
    }
}
