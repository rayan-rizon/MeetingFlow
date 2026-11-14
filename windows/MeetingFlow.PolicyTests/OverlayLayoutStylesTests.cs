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
}
