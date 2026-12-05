using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// FlowLayoutPanel measures and arranges with the same row-fit rule. At 125% scaling layout rounding
/// arranged the meeting chips in a box a fraction of a DIP narrower than they measured, so the last chip
/// wrapped onto a row with no height reserved and drew over the composer.
public sealed class FlowRowPolicyTests
{
    [Fact]
    public void ARowThatMeasuredAsOneLineStillFitsAfterLayoutRounding()
    {
        // 4 chips + spacing measured to exactly 638.1; rounding to 0.8 DIP steps arranges at 637.6.
        Assert.True(FlowRowPolicy.FitsOnRow(currentX: 520.3, spacing: 6, childWidth: 111.8, available: 637.6));
    }

    [Fact]
    public void AChildThatReallyDoesNotFitStillWraps()
    {
        Assert.False(FlowRowPolicy.FitsOnRow(currentX: 520, spacing: 6, childWidth: 120, available: 637.6));
    }

    [Fact]
    public void UnboundedWidthNeverWraps()
    {
        Assert.True(FlowRowPolicy.FitsOnRow(currentX: 5000, spacing: 6, childWidth: 500, available: double.PositiveInfinity));
    }
}
