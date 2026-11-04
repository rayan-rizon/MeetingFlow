using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>Parity with macOS <c>SubscriptionService.usageShare</c> and the web dashboard.</summary>
public class UsageShareTests
{
    [Theory]
    [InlineData(4906.6, 5000, 0, 0.98132)]       // allowance only
    [InlineData(4906.6, 5000, 10000, 0.3271)]    // pack keeps it from looking exhausted
    [InlineData(5200, 5000, 800, 0.86207)]       // overspent allowance, pack partly left
    [InlineData(5000, 5000, 0, 1.0)]
    [InlineData(10, -1, 500, 0.0)]               // unlimited
    public void CountsPackCredits(double used, int limit, double pack, double expected) =>
        Assert.Equal(expected, SubscriptionService.UsageShare(used, limit, pack), 3);
}
