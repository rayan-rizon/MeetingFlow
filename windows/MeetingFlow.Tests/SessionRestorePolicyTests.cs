using System.Net.Http;
using System.Text.Json;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

// A launch that is offline, slow or meets a Supabase outage must keep the stored session.
public class SessionRestorePolicyTests
{
    [Theory]
    [InlineData(400)] // invalid_grant / refresh_token_not_found
    [InlineData(401)]
    [InlineData(403)]
    [InlineData(404)]
    [InlineData(422)]
    public void ServerRejectionsEndTheSession(int status) =>
        Assert.True(SessionTokenPolicy.IsDefinitiveAuthRejection(
            new SupabaseException($"API error ({status}): {{\"error\":\"invalid_grant\"}}", status)));

    [Theory]
    [InlineData("Not authenticated")]
    [InlineData("No refresh token")]
    [InlineData("Refresh failed")]
    public void SessionlessFailuresEndTheSession(string message) =>
        Assert.True(SessionTokenPolicy.IsDefinitiveAuthRejection(new SupabaseException(message)));

    [Theory]
    [InlineData(402)] // Supabase restricting the project (org over quota)
    [InlineData(408)]
    [InlineData(429)]
    [InlineData(500)]
    [InlineData(502)]
    [InlineData(503)]
    [InlineData(504)]
    public void TimeoutsRateLimitsAndOutagesKeepTheSession(int status) =>
        Assert.False(SessionTokenPolicy.IsDefinitiveAuthRejection(
            new SupabaseException($"API error ({status}): upstream unavailable", status)));

    [Fact]
    public void NetworkFailuresKeepTheSession()
    {
        Assert.False(SessionTokenPolicy.IsDefinitiveAuthRejection(new HttpRequestException("No such host is known.")));
        Assert.False(SessionTokenPolicy.IsDefinitiveAuthRejection(
            new TaskCanceledException("The request was canceled due to the configured HttpClient.Timeout.", new TimeoutException())));
        Assert.False(SessionTokenPolicy.IsDefinitiveAuthRejection(new OperationCanceledException()));
        Assert.False(SessionTokenPolicy.IsDefinitiveAuthRejection(new JsonException("'<' is an invalid start of a value.")));
        Assert.False(SessionTokenPolicy.IsDefinitiveAuthRejection(new KeyNotFoundException()));
    }

    [Fact]
    public void UnrelatedClientErrorsWithoutStatusKeepTheSession() =>
        Assert.False(SessionTokenPolicy.IsDefinitiveAuthRejection(new SupabaseException("Account changed. Retry sync.")));

    [Theory]
    [InlineData(0, 2)]
    [InlineData(1, 4)]
    [InlineData(2, 8)]
    [InlineData(3, 16)]
    [InlineData(4, 32)]
    [InlineData(5, 60)]
    [InlineData(6, 60)]
    [InlineData(1000, 60)]
    [InlineData(-1, 2)]
    public void RestoreRetriesBackOffToOnceAMinute(int attempt, int seconds) =>
        Assert.Equal(TimeSpan.FromSeconds(seconds), SessionTokenPolicy.RestoreRetryDelay(attempt));
}
