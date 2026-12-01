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
public sealed class PlanCardModel : System.ComponentModel.INotifyPropertyChanged
{
    public string Id { get; init; } = "";
    public string Name { get; init; } = "";
    public event System.ComponentModel.PropertyChangedEventHandler? PropertyChanged;
    public string PriceText { get; private set; } = "";
    public string BillingDetailText { get; private set; } = "";
    public bool HasSamePlanDetails(PlanCardModel other) =>
        Id == other.Id && Name == other.Name && IsCurrent == other.IsCurrent && CanUpgrade == other.CanUpgrade &&
        CreditsText == other.CreditsText && ProfilesText == other.ProfilesText && ModelsText == other.ModelsText &&
        Tagline == other.Tagline && BadgeText == other.BadgeText && PopularText == other.PopularText &&
        AccentColor.Equals(other.AccentColor) && BadgeBackgroundColor.Equals(other.BadgeBackgroundColor) &&
        BadgeForegroundColor.Equals(other.BadgeForegroundColor) && Features.SequenceEqual(other.Features);
    public void UpdateBilling(PlanCardModel next)
    {
        if (PriceText == next.PriceText && BillingDetailText == next.BillingDetailText) return;
        PriceText = next.PriceText;
        BillingDetailText = next.BillingDetailText;
        PropertyChanged?.Invoke(this, new(nameof(PriceText)));
        PropertyChanged?.Invoke(this, new(nameof(BillingDetailText)));
        PropertyChanged?.Invoke(this, new(nameof(ShowBillingDetail)));
    }
    public Visibility ShowBillingDetail => string.IsNullOrEmpty(BillingDetailText) ? Visibility.Collapsed : Visibility.Visible;
    public string Tagline { get; init; } = "";
    public string CreditsText { get; init; } = "";
    public string ProfilesText { get; init; } = "";
    public string ModelsText { get; init; } = "";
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
    // macOS planGridCard: CURRENT wins; only otherwise does Pro / Premium get its marketing badge.
    public Visibility ShowBestValue => Id == "premium" && !IsCurrent ? Visibility.Visible : Visibility.Collapsed;
    public List<string> Features { get; init; } = [];
    public Visibility ShowFeatures => Features.Count == 0 ? Visibility.Collapsed : Visibility.Visible;

    public bool IsCurrent { get; init; }
    public bool CanUpgrade { get; init; }
    public Visibility ShowUpgradeButton => IsCurrent ? Visibility.Collapsed : Visibility.Visible;
    public bool IsLowerTier { get; init; }

    // macOS planGridCard: "Get Started" signed out; otherwise Upgrade / Downgrade / Change plan.
    public string UpgradeButtonText => ActionLabel(SupabaseService.Shared.IsAuthenticated, CanUpgrade, IsLowerTier);

    internal static string ActionLabel(bool isAuthenticated, bool canUpgrade, bool isLowerTier) =>
        !isAuthenticated ? "Get Started"
        : canUpgrade ? "Upgrade"
        : isLowerTier ? "Downgrade"
        : "Change plan";
    public bool CanChoosePlan => !IsCurrent;

    // A lower tier is a quiet "Switch to …" link, not a full-width grey
    // "Downgrade" bar that reads as disabled and draws the eye towards leaving.
    public bool ShowsSwitchLink => SupabaseService.Shared.IsAuthenticated && !IsCurrent && !CanUpgrade && IsLowerTier;
    public Visibility SwitchLinkVisibility => ShowsSwitchLink ? Visibility.Visible : Visibility.Collapsed;
    public Visibility PlanButtonVisibility => ShowsSwitchLink ? Visibility.Collapsed : Visibility.Visible;
    public string SwitchLinkText => $"Switch to {Name}";
    public string SwitchLinkAutomationName => $"Downgrade to {Name}";
    public string PlanActionText => IsCurrent ? "Current plan" : UpgradeButtonText;
    // Same orange surface as the control bar and auth buttons: lit from above
    // (#FF7029 = brand orange + white@0.16), shaded below (#E64D00 = + black@0.10),
    // with an inset hairline. "Current plan" is a status, so it is a quiet green
    // instead of the neutral grey, and never reads as an orange action.
    public Brush PlanActionBrush => CanUpgrade
        ? Vertical(Color.FromArgb(255, 255, 112, 41), Color.FromArgb(255, 255, 85, 0), Color.FromArgb(255, 230, 77, 0))
        // Sideways moves get the raised neutral surface (SubscriptionActionStyle);
        // "Current plan" a firmer green, so neither sinks into the card.
        : IsCurrent ? new SolidColorBrush(ThemeManager.IsDark ? Color.FromArgb(51, 52, 211, 153) : Color.FromArgb(38, 5, 150, 105))
        : ThemeManager.IsDark
            ? Vertical(Color.FromArgb(51, 255, 255, 255), Color.FromArgb(42, 255, 255, 255), Color.FromArgb(33, 255, 255, 255))
            : Vertical(Color.FromArgb(255, 250, 250, 250), Color.FromArgb(255, 240, 240, 240), Color.FromArgb(255, 230, 230, 230));
    public Brush PlanActionEdgeBrush => CanUpgrade
        ? Vertical(Color.FromArgb(107, 255, 255, 255), Color.FromArgb(15, 255, 255, 255), Color.FromArgb(46, 0, 0, 0))
        : IsCurrent ? new SolidColorBrush(ThemeManager.IsDark ? Color.FromArgb(140, 52, 211, 153) : Color.FromArgb(115, 5, 150, 105))
        : ThemeManager.IsDark
            ? Vertical(Color.FromArgb(77, 255, 255, 255), Color.FromArgb(40, 255, 255, 255), Color.FromArgb(26, 255, 255, 255))
            : Vertical(Color.FromArgb(26, 0, 0, 0), Color.FromArgb(36, 0, 0, 0), Color.FromArgb(46, 0, 0, 0));
    public Brush PlanActionForegroundBrush => new SolidColorBrush(ResolveActionForegroundColor(CanUpgrade, IsCurrent, ThemeManager.IsDark));

    internal static Color ResolveActionForegroundColor(bool canUpgrade, bool isCurrent, bool isDark) => canUpgrade
        ? Colors.White
        : isCurrent ? (isDark ? Color.FromArgb(255, 52, 211, 153) : Color.FromArgb(255, 5, 150, 105))
        : (isDark ? Color.FromArgb(255, 245, 245, 247) : Color.FromArgb(255, 31, 28, 26));

    internal static Color ResolveSurfaceColor(bool isCurrent, bool isRecommended, bool isDark) => isCurrent
        ? (isDark ? Color.FromArgb(30, 52, 211, 153) : Color.FromArgb(28, 5, 150, 105))
        : isRecommended ? Color.FromArgb(18, 255, 85, 0)
        : (isDark ? Color.FromArgb(18, 128, 128, 128) : Color.FromArgb(228, 255, 255, 255));

    internal static Color ResolveNeutralBorderColor(bool isDark) =>
        isDark ? Color.FromArgb(31, 255, 255, 255) : Color.FromArgb(28, 0, 0, 0);

    private static LinearGradientBrush Vertical(Color top, Color middle, Color bottom) => new()
    {
        StartPoint = new Windows.Foundation.Point(0.5, 0),
        EndPoint = new Windows.Foundation.Point(0.5, 1),
        GradientStops =
        {
            new GradientStop { Color = top, Offset = 0 },
            new GradientStop { Color = middle, Offset = 0.5 },
            new GradientStop { Color = bottom, Offset = 1 },
        },
    };
    public Brush PlanSurfaceBrush => new SolidColorBrush(ResolveSurfaceColor(IsCurrent, IsRecommended, ThemeManager.IsDark));
    // macOS planGridCard: the one card to look at is yours, or the recommended upgrade.
    public bool IsRecommended => Id == "pro" && !IsCurrent && (CanUpgrade || !SupabaseService.Shared.IsAuthenticated);
    public Brush PlanBorderBrush => IsCurrent || IsRecommended
        ? Vertical(IsCurrent ? Color.FromArgb(140, 52, 211, 153) : Color.FromArgb(140, 255, 85, 0),
                   IsCurrent ? Color.FromArgb(70, 52, 211, 153) : Color.FromArgb(70, 255, 85, 0),
                   IsCurrent ? Color.FromArgb(30, 52, 211, 153) : Color.FromArgb(30, 255, 85, 0))
        : new SolidColorBrush(ResolveNeutralBorderColor(ThemeManager.IsDark));
    public string CurrentLabel => "CURRENT PLAN";
    public Visibility ShowCurrentLabel => IsCurrent ? Visibility.Visible : Visibility.Collapsed;

    // ── Canonical fallback plans (parity with macOS SubscriptionService.fallbackPlans) ──
    // Tuple: id, name, prices, credit limits (the BDT slots mirror USD: BDT
    // pricing was retired 2026-09-27), models label, extra feature lines.
    private static readonly (string Id, string Name, int UsdCents, int BdtCents, int CreditLimitUsd, int CreditLimitBdt, string Models, string[] Extra)[] DefaultPlans =
    [
        ("free",      "Free",      0,    0, 120,  120,  "1 AI model",                  new[] { "5 screen captures a month" }),
        ("starter",   "Starter",   999,  0, 1000, 1000, "All fast AI models",         new[] { "Screen capture" }),
        ("pro",       "Pro",       1499, 0, 2500, 2500, "All fast AI models",         new[] { "Advanced screen & code analysis" }),
        ("premium", "Premium",   1999, 0, 5000, 5000, "All AI models, incl. Claude Sonnet", new[] { "Advanced screen & code analysis", "Priority support" }),
    ];

    /// <summary>Build the ordered plan-card list from live plans, falling back to defaults.</summary>
    public static List<PlanCardModel> Build(SubscriptionService sub, bool isAnnualBilling = false)
    {
        var currentPlanId = sub.PlanId;
        var currentSortOrder = sub.CurrentPlan?.SortOrder ?? 0;

        var livePlans = sub.AllPlans;
        var cards = new List<PlanCardModel>();

        if (livePlans is { Count: > 0 })
        {
            foreach (var plan in livePlans.OrderBy(p => p.SortOrder))
            {
                cards.Add(FromPlanRow(plan, currentPlanId, currentSortOrder, sub, isAnnualBilling));
            }
            return cards;
        }

        // Fallback: canonical defaults so the comparison is never empty/wrong.
        int sortIndex = 0;
        foreach (var d in DefaultPlans)
        {
            cards.Add(FromDefault(d, sortIndex++, currentPlanId, currentSortOrder, sub, isAnnualBilling));
        }
        return cards;
    }

    private static PlanCardModel FromPlanRow(
        PlanRow plan,
        string currentPlanId,
        int currentSortOrder,
        SubscriptionService sub,
        bool isAnnualBilling)
    {
        int regionalCredits = plan.CreditLimitFor(sub.IsBangladeshi);
        string models = ModelsTextFor(plan);
        var features = new List<string>();
        if (CapturesTextFor(plan) is { } captures) features.Add(captures);
        if (plan.Features is { Count: > 0 })
        {
            foreach (var kv in plan.Features.Where(kv => kv.Value))
                features.Add(PrettyFeature(kv.Key));
        }

        features.Add(plan.Id == "free" ? "Profiles stay on this device" : "Profile, context & settings sync");

        return new PlanCardModel
        {
            Id = plan.Id,
            Name = plan.Name,
            PriceText = PriceTextFor(sub, plan.PriceUsdCents, plan.PriceBdtCents, isAnnualBilling, plan.AnnualPriceUsdCents),
            BillingDetailText = BillingDetailFor(sub, plan.PriceUsdCents, plan.PriceBdtCents, isAnnualBilling, plan.AnnualPriceUsdCents),
            Tagline = PlanTagline(plan.Id),
            CreditsText = FormatCreditsText(regionalCredits, perMonth: true),
            ProfilesText = plan.MaxProfiles < 0 ? "Unlimited profiles" : $"{plan.MaxProfiles} saved profile{(plan.MaxProfiles == 1 ? "" : "s")}",
            ModelsText = models,
            BadgeText = BadgeFor(plan.Id),
            BadgeBackgroundColor = BadgeBackgroundColorFor(plan.Id),
            BadgeForegroundColor = BadgeForegroundColorFor(plan.Id),
            PopularText = plan.Id == "pro" ? "POPULAR" : "",
            Features = features,
            IsCurrent = string.Equals(plan.Id, currentPlanId, StringComparison.OrdinalIgnoreCase),
            CanUpgrade = plan.SortOrder > currentSortOrder,
            IsLowerTier = plan.SortOrder < currentSortOrder,
            AccentColor = AccentColorFor(plan.Id),
        };
    }

    /// <summary>"1 AI model", "All fast AI models" or "All AI models, incl. Claude Sonnet"; the Free fallback is a hidden retry, not a pick.</summary>
    internal static string ModelsTextFor(PlanRow plan)
    {
        var picks = plan.Id == "free"
            ? plan.AllowedModels.Where(m => m != AppConfig.FallbackGeminiModel).ToList()
            : plan.AllowedModels;
        if (picks.Count <= 1) return "1 AI model";
        return picks.Contains(AppConfig.ClaudeSonnetModel) ? "All AI models, incl. Claude Sonnet" : "All fast AI models";
    }

    /// <summary>"5 screen captures a month" on a capped plan, the capture tier otherwise, null when the plan has no vision.</summary>
    internal static string? CapturesTextFor(PlanRow plan)
    {
        if (string.Equals(plan.VisionTier, "none", StringComparison.OrdinalIgnoreCase)) return null;
        if (plan.MonthlyCaptureLimit >= 0) return $"{plan.MonthlyCaptureLimit} screen captures a month";
        return string.Equals(plan.VisionTier, "advanced", StringComparison.OrdinalIgnoreCase)
            ? "Advanced screen & code analysis" : "Screen capture";
    }

    private static PlanCardModel FromDefault(
        (string Id, string Name, int UsdCents, int BdtCents, int CreditLimitUsd, int CreditLimitBdt, string Models, string[] Extra) d,
        int sortOrder,
        string currentPlanId,
        int currentSortOrder,
        SubscriptionService sub,
        bool isAnnualBilling)
    {
        int regionalCredits = d.CreditLimitUsd;
        var features = new List<string>(d.Extra);

        features.Add(d.Id == "free" ? "Profiles stay on this device" : "Profile, context & settings sync");
        return new PlanCardModel
        {
            Id = d.Id,
            Name = d.Name,
            PriceText = PriceTextFor(sub, d.UsdCents, d.BdtCents, isAnnualBilling),
            BillingDetailText = BillingDetailFor(sub, d.UsdCents, d.BdtCents, isAnnualBilling),
            Tagline = PlanTagline(d.Id),
            CreditsText = FormatCreditsText(regionalCredits, perMonth: true),
            ProfilesText = d.Id == "premium" ? "Unlimited profiles" : d.Id == "free" ? "1 saved profile" : d.Id == "starter" ? "3 saved profiles" : "10 saved profiles",
            ModelsText = d.Models,
            BadgeText = BadgeFor(d.Id),
            BadgeBackgroundColor = BadgeBackgroundColorFor(d.Id),
            BadgeForegroundColor = BadgeForegroundColorFor(d.Id),
            PopularText = d.Id == "pro" ? "POPULAR" : "",
            Features = features,
            IsCurrent = string.Equals(d.Id, currentPlanId, StringComparison.OrdinalIgnoreCase),
            CanUpgrade = sortOrder > currentSortOrder,
            IsLowerTier = sortOrder < currentSortOrder,
            AccentColor = AccentColorFor(d.Id),
        };
    }

    private static string FreePriceText(SubscriptionService sub) =>
        "$0.00 / month";

    private static string PriceTextFor(SubscriptionService sub, int usdCents, int bdtCents, bool isAnnualBilling, int? annualUsdCents = null)
    {
        if (usdCents <= 0) return FreePriceText(sub);
        var price = isAnnualBilling
            ? sub.FormatAnnualMonthlyPrice(usdCents, bdtCents, annualUsdCents)
            : sub.FormatPrice(usdCents, bdtCents);
        return $"{price} / month";
    }

    private static string BillingDetailFor(SubscriptionService sub, int usdCents, int bdtCents, bool isAnnualBilling, int? annualUsdCents = null)
        => isAnnualBilling && usdCents > 0
            ? $"{sub.FormatAnnualPrice(usdCents, bdtCents, annualUsdCents)}/yr billed annually"
            : string.Empty;

    private static string PlanTagline(string id) => id switch
    {
        "free" => "A simple way to try Meeting Flow",
        "starter" => "For focused, occasional meetings",
        "pro" => "For frequent interview and work calls",
        "premium" => "For back-to-back meetings, every week",
        _ => "More room for your meeting workflow",
    };

    private static string FormatCreditsText(int credits, bool perMonth)
    {
        if (credits < 0) return "Unlimited credits";
        string period = perMonth ? " / month" : string.Empty;
        // Credits first; the meeting minutes give the count a scale (web + macOS parity).
        return $"{credits:N0} credits{period} · {MeetingTimeText.PlanMinutes(credits)} of meetings";
    }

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
            credits = $"{creditLimit:N0} credits/mo ({MeetingTimeText.PlanMinutes(creditLimit)})";
        }

        string models = modelsLabelOverride ?? (allowedModels is { Count: > 0 }
            ? (allowedModels.Count > 4 ? "All models" : $"{allowedModels.Count} model{(allowedModels.Count == 1 ? "" : "s")}")
            : "2 AI models");

        return $"{credits} • {models}";
    }

    private static string BadgeFor(string id) => id switch
    {
        "free" => "FREE",
        "starter" => "STARTER",
        "pro" => "PRO",
        "premium" => "PREMIUM",
        _ => id.ToUpperInvariant()
    };

    private static Color BadgeBackgroundColorFor(string id) => id switch
    {
        "starter" => Color.FromArgb(0x33, 0x29, 0x79, 0xFF),
        "pro" => Color.FromArgb(0xFF, 0x8B, 0x5C, 0xF6),
        "premium" => Color.FromArgb(0xFF, 0xD9, 0xA6, 0x0D),
        _ => Color.FromArgb(0x40, 0x64, 0x74, 0x8B),
    };

    private static Color BadgeForegroundColorFor(string id) => id switch
    {
        "starter" => Color.FromArgb(0xFF, 0x25, 0x63, 0xEB),
        "pro" or "premium" => Colors.White,
        _ => Color.FromArgb(0xFF, 0xB3, 0xB3, 0xB3),
    };

    private static Color AccentColorFor(string id) => id switch
    {
        "starter" => Color.FromArgb(0xFF, 0x25, 0x63, 0xEB),
        "pro" => Color.FromArgb(0xFF, 0x8B, 0x5C, 0xF6),
        "premium" => Color.FromArgb(0xFF, 0xD9, 0xA6, 0x0D),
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
            : (plan.UsageLimitMinutes < 0 ? -1 : (int)(plan.UsageLimitMinutes * AppConfig.EstimatedMixedCreditsPerMinute));

    /// <summary>Global USD allowance; <paramref name="isBangladeshi"/> is ignored since BDT was retired.</summary>
    public static int CreditLimitFor(this PlanRow plan, bool isBangladeshi)
        => plan.CreditLimitOrDefault();
}
