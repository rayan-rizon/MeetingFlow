using System;
using System.Collections.Generic;
using System.Linq;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// View model for a single plan card in the Subscription tab.
/// Mirrors macOS SubscriptionView.planCard — same data source (live Supabase plans
/// via SubscriptionService.AllPlans), same badges, pricing, and feature lines, with a
/// canonical fallback list when the network plans have not loaded.
///
/// Colors are stored as <see cref="Color"/> value types (safe to construct on any
/// thread) and <see cref="Brush"/>es are created lazily on first access — which happens
/// during XAML binding on the UI thread. This keeps the model constructible off the UI
/// thread (e.g. in unit tests) without throwing COMException from eager brush creation.
/// </summary>
public sealed class PlanCardModel
{
    public string Id { get; init; } = "";
    public string Name { get; init; } = "";
    public string PriceText { get; init; } = "";
    public string BadgeText { get; init; } = "";
    public Visibility ShowBadge => string.IsNullOrEmpty(BadgeText) ? Visibility.Collapsed : Visibility.Visible;

    public Color BadgeBackgroundColor { get; init; } = Color.FromArgb(0x40, 0x64, 0x74, 0x8B);
    public Color BadgeForegroundColor { get; init; } = Colors.White;
    public Color AccentColor { get; init; } = Color.FromArgb(0xFF, 0x25, 0x63, 0xEB);

    private Brush? _badgeBackground;
    private Brush? _badgeForeground;
    private Brush? _accentBrush;
    public Brush BadgeBackground => _badgeBackground ??= new SolidColorBrush(BadgeBackgroundColor);
    public Brush BadgeForeground => _badgeForeground ??= new SolidColorBrush(BadgeForegroundColor);
    public Brush AccentBrush => _accentBrush ??= new SolidColorBrush(AccentColor);

    public string PopularText { get; init; } = "";
    public Visibility ShowPopular => string.IsNullOrEmpty(PopularText) ? Visibility.Collapsed : Visibility.Visible;
    public List<string> Features { get; init; } = [];

    public bool IsCurrent { get; init; }
    public bool CanUpgrade { get; init; }
    public Visibility ShowUpgradeButton => (!IsCurrent && Id != "free") ? Visibility.Visible : Visibility.Collapsed;
    public string UpgradeButtonText => $"Upgrade to {Name}";
    public string CurrentLabel => "CURRENT PLAN";
    public Visibility ShowCurrentLabel => IsCurrent ? Visibility.Visible : Visibility.Collapsed;

    // ── Canonical fallback plans (parity with macOS SubscriptionService.fallbackPlans) ──
    // Tuple: id, name, prices, USD/BDT credit limits, models label, extra feature lines.
    private static readonly (string Id, string Name, int UsdCents, int BdtCents, int CreditLimitUsd, int CreditLimitBdt, string Models, string[] Extra)[] DefaultPlans =
    [
        ("free",      "Free",      0,    0,      200, 200,  "Flash Lite",                 new[] { "Basic models (Flash Lite)" }),
        ("starter",   "Starter",   999,  49900,  1600, 650,  "Flash + Flash Lite",         new[] { "Credits refresh each billing cycle" }),
        ("pro",       "Pro",       1499, 79900,  4200, 1600, "All models (Flash, Pro)",    new[] { "Screen capture support", "Priority support" }),
        ("unlimited", "Premium",   1999, 149900, 9000, 4200, "All models incl. Gemini Pro", new[] { "Screen capture + code panel", "Early access to new features" }),
    ];

    /// <summary>Build the ordered plan-card list from live plans, falling back to defaults.</summary>
    public static List<PlanCardModel> Build(SubscriptionService sub)
    {
        var currentPlanId = sub.PlanId;
        var currentSortOrder = sub.CurrentPlan?.SortOrder ?? 0;

        var livePlans = sub.AllPlans;
        var cards = new List<PlanCardModel>();

        if (livePlans is { Count: > 0 })
        {
            foreach (var plan in livePlans.OrderBy(p => p.SortOrder))
            {
                cards.Add(FromPlanRow(plan, currentPlanId, currentSortOrder, sub));
            }
            return cards;
        }

        // Fallback: canonical defaults so the comparison is never empty/wrong.
        int sortIndex = 0;
        foreach (var d in DefaultPlans)
        {
            cards.Add(FromDefault(d, sortIndex++, currentPlanId, currentSortOrder, sub));
        }
        return cards;
    }

    private static PlanCardModel FromPlanRow(PlanRow plan, string currentPlanId, int currentSortOrder, SubscriptionService sub)
    {
        var features = new List<string> { DescribePlan(plan.CreditLimitFor(sub.IsBangladeshi), plan.AllowedModels) };
        if (plan.Features is { Count: > 0 })
        {
            foreach (var kv in plan.Features.Where(kv => kv.Value))
                features.Add(PrettyFeature(kv.Key));
        }

        return new PlanCardModel
        {
            Id = plan.Id,
            Name = plan.Name,
            // FormatPrice is locale-aware (৳ + Bangla digits for BD users, $ otherwise).
            PriceText = plan.PriceUsdCents <= 0 ? FreePriceText(sub) : $"{sub.FormatPrice(plan.PriceUsdCents, plan.PriceBdtCents)} / month",
            BadgeText = BadgeFor(plan.Id),
            BadgeBackgroundColor = BadgeBackgroundColorFor(plan.Id),
            BadgeForegroundColor = BadgeForegroundColorFor(plan.Id),
            PopularText = plan.Id == "pro" ? "POPULAR" : "",
            Features = features,
            IsCurrent = string.Equals(plan.Id, currentPlanId, StringComparison.OrdinalIgnoreCase),
            CanUpgrade = plan.SortOrder > currentSortOrder,
            AccentColor = AccentColorFor(plan.Id),
        };
    }

    private static PlanCardModel FromDefault(
        (string Id, string Name, int UsdCents, int BdtCents, int CreditLimitUsd, int CreditLimitBdt, string Models, string[] Extra) d,
        int sortOrder, string currentPlanId, int currentSortOrder, SubscriptionService sub)
    {
        var features = new List<string> { DescribePlan(sub.IsBangladeshi ? d.CreditLimitBdt : d.CreditLimitUsd, null, d.Models) };
        features.AddRange(d.Extra);

        return new PlanCardModel
        {
            Id = d.Id,
            Name = d.Name,
            // Locale-aware: ৳499 / ৳799 / ৳1499 for Bangladeshi users, USD otherwise.
            PriceText = d.UsdCents <= 0 ? FreePriceText(sub) : $"{sub.FormatPrice(d.UsdCents, d.BdtCents)} / month",
            BadgeText = BadgeFor(d.Id),
            BadgeBackgroundColor = BadgeBackgroundColorFor(d.Id),
            BadgeForegroundColor = BadgeForegroundColorFor(d.Id),
            PopularText = d.Id == "pro" ? "POPULAR" : "",
            Features = features,
            IsCurrent = string.Equals(d.Id, currentPlanId, StringComparison.OrdinalIgnoreCase),
            CanUpgrade = sortOrder > currentSortOrder,
            AccentColor = AccentColorFor(d.Id),
        };
    }

    private static string FreePriceText(SubscriptionService sub) =>
        sub.IsBangladeshi ? "৳০ / month" : "$0 / month";

    /// <summary>macOS planDescription parity: "{credits} credits/mo (≈ {time}) • {models}".</summary>
    private static string DescribePlan(int creditLimit, List<string>? allowedModels, string? modelsLabelOverride = null)
    {
        string credits;
        if (creditLimit < 0)
        {
            credits = "Unlimited credits";
        }
        else
        {
            var mins = creditLimit / 5;
            var timeStr = mins >= 60 ? $"≈ {mins / 60}h" : $"≈ {mins} min";
            credits = $"{creditLimit} credits/mo ({timeStr})";
        }

        string models = modelsLabelOverride ?? (allowedModels is { Count: > 0 }
            ? (allowedModels.Count > 4 ? "All models" : $"{allowedModels.Count} model{(allowedModels.Count == 1 ? "" : "s")}")
            : "Flash Lite");

        return $"{credits} • {models}";
    }

    private static string BadgeFor(string id) => id switch
    {
        "free" => "FREE",
        "starter" => "STARTER",
        "pro" => "PRO",
        "unlimited" => "PREMIUM",
        _ => id.ToUpperInvariant()
    };

    private static Color BadgeBackgroundColorFor(string id) => id switch
    {
        "starter" => Color.FromArgb(0x33, 0x29, 0x79, 0xFF),
        "pro" => Color.FromArgb(0xFF, 0x8B, 0x5C, 0xF6),
        "unlimited" => Color.FromArgb(0xFF, 0xD9, 0xA6, 0x0D),
        _ => Color.FromArgb(0x40, 0x64, 0x74, 0x8B),
    };

    private static Color BadgeForegroundColorFor(string id) => id switch
    {
        "starter" => Color.FromArgb(0xFF, 0x25, 0x63, 0xEB),
        "pro" or "unlimited" => Colors.White,
        _ => Color.FromArgb(0xFF, 0xB3, 0xB3, 0xB3),
    };

    private static Color AccentColorFor(string id) => id switch
    {
        "starter" => Color.FromArgb(0xFF, 0x25, 0x63, 0xEB),
        "pro" => Color.FromArgb(0xFF, 0x8B, 0x5C, 0xF6),
        "unlimited" => Color.FromArgb(0xFF, 0xD9, 0xA6, 0x0D),
        _ => Color.FromArgb(0xFF, 0x64, 0x74, 0x8B),
    };

    private static string PrettyFeature(string key) => key switch
    {
        "screen_capture" => "Screen capture support",
        "code_panel" => "Code panel",
        "priority_support" => "Priority support",
        "early_access" => "Early access to new features",
        _ => key.Replace('_', ' ')
    };
}

internal static class PlanRowExtensions
{
    /// <summary>Use the server's credit budget, retaining the legacy minutes fallback for staged databases.</summary>
    public static int CreditLimitOrDefault(this PlanRow plan)
        => plan.CreditLimit != 0
            ? plan.CreditLimit
            : (plan.UsageLimitMinutes < 0 ? -1 : plan.UsageLimitMinutes * 5);

    public static int CreditLimitFor(this PlanRow plan, bool isBangladeshi)
        => isBangladeshi && plan.CreditLimitBdt is { } bdt
            ? bdt
            : plan.CreditLimitOrDefault();
}
