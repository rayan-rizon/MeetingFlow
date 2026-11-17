using Xunit;

namespace MeetingFlow.PolicyTests;

// Measured against the macOS Settings window (1:1, same 980 pt width): page padding 24, 17 pt bold titles, 12 pt
// subtitles, switches no taller than a Mac switch, and the "When to Answer" check-circle rows.
public sealed class SettingsLayoutParityTests
{
    private static string Xaml()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Views"))) dir = dir.Parent;
        return File.ReadAllText(Path.Combine(dir!.FullName, "MeetingFlow.WinUI", "Views", "SettingsWindow.xaml"));
    }

    [Fact]
    public void Page_UsesMacPaddingAndTitleSizes()
    {
        var xaml = Xaml();
        Assert.Contains("<Grid x:Name=\"ContentGrid\" Margin=\"24\">", xaml);
        Assert.Contains("<Setter Property=\"FontSize\" Value=\"17\"/>", xaml);
    }

    [Fact]
    public void Switches_AreCompact()
    {
        var xaml = Xaml();
        Assert.Contains("<Style TargetType=\"ToggleSwitch\">", xaml);
        Assert.Contains("<Setter Property=\"Margin\" Value=\"0,-8\"/>", xaml);
    }

    [Fact]
    public void ReplyModeRows_AreCheckCircleRows()
    {
        var xaml = Xaml();
        Assert.Contains("ReplyModeRadioStyle", xaml);
        Assert.Contains("Glyph=\"check-circle\"", xaml);
        Assert.DoesNotContain("Padding=\"10,8\" HorizontalAlignment=\"Stretch\">", xaml);
    }
}
