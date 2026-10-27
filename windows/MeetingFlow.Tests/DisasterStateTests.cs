using System.Net.Http;
using System.Reflection;
using System.Text.Json;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// What a user is told when the network or our own servers fail, as opposed to
/// their plan or input. macOS parity: DisasterStateTests.swift.
/// </summary>
public sealed class DisasterStateTests
{
    // ── Outage vs. out of credits ──────────────────────────

    [Fact]
    public void ServerFailureWithoutUsageIsUnreachableNotOutOfCredits()
    {
        Assert.True(SubscriptionService.RefreshFailureIsUnreachable(
            new SupabaseException("API error (503)", 503), hasUsage: false, cacheAgeSeconds: null));
        Assert.True(SubscriptionService.RefreshFailureIsUnreachable(
            new HttpRequestException("offline"), hasUsage: false, cacheAgeSeconds: null));
        // Supabase's org-quota restriction is our outage, not the user's plan,
        // and must not sign them out either.
        var quota = new SupabaseException("API error (402)", 402);
        Assert.True(SubscriptionService.RefreshFailureIsUnreachable(quota, hasUsage: false, cacheAgeSeconds: null));
        Assert.False(SessionTokenPolicy.IsDefinitiveAuthRejection(quota));
    }

    [Fact]
    public void FreshCacheIsTrustedAndStaleCacheIsUnreachable()
    {
        var outage = new HttpRequestException("offline");
        Assert.False(SubscriptionService.RefreshFailureIsUnreachable(outage, hasUsage: true, cacheAgeSeconds: 3600));
        Assert.True(SubscriptionService.RefreshFailureIsUnreachable(outage, hasUsage: true, cacheAgeSeconds: 30 * 3600));
        // Usage loaded earlier in this run, no disk cache involved.
        Assert.False(SubscriptionService.RefreshFailureIsUnreachable(outage, hasUsage: true, cacheAgeSeconds: null));
    }

    [Fact]
    public void RejectedSessionIsASignInProblemNotAnOutage()
    {
        Assert.False(SubscriptionService.RefreshFailureIsUnreachable(
            new SupabaseException("No refresh token"), hasUsage: false, cacheAgeSeconds: null));
        Assert.False(SubscriptionService.RefreshFailureIsUnreachable(
            new SupabaseException("API error (401)", 401), hasUsage: false, cacheAgeSeconds: null));
    }

    [Fact]
    public void UnreachableAccountNeverUpsells()
    {
        var service = NewService();
        Set(service, nameof(service.UsageSummary), new UsageSummaryRow(0, 0, 0, 0, "2026-10-01") { TotalCredits = 200 });
        Assert.True(service.IsOutOfCredits);

        Set(service, nameof(service.IsAccountUnreachable), true);
        Assert.Equal(SubscriptionService.AccountUnreachableMessage, service.OutOfCreditsMessage);
        Assert.Equal(SubscriptionService.AccountUnreachableMessage, service.BillableUnavailableReason);
        Assert.False(service.IsOutOfCredits);
        Assert.DoesNotContain("Boost", service.OutOfCreditsMessage);
        Assert.DoesNotContain("out of credits", service.OutOfCreditsMessage);

        Set(service, nameof(service.IsAccountUnreachable), false);
        Assert.NotEqual(SubscriptionService.AccountUnreachableMessage, service.OutOfCreditsMessage);
    }

    [Theory]
    [InlineData(0, 5)]
    [InlineData(1, 10)]
    [InlineData(3, 40)]
    [InlineData(4, 60)]
    [InlineData(20, 60)]
    public void UnreachableRetryBacksOffToOnceAMinute(int attempt, int seconds) =>
        Assert.Equal(TimeSpan.FromSeconds(seconds), SubscriptionService.UnreachableRetryDelay(attempt));

    // ── Offline reasons and recovery ───────────────────────

    [Fact]
    public void OnlyARecentConnectivityFailureIsRetriedOnReconnect()
    {
        var now = DateTimeOffset.UtcNow;
        Assert.True(ConnectivityNotices.ShouldAutoRetry(now.AddSeconds(-5), now));
        Assert.False(ConnectivityNotices.ShouldAutoRetry(now.AddSeconds(-90), now));
        Assert.False(ConnectivityNotices.ShouldAutoRetry(null, now));
    }

    [Fact]
    public void OfflineWarningsDoNotBlameTheModelOrSendToSettings()
    {
        foreach (var warning in new[] { ConnectivityNotices.OfflineWarning, ConnectivityNotices.OfflineLocalWarning })
        {
            Assert.DoesNotContain("model", warning, StringComparison.OrdinalIgnoreCase);
            Assert.DoesNotContain("Settings", warning);
            Assert.Contains("offline", warning);
            Assert.True(ConnectivityNotices.IsOfflineWarning(warning));
        }
        Assert.Equal(ConnectivityNotices.OfflineLocalWarning, ConnectivityNotices.OfflineWarningFor(usesCloudTranscription: false));
        Assert.False(ConnectivityNotices.IsOfflineWarning("Speaker audio stopped. Meeting Flow is reconnecting."));
    }

    [Fact]
    public void ServerDownIsNotBlamedOnTheUsersNetwork()
    {
        var refused = new HttpRequestException("x",
            new System.Net.Sockets.SocketException((int)System.Net.Sockets.SocketError.ConnectionRefused));
        var message = ErrorPresentation.Message(refused);
        Assert.DoesNotContain("Check your connection", message);
        Assert.Contains("servers", message);
    }

    // Isolated instances avoid mutating the running application's singleton.
    private static SubscriptionService NewService()
    {
        var service = (SubscriptionService)Activator.CreateInstance(typeof(SubscriptionService), true)!;
        using var json = JsonDocument.Parse("""{"id":"starter","name":"Starter","credit_limit":200,"price_usd_cents":900,"price_bdt_cents":0,"usage_limit_minutes":26,"allowed_models":[],"max_languages":1,"max_history_sessions":3}""");
        Set(service, nameof(service.CurrentPlan), PlanRow.FromJson(json.RootElement));
        return service;
    }

    private static void Set(SubscriptionService service, string property, object value)
        => typeof(SubscriptionService).GetProperty(property, BindingFlags.Instance | BindingFlags.Public)!
            .SetValue(service, value);
}
