using Xunit;

namespace MeetingFlow.PolicyTests;

// Switching Settings tabs froze the UI thread for 90-170 ms on the heavy pages (Overlay & Assistance, Plan & Billing,
// Audio & Models), because a collapsed page is measured, arranged and realised only when it first becomes visible.
// The sidebar pill also took ~500 ms to settle, which reads as lag on something used many times a session.
public sealed class SettingsTabSwitchTests
{
    private static string Root()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Views"))) dir = dir.Parent;
        return Path.Combine(dir!.FullName, "MeetingFlow.WinUI");
    }

    private static string SettingsSource() => string.Join("\n", Directory.GetFiles(Path.Combine(Root(), "Views"), "SettingsWindow*.cs").Select(File.ReadAllText));

    [Fact]
    public void DataAndPrivacyHasNoDeleteAllSessionsRowLikeMac()
    {
        // macOS Data & Privacy offers Response cache, Reset everything and Delete account; meetings are removed one at
        // a time in Meetings, and "Reset everything" still clears them all.
        var xaml = File.ReadAllText(Path.Combine(Root(), "Views", "SettingsWindow.xaml"));
        Assert.DoesNotContain("Delete All Sessions", xaml);
        Assert.Contains("Reset everything", xaml);
    }

    [Fact]
    public void LayoutCardPreviewAndPaddingAreClickable()
    {
        var doc = System.Xml.Linq.XDocument.Load(Path.Combine(Root(), "Views", "SettingsWindow.xaml"));
        System.Xml.Linq.XNamespace x = "http://schemas.microsoft.com/winfx/2006/xaml";
        var style = doc.Descendants().Single(e => e.Attribute(x + "Key")?.Value == "CompactCardButtonStyle");
        var surface = style.Descendants().Single(e => e.Attribute(x + "Name")?.Value == "ActionRoot");
        Assert.Equal("{TemplateBinding Background}", surface.Attribute("Background")?.Value);
    }

    [Fact]
    public void TheSidebarPillSettlesInUnderThreeHundredMilliseconds()
    {
        // A Windows checkout has CRLF line endings; the body search below looks for "}\n".
        var code = File.ReadAllText(Path.Combine(Root(), "Services", "UI", "AnimationHelper.cs")).Replace("\r\n", "\n");
        var start = code.IndexOf("public static void MoveSettingsSelection", StringComparison.Ordinal);
        var body = code[start..code.IndexOf("\n    }\n", start, StringComparison.Ordinal)];
        Assert.Contains("SettingsPillPeriodMs", code);
        var m = System.Text.RegularExpressions.Regex.Match(code, "SettingsPillPeriodMs = (\\d+)");
        Assert.True(m.Success && int.Parse(m.Groups[1].Value) <= 200, "natural period must be <= 200 ms");
        Assert.Contains("DampingRatio = 1f", body);
    }

    [Fact]
    public void DataLoadsAfterTheNewPageHasBeenShown()
    {
        // Refreshing the meetings list, the sessions or the subscription ran synchronously inside the selection change,
        // so the page only appeared once that work was done.
        var code = SettingsSource();
        var start = code.IndexOf("if (e.PropertyName == nameof(SettingsViewModel.SelectedTabIndex))", StringComparison.Ordinal);
        var block = code[start..];
        Assert.Contains("DispatcherQueuePriority.Low", block);
        var refresh = block.IndexOf("_meetingsPage.Refresh()", StringComparison.Ordinal);
        Assert.True(refresh > block.IndexOf("DispatcherQueuePriority.Low", StringComparison.Ordinal), "Refresh must sit inside the low-priority callback");
    }
}
