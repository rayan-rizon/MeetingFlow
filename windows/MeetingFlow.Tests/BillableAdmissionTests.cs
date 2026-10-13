using System.Reflection;
using System.Text.Json;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

public sealed class BillableAdmissionTests
{
    [Theory]
    [InlineData(200, 0, 0, false, true)] // new period: no usage row yet
    [InlineData(200, 200, 0, false, false)]
    [InlineData(200, 200, 10, false, true)]
    [InlineData(200, 200, 0, true, true)] // existing meeting can finish
    [InlineData(-1, 10000, 0, false, true)]
    public void AuthoritativeBalanceWorksWithoutUsageRow(int limit, double used,
        double packs, bool liveMeeting, bool allowed)
    {
        var service = NewService();
        Set(service, nameof(service.CreditStatus), new CreditStatusRow("free", "active", false,
            null, "2026-10-01T00:00:00Z", null, limit, used, packs, 0, 10, used >= limit));
        Set(service, nameof(service.PackCreditsAvailable), packs);
        service.IsLiveMeetingActive = liveMeeting;
        Assert.Null(service.UsageSummary);
        Assert.Equal(allowed, service.CanStartBillableRequest);
    }

    [Fact]
    public void MissingBothBalancesFailsClosedAndReportsUnavailable()
    {
        var service = NewService();
        Assert.False(service.CanStartBillableRequest);
        Assert.Contains("unavailable", service.BillableUnavailableReason);
    }

    [Fact]
    public void StaleOfflineBalanceCannotAdmitBillableRequests()
    {
        var service = NewService();
        Set(service, nameof(service.UsageSummary), new UsageSummaryRow(0, 0, 0, 0, "2026-10-01"));
        Set(service, nameof(service.IsUsingCachedData), true);
        typeof(SubscriptionService).GetField("_cachedAtUnix", BindingFlags.Instance | BindingFlags.NonPublic)!
            .SetValue(service, DateTimeOffset.UtcNow.AddHours(-25).ToUnixTimeSeconds());
        Assert.False(service.CanStartBillableRequest);
    }

    [Fact]
    public void FreeAdmissionRefusalStillBlocksAvailableCredits()
    {
        var service = NewService();
        Set(service, nameof(service.UsageSummary), new UsageSummaryRow(0, 0, 0, 0, "2026-10-01"));
        Set(service, nameof(service.FreeTierRefusal), "device_limit");
        Assert.False(service.CanStartBillableRequest);
    }

    // Isolated instances avoid mutating the running application's singleton.
    private static SubscriptionService NewService()
    {
        var service = (SubscriptionService)Activator.CreateInstance(typeof(SubscriptionService), true)!;
        using var json = JsonDocument.Parse("""{"id":"free","name":"Free","credit_limit":200,"price_usd_cents":0,"price_bdt_cents":0,"usage_limit_minutes":26,"allowed_models":[],"max_languages":1,"max_history_sessions":3}""");
        Set(service, nameof(service.CurrentPlan), PlanRow.FromJson(json.RootElement));
        return service;
    }

    private static void Set(SubscriptionService service, string property, object value)
        => typeof(SubscriptionService).GetProperty(property, BindingFlags.Instance | BindingFlags.Public)!
            .SetValue(service, value);
}
