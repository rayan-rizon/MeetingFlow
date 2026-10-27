using System.Text;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

public class SessionTokenPolicyTests
{
    [Theory]
    [InlineData(-1, true)]
    [InlineData(60, true)]
    [InlineData(61, false)]
    [InlineData(3600, false)]
    public void RefreshesExpiredAndNearExpiryTokensWithoutRefreshingHealthySessions(int remaining, bool refresh)
    {
        var now = DateTimeOffset.FromUnixTimeSeconds(1800000000);
        var payload = Convert.ToBase64String(Encoding.UTF8.GetBytes($"{{\"exp\":{now.ToUnixTimeSeconds() + remaining}}}"))
            .TrimEnd('=').Replace('+', '-').Replace('/', '_');
        Assert.Equal(refresh, SessionTokenPolicy.NeedsRefresh($"header.{payload}.signature", now));
    }

    [Theory]
    [InlineData(299, true)]
    [InlineData(300, true)]
    [InlineData(301, false)]
    public void TokensWithinFiveMinutesAreRefreshedAheadOfExpiry(int remaining, bool refresh)
    {
        var now = DateTimeOffset.FromUnixTimeSeconds(1800000000);
        var payload = Convert.ToBase64String(Encoding.UTF8.GetBytes($"{{\"exp\":{now.ToUnixTimeSeconds() + remaining}}}"))
            .TrimEnd('=').Replace('+', '-').Replace('/', '_');
        Assert.Equal(refresh, SessionTokenPolicy.NeedsRefresh($"header.{payload}.signature", now,
            SessionTokenPolicy.BackgroundRefreshLeadSeconds));
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("invalid")]
    [InlineData("header.!!!!.signature")]
    public void MalformedOrMissingTokensRequireRecovery(string? token) =>
        Assert.True(SessionTokenPolicy.NeedsRefresh(token, DateTimeOffset.UtcNow));
}
