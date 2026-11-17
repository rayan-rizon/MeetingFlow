using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>The Windows motion tokens equal the macOS OverlayMotion scale (OverlayMotion.swift).</summary>
public sealed class OverlayMotionTokenParityTests
{
    [Fact]
    public void Durations_MatchTheMacTokenScale()
    {
        Assert.Equal(80, OverlayMotionPolicy.MicroMs);
        Assert.Equal(150, OverlayMotionPolicy.QuickMs);
        Assert.Equal(280, OverlayMotionPolicy.FastMs);
        Assert.Equal(350, OverlayMotionPolicy.MediumMs);
        Assert.Equal(400, OverlayMotionPolicy.SlowMs);
        Assert.Equal(350, OverlayMotionPolicy.WordRevealMs);
        Assert.Equal(200, OverlayMotionPolicy.PressSpringMs);
        Assert.Equal(250, OverlayMotionPolicy.HoverSpringMs);
    }

    [Fact]
    public void WordReveal_StartsAtTheFloorAndEndsOpaque()
    {
        Assert.Equal(0.15, OverlayMotionPolicy.WordOpacity(0), 6);
        Assert.Equal(1.0, OverlayMotionPolicy.WordOpacity(350), 6);
        Assert.Equal(1.0, OverlayMotionPolicy.WordOpacity(5000), 6);
        // Cubic ease-out: more than half way by the half-way mark.
        Assert.True(OverlayMotionPolicy.WordOpacity(175) > 0.57 + 0.3);
    }

    [Fact]
    public void ShimmerBand_IsAtLeast28Px_AndCrossesTheWholeText()
    {
        Assert.Equal(28, OverlayMotionPolicy.ShimmerBandWidth(40));
        Assert.Equal(70, OverlayMotionPolicy.ShimmerBandWidth(200), 6);
        Assert.Equal(-70, OverlayMotionPolicy.ShimmerBandLeft(0, 70, 200), 6);
        Assert.Equal(200, OverlayMotionPolicy.ShimmerBandLeft(1, 70, 200), 6);
    }
}
