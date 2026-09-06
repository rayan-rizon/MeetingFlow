using System.Text.Json;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

public sealed class SubscriptionCreditParityTests
{
    [Fact]
    public void PlanAndUsageRows_ParseCreditFieldsFromMacContract()
    {
        using var planJson = JsonDocument.Parse("""
            {
              "id":"starter","name":"Starter","price_usd_cents":999,"price_bdt_cents":49900,
              "credit_limit":1600,"credit_limit_bdt":650,"usage_limit_minutes":94,"max_rpm":20,
              "allowed_models":["gemini-2.5-flash-lite"],"max_languages":3,
              "max_history_sessions":10,"sort_order":1
            }
            """);
        using var usageJson = JsonDocument.Parse("""
            {"total_minutes":12.5,"total_credits":211.25,"total_requests":9,"period_start":"2026-08-01T00:00:00Z"}
            """);

        var plan = PlanRow.FromJson(planJson.RootElement);
        var usage = UsageSummaryRow.FromJson(usageJson.RootElement);

        Assert.Equal(1600, plan.CreditLimit);
        Assert.Equal(650, plan.CreditLimitBdt);
        Assert.Equal(211.25, usage.TotalCredits);
    }

    [Theory]
    [InlineData("free", 200)]
    [InlineData("starter", 1600)]
    [InlineData("pro", 4200)]
    [InlineData("unlimited", 9000)]
    public void MissingCreditLimit_UsesMacBackwardCompatibleMapping(string id, int expected)
    {
        using var json = JsonDocument.Parse($$"""
            {"id":"{{id}}","name":"Plan","price_usd_cents":0,"price_bdt_cents":0,
             "usage_limit_minutes":20,"allowed_models":[],"max_languages":1,"max_history_sessions":3}
            """);

        Assert.Equal(expected, PlanRow.FromJson(json.RootElement).CreditLimit);
    }

    [Theory]
    [InlineData("deepseek/deepseek-v4-flash-0731", 0.5)]
    [InlineData("gemini-2.5-flash-lite", 0.5)]
    [InlineData("gemini-2.5-flash", 1.5)]
    [InlineData("gemini-2.5-pro", 6.0)]
    public void ModelCreditCosts_MatchMac(string model, double expected)
        => Assert.Equal(expected, SubscriptionService.CreditCostForModel(model));

    [Fact]
    public void PlanIndexedLimits_MatchMac()
    {
        Assert.True(AppConfig.RegenerationCooldowns.SequenceEqual(new[] { 2d, 1.5d, 1d, 0.75d }));
        Assert.True(AppConfig.ScreenCaptureCooldowns.SequenceEqual(new[] { 0d, 2d, 1d, 0.75d }));
        Assert.True(AppConfig.IntentBubbleCooldowns.SequenceEqual(new[] { 1.5d, 1d, 0.75d, 0.5d }));
        Assert.True(AppConfig.HourlyCaps.SequenceEqual(new[] { 120, 300, 700, 1200 }));
        Assert.Equal(17d, AppConfig.EstimatedMixedCreditsPerMinute);
        Assert.Equal(2.11d, AppConfig.CreditCostSttPerMinute);
    }
}
