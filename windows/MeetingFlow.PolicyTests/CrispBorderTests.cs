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

    // Using BackgroundSizing="OuterBorderEdge" + UseLayoutRounding="True" renders the border on DirectComposition's
    // native SDF rounded-rect pipeline instead of overlaying a separate Shapes.Rectangle path over a Border fill,
    // preventing curve mismatch, corner fringes, and path-tessellation jaggies at 100% display scale.
    [Fact]
    public void DefaultButtonDrawsItsOutlineWithOuterBorderEdge()
    {
        var doc = System.Xml.Linq.XDocument.Load(Path.Combine(Dir("Themes"), "Shared.xaml"));
        var style = doc.Descendants().Single(e => e.Attribute(System.Xml.Linq.XNamespace.Get("http://schemas.microsoft.com/winfx/2006/xaml") + "Key")?.Value == "RoundedButtonStyle");
        var surface = style.Descendants().Single(e => e.Attribute(System.Xml.Linq.XNamespace.Get("http://schemas.microsoft.com/winfx/2006/xaml") + "Name")?.Value == "Surface");
        Assert.Equal("OuterBorderEdge", surface.Attribute("BackgroundSizing")?.Value);
        Assert.Equal("{TemplateBinding BorderThickness}", surface.Attribute("BorderThickness")?.Value);
        Assert.DoesNotContain(style.Descendants(), e => e.Name.LocalName == "Rectangle");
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
    public void RefineChipsDrawOutlineWithOuterBorderEdge()
    {
        var xaml = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        var start = xaml.IndexOf("x:Key=\"OverlayIntentChipStyle\"", StringComparison.Ordinal);
        var style = xaml[start..xaml.IndexOf("</Style>", start, StringComparison.Ordinal)];
        Assert.DoesNotContain("<Rectangle", style);
        Assert.Contains("BackgroundSizing=\"OuterBorderEdge\"", style);
        Assert.Contains("BorderThickness=\"{TemplateBinding BorderThickness}\"", style);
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

    [Fact]
    public void CrispBorderLeavesBordersToTheNativeRenderer()
    {
        // 2026-12-05, measured on the PC: the composition re-render (ShapeVisual into a 2x VisualSurface)
        // gave the same corner antialiasing as a native Border at 100%, and at 125% it dropped the bar
        // pills' fill and drew square blocks behind the keycaps. Native Borders are correct at every scale.
        var crisp = File.ReadAllText(Path.Combine(Dir("Controls"), "CrispBorder.cs"));
        foreach (var api in new[] { "CreateShapeVisual", "CreateVisualSurface", "SetElementChildVisual", "CreateSpriteShape" })
            Assert.DoesNotContain(api, crisp);
        Assert.Contains("UseLayoutRounding = true", crisp);   // whole-pixel edges stay
    }

    [Fact]
    public void SettingsGearBackplateUsesEvenSizedBorderNotOddEllipse()
    {
        var xaml = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        Assert.DoesNotContain("<Ellipse x:Name=\"SettingsGearBackplate\"", xaml);
        Assert.Contains("<Border x:Name=\"SettingsGearBackplate\"", xaml);
        var layoutStyle = File.ReadAllText(Path.Combine(Dir("Views"), "OverlayWindow.LayoutStyle.cs"));
        var liveBar = File.ReadAllText(Path.Combine(Dir("Views"), "OverlayWindow.LiveBar.cs"));
        Assert.DoesNotContain("SettingsGearButton.Width - 1", layoutStyle);
        Assert.DoesNotContain("gearSize - 1", liveBar);
    }

    [Fact]
    public void KeycapsDrawTheirOutlineAsAStrokeNotARing()
    {
        // The caps inside the Start and Answer buttons are small rounded rectangles: the corners of a 1px ring look dotted.
        var pair = File.ReadAllText(Path.Combine(Dir("Controls"), "KeycapPair.cs"));
        Assert.Contains("CrispBorder.SetIsOn(cap, true)", pair);
        var xaml = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        var style = xaml[xaml.IndexOf("x:Key=\"KeycapBorder\"", StringComparison.Ordinal)..];
        style = style[..style.IndexOf("</Style>", StringComparison.Ordinal)];
        Assert.Contains("controls:CrispBorder.IsOn", style);
    }

    [Fact]
    public void WindowOutlineAndGearRingAreWholePixels()
    {
        // 1.2 DIP (light theme) and 0.5 DIP (the gear's ring) have no whole-pixel width at 100% scale.
        var shape = File.ReadAllText(Path.Combine(Dir("Views"), "OverlayWindow.WindowShape.cs"));
        Assert.DoesNotContain("1.2", shape);
        var glass = File.ReadAllText(Path.Combine(Dir("Views"), "OverlayWindow.Glass.cs"));
        Assert.DoesNotContain("isDark ? 1.0 : 1.2", glass);
        var xaml = File.ReadAllText(Path.Combine(Dir("Views"), "OverlayWindow.xaml"));
        Assert.DoesNotContain("StrokeThickness=\"0.5\"", xaml);
    }

    [Fact]
    public void HoverSheenAndCardLayersUseCrispBorder()
    {
        var shared = File.ReadAllText(Path.Combine(Dir("Themes"), "Shared.xaml"));
        Assert.Contains("x:Name=\"Hover\"", shared);
        Assert.Contains("CornerRadius=\"{TemplateBinding CornerRadius}\" controls:CrispBorder.IsOn=\"True\"", shared);

        var generic = File.ReadAllText(Path.Combine(Dir("Themes"), "Generic.xaml"));
        Assert.Contains("x:Name=\"Sheen\" CornerRadius=\"13\" IsHitTestVisible=\"False\" controls:CrispBorder.IsOn=\"True\"", generic);
        Assert.Contains("Background=\"{ThemeResource SectionCardBrush}\"", generic);
        Assert.Contains("controls:CrispBorder.IsOn=\"True\"", generic);

        var overlay = File.ReadAllText(Path.Combine(Dir("Views"), "OverlayWindow.xaml"));
        Assert.Contains("x:Name=\"ButtonHover\" Background=\"White\" Opacity=\"0\" CornerRadius=\"{TemplateBinding CornerRadius}\" controls:CrispBorder.IsOn=\"True\"", overlay);
        Assert.Contains("x:Name=\"ChipHover\" CornerRadius=\"11\" Background=\"Transparent\" controls:CrispBorder.IsOn=\"True\"", overlay);
        Assert.Contains("<Setter Property=\"controls:ButtonMotion.IsOn\" Value=\"True\"/>", overlay);

        var settings = File.ReadAllText(Path.Combine(Dir("Views"), "SettingsWindow.xaml"));
        Assert.Contains("x:Name=\"ActionSheen\" Background=\"White\" Opacity=\"0\" CornerRadius=\"{TemplateBinding CornerRadius}\" IsHitTestVisible=\"False\" controls:CrispBorder.IsOn=\"True\"", settings);

        var backdrop = File.ReadAllText(Path.Combine(Dir("Services"), "UI", "RoundedAcrylicBackdrop.cs"));
        Assert.Contains("CompositionBorderMode.Soft", backdrop);
        Assert.Contains("CompositionBitmapInterpolationMode.Linear", backdrop);
    }

    [Fact]
    public void CircleHoverButtonAndCrispBorderPreserveHitTesting()
    {
        var overlay = File.ReadAllText(Path.Combine(Dir("Views"), "OverlayWindow.xaml"));
        var start = overlay.IndexOf("x:Key=\"CircleHoverButtonStyle\"", StringComparison.Ordinal);
        var style = overlay[start..overlay.IndexOf("</Style>", start, StringComparison.Ordinal)];
        Assert.Contains("<Grid x:Name=\"ButtonRoot\" Background=\"Transparent\">", style);
        Assert.Contains("IsHitTestVisible=\"False\"", style);

        // The Border keeps its own Background (nothing clears it to draw a replacement), so it stays hit-testable.
        var crisp = File.ReadAllText(Path.Combine(Dir("Controls"), "CrispBorder.cs"));
        Assert.DoesNotContain(".Background = null", crisp);
    }

    [Fact]
    public void AppIconMapsAllUsedSegoeFluentCodepointsToPhosphorVectors()
    {
        var appIcon = File.ReadAllText(Path.Combine(Dir("Controls"), "AppIcon.cs"));
        foreach (var hex in new[] { "E712", "E790", "E7F6", "E8C7", "EA8F", "ED14" })
            Assert.Contains($"\"\\u{hex}\"", appIcon);
    }

    private static string Dir(string sub)
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", sub))) dir = dir.Parent;
        return Path.Combine(dir!.FullName, "MeetingFlow.WinUI", sub);
    }
}
