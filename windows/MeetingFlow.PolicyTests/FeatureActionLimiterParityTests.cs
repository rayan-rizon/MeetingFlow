using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class FeatureActionLimiterParityTests
{
    [Fact]
    public void ExactHourBoundaryExpiresAndActionsHaveIndependentBudgets()
    {
        var limiter = new FeatureActionLimiter();
        var now = DateTimeOffset.UtcNow;
        Assert.True(limiter.TryBegin("capture", 1, now));
        Assert.False(limiter.TryBegin("capture", 1, now.AddHours(1).AddTicks(-1)));
        Assert.True(limiter.TryBegin("regeneration", 1, now));
        Assert.True(limiter.TryBegin("capture", 1, now.AddHours(1)));
    }

    [Fact]
    public void ConcurrentCallsCannotExceedTheCap()
    {
        var limiter = new FeatureActionLimiter();
        var now = DateTimeOffset.UtcNow;
        var accepted = 0;
        Parallel.For(0, 200, _ =>
        {
            if (limiter.TryBegin("alternatives", 17, now)) Interlocked.Increment(ref accepted);
        });
        Assert.Equal(17, accepted);
    }

    [Fact]
    public void PlanChangesRetainUsage()
    {
        var limiter = new FeatureActionLimiter();
        var now = DateTimeOffset.UtcNow;
        Assert.True(limiter.TryBegin("intentBubble", 1, now));
        Assert.True(limiter.TryBegin("intentBubble", 2, now));
        Assert.False(limiter.TryBegin("intentBubble", 1, now));
    }
}
