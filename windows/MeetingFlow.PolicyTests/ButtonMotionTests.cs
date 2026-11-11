using System.Xml.Linq;
using Xunit;

namespace MeetingFlow.PolicyTests;

// macOS buttons ease their hover highlight in (about 140ms) and dip to 0.97 on press with a critically damped
// spring. The Windows default button snapped its hover colour on and had no press movement at all, and only 12
// hand-wired places had any motion.
public sealed class ButtonMotionTests
{
    private static string Root()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Views"))) dir = dir.Parent;
        return Path.Combine(dir!.FullName, "MeetingFlow.WinUI");
    }

    private static readonly XNamespace X = "http://schemas.microsoft.com/winfx/2006/xaml";

    [Fact]
    public void DefaultButtonStyleOptsIntoPressMotion()
    {
        var doc = XDocument.Load(Path.Combine(Root(), "Themes", "Shared.xaml"));
        var style = doc.Descendants().Single(e => e.Attribute(X + "Key")?.Value == "RoundedButtonStyle");
        Assert.Contains(style.Elements(), e => e.Attribute("Property")?.Value == "controls:ButtonMotion.IsOn" && e.Attribute("Value")?.Value == "True");
    }

    [Fact]
    public void BarCapsuleButtonsOptIntoPressMotion()
    {
        var doc = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        var style = doc.Descendants().Single(e => e.Attribute(X + "Key")?.Value == "ChromelessButtonStyle");
        Assert.Contains(style.Elements(), e => e.Attribute("Property")?.Value == "controls:ButtonMotion.IsOn" && e.Attribute("Value")?.Value == "True");
    }

    [Fact]
    public void HoverHighlightEasesInInsteadOfSnapping()
    {
        var doc = XDocument.Load(Path.Combine(Root(), "Themes", "Shared.xaml"));
        var style = doc.Descendants().Single(e => e.Attribute(X + "Key")?.Value == "RoundedButtonStyle");
        var hover = style.Descendants().Single(e => e.Name.LocalName == "VisualState" && e.Attribute(X + "Name")?.Value == "PointerOver");
        Assert.Contains(hover.Descendants(), e => e.Name.LocalName == "DoubleAnimation");
    }

    [Fact]
    public void MotionHelperPressesToPointNineSevenAndSkipsDoubleWiring()
    {
        var motion = File.ReadAllText(Path.Combine(Root(), "Controls", "ButtonMotion.cs"));
        Assert.Contains("ApplyHoverScale(button, 1f, 0.97f)", motion);
        var helper = File.ReadAllText(Path.Combine(Root(), "Services", "UI", "AnimationHelper.cs"));
        Assert.Contains("ConditionalWeakTable", helper);
    }

    [Fact]
    public void BarButtonHoverEasesInToo()
    {
        var doc = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        var style = doc.Descendants().Single(e => e.Attribute(X + "Key")?.Value == "ChromelessButtonStyle");
        var hover = style.Descendants().Single(e => e.Name.LocalName == "VisualState" && e.Attribute(X + "Name")?.Value == "PointerOver");
        Assert.Contains(hover.Descendants(), e => e.Name.LocalName == "DoubleAnimation");
    }
}
