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
        Assert.Contains("<Style TargetType=\"ToggleSwitch\" BasedOn=\"{StaticResource MacToggleSwitchStyle}\">", xaml);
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

// Light mode, measured from macOS snapshots of the same Settings tabs.
public sealed class SettingsLightParityTests
{
    private static string Read(params string[] parts)
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Views"))) dir = dir.Parent;
        return File.ReadAllText(Path.Combine(new[] { dir!.FullName, "MeetingFlow.WinUI" }.Concat(parts).ToArray()));
    }

    [Fact]
    public void LightPalette_UsesMacPageSidebarAndDividerColours()
    {
        var src = Read("Views", "SettingsWindow.xaml.cs");
        Assert.Contains("palette.Choose(Color.FromArgb(255, 239, 239, 239), Color.FromArgb(255, 65, 65, 65))", src);
        Assert.Contains("\"SidebarBg\", palette.Choose(Color.FromArgb(255, 247, 247, 247)", src);
        Assert.Contains("\"SidebarDivider\", palette.Choose(Color.FromArgb(255, 228, 228, 228)", src);
        Assert.Contains("\"TitleBandBg\", palette.Choose(Color.FromArgb(255, 247, 247, 247)", src);
    }

    [Fact]
    public void LightSectionCards_AreFlatLikeMac()
    {
        var generic = Read("Themes", "Generic.xaml");
        var light = generic.Substring(generic.IndexOf("<ResourceDictionary x:Key=\"Light\">", StringComparison.Ordinal));
        light = light.Substring(0, light.IndexOf("<ResourceDictionary x:Key=\"HighContrast\">", StringComparison.Ordinal));
        Assert.Contains("x:Key=\"SectionCardBrush\" Color=\"Transparent\"", light);
        Assert.Contains("x:Key=\"SectionCardSheenBrush\" Color=\"Transparent\"", light);
        Assert.Contains("x:Key=\"SectionCardRimBrush\" Color=\"Transparent\"", light);
    }

    [Fact]
    public void SettingsWindow_IsMac980By768WithTitleBand()
    {
        var src = Read("Views", "SettingsWindow.xaml.cs");
        Assert.Contains("const int TitleBand = 28;", src);
        Assert.Contains("(740 + TitleBand) * scale", src);
        Assert.Contains("new WindowSizeConstraints(this, 920, 620 + TitleBand, 1100, 820 + TitleBand)", src);
    }
}
