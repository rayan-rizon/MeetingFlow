using System.Xml.Linq;
using Xunit;

namespace MeetingFlow.PolicyTests;

// Stealth Mode draws a silver rim around the whole window (macOS StealthRim). On Windows the rim in Settings sat in
// the sidebar column only, and the overlay's rim was a real border on the panel, so turning Stealth on or off moved
// every control inside it by a pixel.
public sealed class StealthRimTests
{
    private static string WinUiRoot()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Views"))) dir = dir.Parent;
        return Path.Combine(dir!.FullName, "MeetingFlow.WinUI");
    }

    [Theory]
    [InlineData("StealthRimGlow")]
    [InlineData("StealthRim")]
    [InlineData("StealthRimSweep")]
    public void SettingsRimCoversTheWholeWindowNotJustTheSidebar(string name)
    {
        var doc = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "SettingsWindow.xaml"));
        XNamespace x = "http://schemas.microsoft.com/winfx/2006/xaml";
        var rim = doc.Descendants().Single(e => e.Attribute(x + "Name")?.Value == name);
        Assert.Equal("2", rim.Attribute("Grid.ColumnSpan")?.Value);
    }

    [Fact]
    public void OverlayRimNeverChangesThePanelsBorder()
    {
        var code = File.ReadAllText(Path.Combine(WinUiRoot(), "Views", "OverlayWindow.WindowShape.cs"));
        var start = code.IndexOf("private void ApplyStealthRim()", StringComparison.Ordinal);
        var body = code[start..code.IndexOf("private void UpdateContainerShape", start, StringComparison.Ordinal)];
        Assert.DoesNotContain("MainContainer.BorderThickness", body);
        Assert.DoesNotContain("MainContainer.BorderBrush", body);
    }

    [Fact]
    public void SyncNowIsANeutralPillUntilSyncNeedsAttention()
    {
        // BasicSyncStatusView: .pill while idle/syncing/synced, .pillProminent only for Retry/review.
        var xaml = File.ReadAllText(Path.Combine(WinUiRoot(), "Views", "SettingsWindow.xaml"));
        Assert.DoesNotContain("<controls:PrimaryPillButton x:Name=\"SyncActionButton\"", xaml);
        var code = File.ReadAllText(Path.Combine(WinUiRoot(), "Views", "SettingsWindow.SyncCard.cs"));
        Assert.Contains("SyncActionButton.Background", code);
    }
}
