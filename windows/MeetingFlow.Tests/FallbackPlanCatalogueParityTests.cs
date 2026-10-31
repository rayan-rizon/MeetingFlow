using System.Linq;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// The plan catalogue must be present before — and without — a successful
/// fetch. Windows previously started with an empty list, so a first launch with
/// no network (no grace cache to fall back to either) showed no plans, collapsed
/// MaxProfiles to 1 and made IsModelAllowed reject every model, while macOS in
/// the same state showed the full catalogue and correct free-tier entitlements.
///
/// Source of truth: `fallbackPlans` in macOS SubscriptionService.swift.
/// </summary>
public sealed class FallbackPlanCatalogueParityTests
{
    [Fact]
    public void PublishedAnnualAmountOverridesMonthlyFormula()
    {
        using var document = System.Text.Json.JsonDocument.Parse("""
        {"id":"pro","name":"Pro","price_usd_cents":1799,"price_usd_annual_cents":18001}
        """);
        var plan = PlanRow.FromJson(document.RootElement);
        Assert.Equal(18001, plan.AnnualPriceUsdCents);
    }

    private static PlanRow Plan(string id) =>
        SubscriptionService.Shared.AllPlans.Single(plan => plan.Id == id);

    [Fact]
    public void Catalogue_IsSeededBeforeAnyFetch()
    {
        Assert.Equal(
            ["free", "starter", "pro", "unlimited"],
            SubscriptionService.Shared.AllPlans
                .OrderBy(plan => plan.SortOrder)
                .Select(plan => plan.Id));
    }

    [Fact]
    public void FreePlan_MatchesMacOsEntitlements()
    {
        var free = Plan("free");
        Assert.Equal(0, free.SortOrder);
        Assert.Equal(0, free.PriceUsdCents);
        Assert.Equal(120, free.CreditLimit);
        Assert.Equal(26, free.UsageLimitMinutes);
        Assert.Equal(10, free.MaxRpm);
        Assert.Equal(1, free.MaxProfiles);
        Assert.Equal("basic", free.VisionTier);
        Assert.Equal(5, free.MonthlyCaptureLimit);
        Assert.False(free.AiInsightsEnabled);
        // One pick (Luna) plus the fallback the app retries on, which the picker hides.
        Assert.Equal(["openai/gpt-6-luna", "deepseek/deepseek-v4-flash-0731"], free.AllowedModels);
    }

    [Fact]
    public void PaidPlans_MatchMacOsCreditsAndRpm()
    {
        Assert.Equal((1_000, 20, 3, "basic"),
            (Plan("starter").CreditLimit, Plan("starter").MaxRpm,
             Plan("starter").MaxProfiles, Plan("starter").VisionTier));
        Assert.Equal((2_500, 40, 10, "advanced"),
            (Plan("pro").CreditLimit, Plan("pro").MaxRpm,
             Plan("pro").MaxProfiles, Plan("pro").VisionTier));
        Assert.Equal((5_000, 60, -1, "advanced"),
            (Plan("unlimited").CreditLimit, Plan("unlimited").MaxRpm,
             Plan("unlimited").MaxProfiles, Plan("unlimited").VisionTier));
    }

    [Fact]
    public void OnlyFreeCapsScreenCaptures()
    {
        foreach (var id in new[] { "starter", "pro", "unlimited" })
            Assert.Equal(-1, Plan(id).MonthlyCaptureLimit);
    }

    [Fact]
    public void FreePicker_ShowsLunaAloneAndHidesTheFallback()
    {
        Assert.Equal(["1 AI model"], new[] { PlanCardModel.ModelsTextFor(Plan("free")) });
        Assert.Equal("5 screen captures a month", PlanCardModel.CapturesTextFor(Plan("free")));
        Assert.Equal("All fast AI models", PlanCardModel.ModelsTextFor(Plan("pro")));
        Assert.Equal("All AI models, incl. Claude Sonnet", PlanCardModel.ModelsTextFor(Plan("unlimited")));
    }

    [Fact]
    public void PremiumPlan_TreatsUnlimitedAsNegativeOne()
    {
        // macOS encodes "unlimited" as -1 rather than a large number; the UI
        // branches on the sign, so a positive placeholder would render a cap.
        var premium = Plan("unlimited");
        Assert.Equal(-1, premium.MaxLanguages);
        Assert.Equal(-1, premium.MaxHistorySessions);
        Assert.Equal(-1, premium.MaxProfiles);
    }

    [Fact]
    public void ModelGate_EveryPlanAllowsThePrimaryAndItsFallbackOffline()
    {
        // The point of the catalogue: entitlements resolve with no network. The
        // fallback must be allowed too, or the proxy refuses the retry.
        foreach (var id in new[] { "free", "starter", "pro", "unlimited" })
        {
            Assert.Contains("openai/gpt-6-luna", Plan(id).AllowedModels);
            Assert.Contains("deepseek/deepseek-v4-flash-0731", Plan(id).AllowedModels);
            Assert.DoesNotContain(Plan(id).AllowedModels, m => m.StartsWith("gemini-"));
        }
    }

    [Fact]
    public void ModelGate_OnlyPremiumIncludesClaudeSonnet()
    {
        foreach (var id in new[] { "free", "starter", "pro" })
            Assert.DoesNotContain("anthropic/claude-sonnet-5.5", Plan(id).AllowedModels);
        Assert.Contains("anthropic/claude-sonnet-5.5", Plan("unlimited").AllowedModels);
    }

    [Fact]
    public void AnnualPricing_MatchesTheSharedPriceTable()
    {
        // macOS SubscriptionPlan.annualPriceUsdCents, web/lib/plans.ts and the billing
        // catalogue migration all use fixed annual prices: $99.99, $149.99 and $199.99.
        Assert.Equal(9_999, Plan("starter").AnnualPriceUsdCents);
        Assert.Equal(14_999, Plan("pro").AnnualPriceUsdCents);
        Assert.Equal(19_999, Plan("unlimited").AnnualPriceUsdCents);
    }
}
