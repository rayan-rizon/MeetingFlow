using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

public class CreditRunwayTests
{
    [Theory]
    [InlineData(120, 120, CreditRunwayLevel.Normal)]   // a full Free month
    [InlineData(55, 120, CreditRunwayLevel.Low)]       // ~12 min left
    [InlineData(25, 120, CreditRunwayLevel.Critical)]  // ~6 min left
    [InlineData(1650, 5500, CreditRunwayLevel.Normal)] // 70% used, still ~6 h
    [InlineData(1000, 5500, CreditRunwayLevel.Low)]
    [InlineData(200, 5500, CreditRunwayLevel.Critical)]
    [InlineData(0, -1, CreditRunwayLevel.Normal)]      // unlimited
    public void LevelMatchesMacOS(double remaining, int limit, CreditRunwayLevel expected) =>
        Assert.Equal(expected, CreditRunway.Level(remaining, limit));
}
