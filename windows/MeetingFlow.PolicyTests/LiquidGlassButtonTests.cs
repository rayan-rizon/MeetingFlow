using System.Globalization;
using System.Xml.Linq;
using Xunit;

namespace MeetingFlow.PolicyTests;

// macOS buttons are lit from above: a highlight at the top, a clear middle, a touch of depth below (the Start
// Meeting recipe, white@0.16 -> clear -> black@0.10, and the same for every capsule on the bar). A single flat
// translucent fill reads as a plain grey chip, not liquid glass.
public sealed class LiquidGlassButtonTests
{
    private static readonly XNamespace X = "http://schemas.microsoft.com/winfx/2006/xaml";
    private static XDocument Overlay() => XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));

    private static int Alpha(string argb) => int.Parse(argb.TrimStart('#')[..2], NumberStyles.HexNumber, CultureInfo.InvariantCulture);

    private static XElement Brush(string key) =>
        Overlay().Descendants().Single(e => e.Attribute(X + "Key")?.Value == key);

    [Theory]
    [InlineData("GlassCapsuleFill")]
    [InlineData("GlassCapsuleFillHover")]
    public void CapsuleFillIsLitFromAbove(string key)
    {
        var brush = Brush(key);
        Assert.Equal("LinearGradientBrush", brush.Name.LocalName);
        Assert.Equal("0.5,0", brush.Attribute("StartPoint")?.Value);
        Assert.Equal("0.5,1", brush.Attribute("EndPoint")?.Value);
        var stops = brush.Elements().Where(e => e.Name.LocalName == "GradientStop").OrderBy(e => double.Parse(e.Attribute("Offset")!.Value, CultureInfo.InvariantCulture)).ToArray();
        Assert.Equal(3, stops.Length);
        var alphas = stops.Select(s => Alpha(s.Attribute("Color")!.Value)).ToArray();
        Assert.True(alphas[0] > alphas[1] && alphas[1] > alphas[2], $"top > middle > bottom, got {string.Join(", ", alphas)}");
    }

    [Fact]
    public void HoverFillIsBrighterThanRestAtEveryStop()
    {
        int[] Stops(string key) => Brush(key).Elements().Where(e => e.Name.LocalName == "GradientStop")
            .OrderBy(e => double.Parse(e.Attribute("Offset")!.Value, CultureInfo.InvariantCulture))
            .Select(s => Alpha(s.Attribute("Color")!.Value)).ToArray();
        var rest = Stops("GlassCapsuleFill");
        var hover = Stops("GlassCapsuleFillHover");
        Assert.Equal(3, rest.Length);
        Assert.Equal(3, hover.Length);
        for (var i = 0; i < rest.Length; i++) Assert.True(hover[i] > rest[i], $"stop {i}: hover {hover[i]} vs rest {rest[i]}");
    }

    [Fact]
    public void ThemeCodeKeepsTheGradientCapsulesInStepWithTheTheme()
    {
        // SetLocalBrush only recolours a SolidColorBrush, so a gradient fill needs its own helper or light mode keeps
        // the dark-mode stops.
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Views"))) dir = dir.Parent;
        var code = File.ReadAllText(Path.Combine(dir!.FullName, "MeetingFlow.WinUI", "Views", "OverlayWindow.ThemeResources.cs"));
        Assert.Contains("SetLocalGlassFill(\"GlassCapsuleFill\"", code);
        Assert.Contains("SetLocalGlassFill(\"GlassCapsuleFillHover\"", code);
        Assert.DoesNotContain("SetLocalBrush(\"GlassCapsuleFill\"", code);
        Assert.DoesNotContain("SetLocalBrush(\"GlassCapsuleFillHover\"", code);
    }

    [Theory]
    [InlineData(true, false, new byte[] { 56, 30, 18 })]
    [InlineData(true, true, new byte[] { 82, 51, 38 })]
    [InlineData(false, false, new byte[] { 235, 204, 178 })]
    [InlineData(false, true, new byte[] { 255, 240, 224 })]
    public void GlassFillStopsMatchTheXamlDefaults(bool dark, bool hovered, byte[] expected) =>
        Assert.Equal(expected, MeetingFlow.WinUI.Services.GlassFill.Alphas(dark, hovered));

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void HoverBrightensEveryStopAndTheTopStaysBrightest(bool dark)
    {
        var rest = MeetingFlow.WinUI.Services.GlassFill.Alphas(dark, hovered: false);
        var hover = MeetingFlow.WinUI.Services.GlassFill.Alphas(dark, hovered: true);
        for (var i = 0; i < 3; i++) Assert.True(hover[i] > rest[i]);
        Assert.True(rest[0] > rest[1] && rest[1] > rest[2]);
    }

    [Fact]
    public void TheBarCapsulesAreDrawnFromTheSameGradientNotAFlatColour()
    {
        // ApplyGlassCapsuleHover replaces the capsule background in code; it used to paint a flat SolidColorBrush over
        // the gradient resource, which is why the bar's pills stayed plain.
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Views"))) dir = dir.Parent;
        var helper = File.ReadAllText(Path.Combine(dir!.FullName, "MeetingFlow.WinUI", "Services", "UI", "AnimationHelper.cs"));
        var start = helper.IndexOf("ApplyGlassCapsuleHover", StringComparison.Ordinal);
        var body = helper[start..Math.Min(helper.Length, start + 3500)];
        Assert.Contains("LinearGradientBrush", body);
        Assert.Contains("GlassFill.Alphas", body);
        Assert.DoesNotContain("new Microsoft.UI.Xaml.Media.SolidColorBrush(RestColor())", body);
    }

    [Fact]
    public void CapsuleRimIsBrightEnoughToReadAsRaisedGlass()
    {
        // The Mac Liquid Glass capsule has a clearly visible specular rim; at 22%/4% it dissolved into the bar.
        var stops = Brush("GlassCapsuleEdge").Elements().Where(e => e.Name.LocalName == "GradientStop")
            .OrderBy(e => double.Parse(e.Attribute("Offset")!.Value, CultureInfo.InvariantCulture))
            .Select(s => Alpha(s.Attribute("Color")!.Value)).ToArray();
        Assert.True(stops[0] >= 0x66, $"top rim alpha {stops[0]:X}");
        Assert.True(stops[^1] >= 0x24, $"bottom rim alpha {stops[^1]:X}");
    }

    [Fact]
    public void ButtonsAreTrueCapsulesAtAnyHeight()
    {
        // macOS Capsule() is fully round whatever the height. A fixed radius only made one height round: 14 left the
        // taller Settings buttons as rounded rectangles, and 999 turns the ends into pointed lens shapes because
        // WinUI scales the horizontal radius too. The radius has to follow the real height (Capsule.IsOn).
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Themes"))) dir = dir.Parent;
        var doc = XDocument.Load(Path.Combine(dir!.FullName, "MeetingFlow.WinUI", "Themes", "Shared.xaml"));
        foreach (var key in new[] { "RoundedButtonStyle", "PillButtonStyle" })
        {
            var style = doc.Descendants().Single(e => e.Attribute(X + "Key")?.Value == key);
            Assert.Contains(style.Elements(), e => e.Attribute("Property")?.Value == "controls:Capsule.IsOn" && e.Attribute("Value")?.Value == "True");
        }
        Assert.Contains("height / 2", File.ReadAllText(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Controls", "Capsule.cs")));
        var combo = File.ReadAllText(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Controls", "RoundedComboBox.cs"));
        Assert.Contains("CornerRadius = new CornerRadius(14)", combo);
        Assert.Contains("MinHeight = 28", combo);
    }

    [Fact]
    public void SettingsSectionHeaderIsFifteenPointWithAGreyIconLikeTheMac()
    {
        // ModernSettingsSection.swift: 13pt semibold secondary icon, 15pt semibold primary title.
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Themes"))) dir = dir.Parent;
        var xaml = File.ReadAllText(Path.Combine(dir!.FullName, "MeetingFlow.WinUI", "Themes", "Generic.xaml"));
        var header = xaml[xaml.IndexOf("Header row", StringComparison.Ordinal)..];
        header = header[..header.IndexOf("</StackPanel>", StringComparison.Ordinal)];
        Assert.Contains("FontSize=\"15\" FontWeight=\"SemiBold\"", header);
        Assert.DoesNotContain("x:Key=\"SectionIconBrush\" Color=\"#FFFF5500\"", xaml);
    }
}
