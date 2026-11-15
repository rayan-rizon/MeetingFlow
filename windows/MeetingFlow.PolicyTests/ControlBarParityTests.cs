using System.Xml.Linq;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class ControlBarParityTests
{
    [Theory]
    [InlineData("classic", false, 16, 30, 24, 28, false)]
    [InlineData("classic", true, 16, 30, 28, 28, false)]
    [InlineData("refined", false, 14, 26, 26, 26, false)]
    [InlineData("refined", true, 14, 26, 26, 26, true)]
    public void ControlDimensionsMatchMac(string style, bool live, int logo, int status, int gear, int stop, bool iconOnly)
    {
        Assert.Equal(logo, OverlayLayoutStyles.LogoSize(style));
        Assert.Equal(status, OverlayLayoutStyles.StatusHeight(style));
        Assert.Equal(gear, OverlayLayoutStyles.SettingsDiameter(style, live));
        Assert.Equal(stop, OverlayLayoutStyles.StopDiameter(style));
        Assert.Equal(iconOnly, OverlayLayoutStyles.IconOnlyScreen(style, live));
    }

    private static readonly XNamespace Xaml = "http://schemas.microsoft.com/winfx/2006/xaml";

    [Fact]
    public void ClassicBarAndLogoFitMacFootprints()
    {
        var doc = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        XElement Named(string name) => doc.Descendants().Single(e => e.Attribute(Xaml + "Name")?.Value == name);
        Assert.Equal("36", Named("ExpandedBar").Attribute("Height")?.Value);
        Assert.Equal("16", Named("BarLogoMark").Attribute("LogoSize")?.Value);
        Assert.Contains(Named("MeetingButtonShadowHost").Ancestors(), e => e.Attribute(Xaml + "Name")?.Value == "MeetingStartGroup");
    }
}
