using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>The overlay layout style falls back to Classic for anything it does not know (macOS OverlayLayoutStyle.resolve).</summary>
public sealed class OverlayLayoutStylesTests
{
    [Theory]
    [InlineData(null, "classic")]
    [InlineData("", "classic")]
    [InlineData("sideways", "classic")]
    [InlineData("classic", "classic")]
    [InlineData("refined", "refined")]
    [InlineData("REFINED", "refined")]
    public void Normalize_FallsBackToClassic(string? value, string expected) =>
        Assert.Equal(expected, OverlayLayoutStyles.Normalize(value));

    [Fact]
    public void IsRefined_OnlyForRefined()
    {
        Assert.False(OverlayLayoutStyles.IsRefined(null));
        Assert.True(OverlayLayoutStyles.IsRefined("refined"));
    }

    [Theory]
    [InlineData(0, 640, 640)]          // nothing saved: the preset's width
    [InlineData(500, 640, 640)]        // below the preset: the preset's width
    [InlineData(800, 640, 800)]        // dragged wider: kept
    [InlineData(1040, 640, 1040)]      // the maximum
    [InlineData(1200, 640, 640)]       // past the maximum: ignored
    [InlineData(double.NaN, 640, 640)]
    public void RefinedSingleWidth_IsThePresetUpToTheMaximum(double saved, int preset, int expected) =>
        Assert.Equal(expected, OverlayLayoutPolicy.RefinedSingleWidth(saved, preset));

    [Theory]
    [InlineData("classic", false, false)]
    [InlineData("classic", true, false)]
    [InlineData("refined", false, true)]
    [InlineData("refined", true, false)]
    public void IsFloatingPill_AppliesInIdleAndLiveWhenRefinedAndNotMinimized(string style, bool minimized, bool expected) =>
        Assert.Equal(expected, OverlayLayoutStyles.IsFloatingPill(style, minimized));

    [Theory]
    [InlineData("classic", true)]
    [InlineData("refined", true)]
    public void ShowsMinimizeButton_ShownInBothClassicAndRefined(string style, bool expected) =>
        Assert.Equal(expected, OverlayLayoutStyles.ShowsMinimizeButton(style));

    [Theory]
    [InlineData("classic", false, true)]
    [InlineData("refined", false, false)]
    public void StretchesBarActions_DisabledInRefinedFloatingPill(string style, bool minimized, bool expected) =>
        Assert.Equal(expected, OverlayLayoutStyles.StretchesBarActions(style, minimized));

    [Theory]
    [InlineData("classic", false, "\uF8B0")]
    [InlineData("classic", true, "\uE712")]
    [InlineData("refined", false, "\uE713")]
    [InlineData("refined", true, "\uE713")]
    public void SettingsGlyph_UsesSettingsGearInBothIdleAndLiveWhenRefined(string style, bool live, string expected) =>
        Assert.Equal(expected, OverlayLayoutStyles.SettingsGlyph(style, live));

    [Theory]
    [InlineData(false, false, false, 34)]
    [InlineData(false, false, true, 40)]
    [InlineData(false, true, true, 84)]
    [InlineData(true, false, true, 36)]
    public void CollapsedHeight_AddsRefinedBreathingRoomOnlyWhenNotMinimized(bool minimized, bool hasBanner, bool refined, int expected) =>
        Assert.Equal(expected, OverlayLayoutPolicy.CollapsedHeight(minimized, hasBanner, refined));
}
