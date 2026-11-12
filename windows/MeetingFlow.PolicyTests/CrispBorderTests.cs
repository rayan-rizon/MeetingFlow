using System.Text.RegularExpressions;
using Xunit;

namespace MeetingFlow.PolicyTests;

// At 100% display scale a 0.5, 0.6 or 0.75 DIP border has no whole-pixel width: layout rounding snaps each edge
// differently, so button, pill and keycap outlines come out jagged. A hairline is one whole pixel.
public sealed class CrispBorderTests
{
    private static string WinUiRoot()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Views"))) dir = dir.Parent;
        return Path.Combine(dir?.FullName ?? throw new DirectoryNotFoundException("MeetingFlow.WinUI"), "MeetingFlow.WinUI");
    }

    private static IEnumerable<string> Sources(string pattern) =>
        new[] { "Views", "Controls", "Themes" }.Select(d => Path.Combine(WinUiRoot(), d))
            .Where(Directory.Exists)
            .SelectMany(d => Directory.EnumerateFiles(d, pattern, SearchOption.AllDirectories))
            .Concat(pattern == "*.xaml" ? [Path.Combine(WinUiRoot(), "App.xaml")] : []);

    private static bool IsFractionalHairline(string number) =>
        double.TryParse(number, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var v) && v > 0 && v < 1;

    [Fact]
    public void XamlBordersAreWholePixels()
    {
        var offenders = from file in Sources("*.xaml")
                        from Match m in Regex.Matches(File.ReadAllText(file), @"BorderThickness=""([^""]*)""")
                        where m.Groups[1].Value.Split(',').Any(IsFractionalHairline)
                        select $"{Path.GetFileName(file)}: BorderThickness=\"{m.Groups[1].Value}\"";
        Assert.Empty(offenders.Distinct());
    }

    [Fact]
    public void CodeBuiltBordersAreWholePixels()
    {
        var offenders = from file in Sources("*.cs")
                        from Match m in Regex.Matches(File.ReadAllText(file), @"BorderThickness\s*=\s*new\s+Thickness\(([^)]*)\)")
                        where m.Groups[1].Value.Split(',').Any(IsFractionalHairline)
                        select $"{Path.GetFileName(file)}: Thickness({m.Groups[1].Value})";
        Assert.Empty(offenders.Distinct());
    }

    [Fact]
    public void StyleSettersUseWholePixelBorders()
    {
        // <Setter Property="BorderThickness" Value="0.5"/> sets the same hairline through a style.
        var offenders = from file in Sources("*.xaml")
                        from Match m in Regex.Matches(File.ReadAllText(file), @"Property=""BorderThickness""\s+Value=""([^""]*)""")
                        where m.Groups[1].Value.Split(',').Any(IsFractionalHairline)
                        select $"{Path.GetFileName(file)}: Setter BorderThickness={m.Groups[1].Value}";
        Assert.Empty(offenders.Distinct());
    }

    // A Border ring is the difference of two separately anti-aliased rounded shapes, so on a curve its coverage drifts
    // pixel to pixel and a 1px hairline reads as dotted/pixelated at 100% scale. A stroked Rectangle strokes inside its
    // own bounds with one even coverage, landing on exactly one pixel row.
    [Fact]
    public void DefaultButtonDrawsItsOutlineAsAStrokedShapeNotARing()
    {
        var doc = System.Xml.Linq.XDocument.Load(Path.Combine(Dir("Themes"), "Shared.xaml"));
        var style = doc.Descendants().Single(e => e.Attribute(System.Xml.Linq.XNamespace.Get("http://schemas.microsoft.com/winfx/2006/xaml") + "Key")?.Value == "RoundedButtonStyle");
        var surface = style.Descendants().Single(e => e.Attribute(System.Xml.Linq.XNamespace.Get("http://schemas.microsoft.com/winfx/2006/xaml") + "Name")?.Value == "Surface");
        Assert.Null(surface.Attribute("BorderThickness"));
        Assert.Contains(style.Descendants(), e => e.Name.LocalName == "Rectangle");
    }

    [Fact]
    public void BarCapsulesUseTheCrispOutline()
    {
        var xaml = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        var rings = System.Text.RegularExpressions.Regex.Matches(xaml, "<Border\\b[^>]*BorderBrush=\"\\{StaticResource GlassCapsuleEdge\\}\"[^>]*>");
        Assert.NotEmpty(rings);
        foreach (System.Text.RegularExpressions.Match m in rings)
            Assert.Contains("controls:CrispBorder.IsOn=\"True\"", m.Value);
    }

    [Fact]
    public void RefineChipsDrawAStrokedOutline()
    {
        var xaml = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        var start = xaml.IndexOf("x:Key=\"OverlayIntentChipStyle\"", StringComparison.Ordinal);
        var style = xaml[start..xaml.IndexOf("</Style>", start, StringComparison.Ordinal)];
        Assert.Contains("<Rectangle", style);
        Assert.DoesNotContain("BorderThickness=\"{TemplateBinding BorderThickness}\"", style);
    }

    [Fact]
    public void PrimaryPillSurfaceUsesTheCrispOutline()
    {
        var xaml = File.ReadAllText(Path.Combine(Dir("Themes"), "Generic.xaml"));
        var surface = System.Text.RegularExpressions.Regex.Match(xaml, "<Border x:Name=\"Surface\"[^>]*>").Value;
        Assert.Contains("controls:CrispBorder.IsOn=\"True\"", surface);
    }

    [Fact]
    public void ComboBoxChromeUsesTheCrispOutline()
    {
        var combo = File.ReadAllText(Path.Combine(Dir("Controls"), "RoundedComboBox.cs"));
        Assert.Contains("CrispBorder.SetIsOn", combo);
    }

    [Fact]
    public void OutlineFollowsTheButtonsBorderThickness()
    {
        // Buttons styled borderless (the Sign up tab, the password eye) must not gain an outline from the template.
        var capsule = File.ReadAllText(Path.Combine(Dir("Controls"), "Capsule.cs"));
        Assert.Contains("control.BorderThickness", capsule);
        Assert.Contains("Visibility", capsule);
    }

    // The bar stretches its buttons and tightens them on narrow windows by rewriting each capsule's Padding after the
    // outline was laid out. The outline reaches the outer edge through a negative margin derived from that padding,
    // so it has to follow every change, or the stroke stays at the old size inside a wider fill (a doubled capsule).
    [Fact]
    public void OutlineMarginFollowsEveryPaddingChange()
    {
        var crisp = File.ReadAllText(Path.Combine(Dir("Controls"), "CrispBorder.cs"));
        Assert.Contains("RegisterPropertyChangedCallback(Border.PaddingProperty", crisp);
        Assert.Contains("SyncPadding", crisp);
    }

    [Fact]
    public void WindowOutlineAndGearRingAreWholePixels()
    {
        // 1.2 DIP (light theme) and 0.5 DIP (the gear's ring) have no whole-pixel width at 100% scale.
        var shape = File.ReadAllText(Path.Combine(Dir("Views"), "OverlayWindow.WindowShape.cs"));
        Assert.DoesNotContain("1.2", shape);
        var xaml = File.ReadAllText(Path.Combine(Dir("Views"), "OverlayWindow.xaml"));
        Assert.DoesNotContain("StrokeThickness=\"0.5\"", xaml);
    }

    private static string Dir(string sub)
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", sub))) dir = dir.Parent;
        return Path.Combine(dir!.FullName, "MeetingFlow.WinUI", sub);
    }
}
