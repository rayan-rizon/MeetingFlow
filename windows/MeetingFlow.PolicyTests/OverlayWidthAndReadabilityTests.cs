using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>The size presets, the compact default on a 100% display, the height cap and the contrast floors.</summary>
public class OverlayWidthAndReadabilityTests
{
    [Theory]
    [InlineData("compact", 600)]
    [InlineData("standard", 640)]
    [InlineData("wide", 760)]
    [InlineData("COMPACT", 600)]
    [InlineData("nonsense", 640)]
    [InlineData(null, 640)]
    public void PresetsMapToTheirWidths(string? preset, int width) =>
        Assert.Equal(width, OverlayLayoutPolicy.PresetWidth(preset));

    [Theory]
    [InlineData("compact")]
    [InlineData("standard")]
    [InlineData("wide")]
    public void SingleColumnAndBothBarsShareThePresetWidthSoTheBarNeverMoves(string preset)
    {
        var width = OverlayLayoutPolicy.PresetWidth(preset);
        Assert.Equal(width, OverlayLayoutPolicy.SingleColumnWidth(preset));
        Assert.Equal(width, OverlayLayoutPolicy.BarOnlyWidth(preset));
        Assert.Equal(width, OverlayLayoutPolicy.LiveBarOnlyWidth(preset));
    }

    [Fact]
    public void TwoColumnsKeepTheirOwnRange()
    {
        Assert.Equal(880, OverlayLayoutPolicy.MinWidth);
        Assert.Equal(1040, OverlayLayoutPolicy.MaxWidth);
        Assert.Equal(880, OverlayLayoutPolicy.DefaultWidth);
    }

    [Theory]
    [InlineData(1.0)]
    [InlineData(0.75)]
    public void WithoutAChoiceAHundredPercentDisplayGetsStandardToo(double scale) =>
        Assert.Equal("standard", OverlayLayoutPolicy.ResolvePreset(null, scale));

    [Theory]
    [InlineData(1.25)]
    [InlineData(1.5)]
    [InlineData(2.0)]
    public void WithoutAChoiceAScaledDisplayGetsStandard(double scale) =>
        Assert.Equal("standard", OverlayLayoutPolicy.ResolvePreset(null, scale));

    [Theory]
    [InlineData("wide", 1.0, "wide")]
    [InlineData("standard", 1.0, "standard")]
    [InlineData("compact", 2.0, "standard")]   // Compact is retired
    [InlineData("garbage", 1.0, "standard")]
    public void AChosenPresetWinsOverTheDisplayScale(string stored, double scale, string expected) =>
        Assert.Equal(expected, OverlayLayoutPolicy.ResolvePreset(stored, scale));

    [Fact]
    public void BarAndPanelGeometryTrackTheSpec()
    {
        Assert.Equal(36, OverlayLayoutPolicy.BarHeight);
        Assert.Equal(40, OverlayLayoutPolicy.RefinedBarHeight);
        Assert.Equal(36, OverlayLayoutPolicy.MinimizedBarHeight);
        Assert.Equal(18, OverlayLayoutPolicy.ExpandedRadius);
        Assert.Equal(220, OverlayLayoutPolicy.SingleColumnContentFloor);
    }

    [Theory]
    [InlineData(1080, 520)]   // half of the work area is 540, the cap is 520
    [InlineData(1000, 500)]   // half of the work area is below the cap
    [InlineData(700, 350)]
    public void OrdinaryGrowthStopsAtHalfTheWorkAreaOr520(double workArea, double expected) =>
        Assert.Equal(expected, OverlayLayoutPolicy.AutomaticGrowthCap(workArea));

    [Fact]
    public void AnOrdinaryAnswerIsCappedAndALongOneMayUseTheNinetyPercentMaximum()
    {
        Assert.Equal(300, OverlayLayoutPolicy.AutomaticGrowthTarget(300, 1080));
        Assert.Equal(520, OverlayLayoutPolicy.AutomaticGrowthTarget(700, 1080));
        Assert.Equal(850, OverlayLayoutPolicy.AutomaticGrowthTarget(850, 1080));
        // Fit still applies the existing 90% limit to that long answer.
        Assert.Equal(972, OverlayLayoutPolicy.Fit(640, 1500, 1920, 1080).Height);
    }

    [Theory]
    [InlineData(false, true, false, 220)]   // an answer, one column: no 360/260 floor
    [InlineData(true, false, false, 220)]   // transcript only
    [InlineData(false, false, false, 260)]  // nothing to show: the old minimum
    public void OneColumnFollowsItsContentFromA220Floor(bool transcript, bool response, bool screen, int expected) =>
        Assert.Equal(expected, OverlayLayoutPolicy.ContentHeight(0, transcript, response, screen, false, 340, singleColumn: true));

    [Fact]
    public void TwoColumnsStayAtTheirMinimumOf260() =>
        Assert.Equal(260, OverlayLayoutPolicy.ContentHeight(0, false, true, false, false, 340, singleColumn: false));

    [Theory]
    [InlineData(0.2)]
    [InlineData(0.5)]
    [InlineData(1.0)]
    public void DarkBodyTextKeepsSevenToOneOverAWhiteDesktop(double slider)
    {
        Assert.True(OverlayReadability.WorstCaseContrast(OverlayReadability.DarkPrimary, slider, isDark: true) >= OverlayReadability.BodyContrast);
    }

    [Theory]
    [InlineData(0.2)]
    [InlineData(0.5)]
    [InlineData(1.0)]
    public void LightBodyTextKeepsSevenToOneOverABlackDesktop(double slider)
    {
        Assert.True(OverlayReadability.WorstCaseContrast(OverlayReadability.LightPrimary, slider, isDark: false) >= OverlayReadability.BodyContrast);
    }

    [Fact]
    public void EverySecondaryTextKeepsFourAndAHalfAtTheLowestSlider()
    {
        foreach (var color in new[] { OverlayReadability.DarkSecondary, OverlayReadability.DarkTertiary, OverlayReadability.DarkKeycap })
            Assert.True(OverlayReadability.WorstCaseContrast(color, 0.2, isDark: true) >= OverlayReadability.SecondaryContrast, $"dark {color}");
        foreach (var color in new[] { OverlayReadability.LightSecondary, OverlayReadability.LightTertiary, OverlayReadability.LightKeycap })
            Assert.True(OverlayReadability.WorstCaseContrast(color, 0.2, isDark: false) >= OverlayReadability.SecondaryContrast, $"light {color}");
    }

    [Fact]
    public void TheLowestSliderIsStillMostlyOpaque()
    {
        Assert.Equal(OverlayReadability.DarkSurfaceAlphaFloor, OverlayReadability.SurfaceAlpha(0.2, isDark: true), 6);
        Assert.True(OverlayReadability.SurfaceAlpha(0.2, isDark: false) >= OverlayReadability.LightSurfaceAlphaFloor);
        Assert.True(OverlayReadability.SurfaceAlpha(1.0, isDark: true) <= OverlayReadability.SurfaceAlphaCeiling + 1e-9);
    }

    [Theory]
    [InlineData("dark", false, true)]
    [InlineData("dark", true, true)]
    [InlineData("system", false, false)]
    [InlineData("system", true, true)]
    [InlineData(null, false, true)]
    [InlineData("garbage", false, true)]
    public void DarkAppearanceIgnoresTheSystemThemeAndSystemFollowsIt(string? appearance, bool systemDark, bool expected) =>
        Assert.Equal(expected, OverlayReadability.IsDark(appearance, systemDark));

    [Fact]
    public void BarLabelsAreShortButNamesAndTooltipsKeepTheFullPhrases()
    {
        var xaml = System.Xml.Linq.XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        var x = System.Xml.Linq.XNamespace.Get("http://schemas.microsoft.com/winfx/2006/xaml");
        System.Xml.Linq.XElement Named(string name) => xaml.Descendants().Single(e => e.Attribute(x + "Name")?.Value == name);
        // The visible label is "Start" / "Stop"; the button's automation name and tooltip keep "Start Meeting" / the full tooltip.
        Assert.Equal("{Binding MeetingButtonLabelText}", Named("MeetingButtonLabel").Attribute("Text")?.Value);
        Assert.Equal("{Binding MeetingButtonText}", Named("MeetingButton").Attribute("AutomationProperties.Name")?.Value);
        Assert.Equal("{Binding MeetingButtonTooltip}", Named("MeetingButton").Attribute("ToolTipService.ToolTip")?.Value);
        // The toggle shows only "Show" / "Hide"; "Transcript" is hidden and the full phrase is the automation name.
        Assert.Equal("Collapsed", Named("TranscriptButtonTail").Attribute("Visibility")?.Value);
        Assert.Equal("{Binding TranscriptButtonHead}", xaml.Descendants().Single(e => e.Attribute("Text")?.Value == "{Binding TranscriptButtonHead}").Attribute("Text")?.Value);
        Assert.Equal("{Binding TranscriptButtonText}", Named("ShowHideButton").Attribute("AutomationProperties.Name")?.Value);
        Assert.Contains("live transcript", Named("ShowHideButton").Attribute("ToolTipService.ToolTip")?.Value);
        var vm = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "ControlSources/OverlayViewModel.cs.txt"));
        Assert.Contains("IsListening ? \"Stop\" : \"Start\"", vm);
        Assert.Contains("IsListening ? \"Stop Meeting\" : \"Start Meeting\"", vm);
        Assert.Contains("IsExpanded ? \"Hide Transcript\" : \"Show Transcript\"", vm);
    }
}
