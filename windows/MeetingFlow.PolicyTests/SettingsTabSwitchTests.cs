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

    [Fact]
    public void PagesAreWarmedInTheBackgroundSoTheFirstSwitchIsNotTheFirstLayout()
    {
        var code = File.ReadAllText(Path.Combine(Root(), "Views", "SettingsWindow.xaml.cs"));
        Assert.Contains("WarmTabPages", code);
        Assert.Contains("DispatcherQueuePriority.Low", code);
    }

    [Fact]
    public void TheSidebarPillSettlesInUnderThreeHundredMilliseconds()
    {
        var code = File.ReadAllText(Path.Combine(Root(), "Services", "UI", "AnimationHelper.cs"));
        var start = code.IndexOf("public static void MoveSettingsSelection", StringComparison.Ordinal);
        var body = code[start..code.IndexOf("}\n", start + 400, StringComparison.Ordinal)];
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
        var code = File.ReadAllText(Path.Combine(Root(), "Views", "SettingsWindow.xaml.cs"));
        var start = code.IndexOf("if (e.PropertyName == nameof(SettingsViewModel.SelectedTabIndex))", StringComparison.Ordinal);
        var block = code[start..code.IndexOf("// ── Destructive data actions", start, StringComparison.Ordinal)];
        Assert.Contains("DispatcherQueuePriority.Low", block);
        var refresh = block.IndexOf("_meetingsPage.Refresh()", StringComparison.Ordinal);
        Assert.True(refresh > block.IndexOf("DispatcherQueuePriority.Low", StringComparison.Ordinal), "Refresh must sit inside the low-priority callback");
    }
}
