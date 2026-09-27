using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Globalization;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Runtime.CompilerServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Threading.Tasks;
using System.Linq;
using System.IO;
using Microsoft.UI.Dispatching;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Manages subscription state, plan checking, model access, and checkout flows.
/// WinUI 3 equivalent of SubscriptionService.swift (macOS).
/// </summary>
public sealed class SubscriptionService : INotifyPropertyChanged
{
    // ── Singleton ─────────────────────────────────────────
    public static readonly SubscriptionService Shared = new();
    private readonly Dictionary<string, string> _checkoutRequestIds = new();
    private static readonly string[] ModelPreferenceOrder = AppConfig.PlanAnswerModels;

    /// <summary>Matches the macOS optimistic credit display; server billing remains authoritative.</summary>
    /// <remarks>
    /// macOS parity (<c>SubscriptionService.creditCost(for:)</c>): both answer
    /// models use the light rate. A local estimate only — the proxy settles on
    /// what OpenRouter actually billed.
    /// </remarks>
    public static double CreditCostForModel(string model)
    {
        _ = model;
        return AppConfig.CreditCostFlashLite;
    }
    private static readonly List<CreditPackRow> FallbackCreditPacks =
    [
        new("boost", "Boost", 1100, 350, 499, 19900, null, null, 10),
        new("plus", "Plus", 2400, 750, 999, 39900, null, null, 20),
        new("power", "Power", 5200, 1400, 1999, 69900, null, null, 30),
    ];

    // ── Dispatcher ────────────────────────────────────────
    private DispatcherQueue? _dispatcherQueue;

    /// <summary>
    /// Call once from the UI thread (e.g. during App startup) so that
    /// property-changed notifications are always marshalled to the UI thread.
    /// </summary>
    public void InitializeDispatcher()
    {
        _dispatcherQueue = DispatcherQueue.GetForCurrentThread();
    }

    // ── Fallback catalogue ────────────────────────────────
    //
    // Port of `fallbackPlans` in macOS SubscriptionService.swift. The plan
    // catalogue is public data, but the app needs it before — and without — a
    // successful fetch: on a first launch with no network there is no grace
    // cache to fall back to, and an empty catalogue means the Plans page shows
    // nothing, MaxProfiles collapses to 1 and IsModelAllowed rejects every
    // model. Seeding the same rows macOS ships keeps both clients showing the
    // same entitlements offline.
    //
    // The server row always wins when one arrives; these values must track the
    // `plans` table and the macOS copy.

    private static List<PlanRow> BuildFallbackPlans() =>
    [
        new PlanRow(
            Id: "free", Name: "Free",
            PriceUsdCents: 0, PriceBdtCents: 0,
            UsageLimitMinutes: 11, MaxRpm: 10,
            AllowedModels: [.. AppConfig.PlanAnswerModels],
            MaxLanguages: 1, MaxHistorySessions: 3, SortOrder: 0,
            StripePriceIdUsd: null, StripePriceIdBdt: null,
            StripePriceIdUsdAnnual: null, StripePriceIdBdtAnnual: null,
            Features: null)
        {
            CreditLimit = 200, CreditLimitBdt = 200,
            VisionTier = "none", MaxProfiles = 1, AiInsightsEnabled = false
        },
        new PlanRow(
            Id: "starter", Name: "Starter",
            PriceUsdCents: 999, PriceBdtCents: 49_900,
            UsageLimitMinutes: 94, MaxRpm: 20,
            AllowedModels: [.. AppConfig.PlanAnswerModels],
            MaxLanguages: 3, MaxHistorySessions: 10, SortOrder: 1,
            StripePriceIdUsd: "price_1T82jO87jcnM05LFzQQPoEb7",
            StripePriceIdBdt: "price_1T82jP87jcnM05LFEonQI4ot",
            StripePriceIdUsdAnnual: "price_1TD2H487jcnM05LFP2HFYecK",
            StripePriceIdBdtAnnual: "price_1TD2H487jcnM05LF81IwsGsK",
            Features: null)
        {
            CreditLimit = 1_600, CreditLimitBdt = 650,
            VisionTier = "basic", MaxProfiles = 3, AiInsightsEnabled = false
        },
        new PlanRow(
            Id: "pro", Name: "Pro",
            PriceUsdCents: 1_499, PriceBdtCents: 79_900,
            UsageLimitMinutes: 247, MaxRpm: 40,
            AllowedModels: [.. AppConfig.PlanAnswerModels],
            MaxLanguages: 10, MaxHistorySessions: 50, SortOrder: 2,
            StripePriceIdUsd: "price_1T82jP87jcnM05LFYLuCGIv9",
            StripePriceIdBdt: "price_1T82jQ87jcnM05LFkUNH8Hr2",
            StripePriceIdUsdAnnual: "price_1TD2H487jcnM05LFmPQiXmQA",
            StripePriceIdBdtAnnual: "price_1TD2H587jcnM05LFM2NTV3Bj",
            Features: null)
        {
            CreditLimit = 4_200, CreditLimitBdt = 1_600,
            VisionTier = "advanced", MaxProfiles = 10, AiInsightsEnabled = true
        },
        new PlanRow(
            Id: "unlimited", Name: "Premium",
            PriceUsdCents: 1_999, PriceBdtCents: 149_900,
            UsageLimitMinutes: 529, MaxRpm: 60,
            AllowedModels: [.. AppConfig.PlanAnswerModels],
            MaxLanguages: -1, MaxHistorySessions: -1, SortOrder: 3,
            StripePriceIdUsd: "price_1T82jR87jcnM05LFvwh96Cj8",
            StripePriceIdBdt: "price_1T82jR87jcnM05LFnGoARCTf",
            StripePriceIdUsdAnnual: "price_1TD2H587jcnM05LFZjtT6SvH",
            StripePriceIdBdtAnnual: "price_1TD2H687jcnM05LFa0Qvt8gN",
            Features: null)
        {
            CreditLimit = 9_000, CreditLimitBdt = 4_200,
            VisionTier = "advanced", MaxProfiles = -1, AiInsightsEnabled = true
        },
    ];

    // ── State ─────────────────────────────────────────────
    private PlanRow? _currentPlan;
    private UserSubscriptionRow? _subscription;
    private UsageSummaryRow? _usageSummary;
    private List<PlanRow> _allPlans = BuildFallbackPlans();
    private List<CreditPackRow> _creditPacks = new();
    private double _packCreditsAvailable;
    private bool _isLoading;
    private bool _hasLoadedInitialData;
    private double _pendingLocalMinutes;
    private readonly object _featureCooldownLock = new();
    private readonly FeatureActionLimiter _featureActions = new();
    private DateTime _lastScreenCaptureAtUtc = DateTime.MinValue;
    private DateTime _lastRegenerationAtUtc = DateTime.MinValue;
    private DateTime _lastIntentAtUtc = DateTime.MinValue;

    public PlanRow? CurrentPlan
    {
        get => _currentPlan;
        private set { _currentPlan = value; OnPropertyChanged(); }
    }

    public UserSubscriptionRow? Subscription
    {
        get => _subscription;
        private set { _subscription = value; OnPropertyChanged(); }
    }

    public UsageSummaryRow? UsageSummary
    {
        get => _usageSummary;
        private set { _usageSummary = value; OnPropertyChanged(); }
    }

    private CreditStatusRow? _creditStatus;

    /// <summary>
    /// The server's own view of plan, window, and balances. When present it
    /// overrides everything this service would otherwise infer from raw rows.
    /// </summary>
    public CreditStatusRow? CreditStatus
    {
        get => _creditStatus;
        private set { _creditStatus = value; OnPropertyChanged(); }
    }

    private string? _freeTierRefusal;

    /// <summary>
    /// Why the server will not admit this Free account's requests from this
    /// device; null when it will. macOS parity.
    /// </summary>
    public string? FreeTierRefusal
    {
        get => _freeTierRefusal;
        private set { _freeTierRefusal = value; OnPropertyChanged(); OnPropertyChanged(nameof(OutOfCreditsMessage)); }
    }

    /// <summary>Set by the meeting session; a running meeting may finish on the server's overdraft.</summary>
    public bool IsLiveMeetingActive { get; set; }

    public List<PlanRow> AllPlans
    {
        get => _allPlans;
        private set { _allPlans = value; OnPropertyChanged(); }
    }

    public List<CreditPackRow> CreditPacks
    {
        get => _creditPacks;
        private set { _creditPacks = value; OnPropertyChanged(); }
    }

    public double PackCreditsAvailable
    {
        get => _packCreditsAvailable;
        private set { _packCreditsAvailable = value; OnPropertyChanged(); }
    }

    public bool IsLoading
    {
        get => _isLoading;
        private set { _isLoading = value; OnPropertyChanged(); }
    }

    public bool HasLoadedInitialData
    {
        get => _hasLoadedInitialData;
        private set { _hasLoadedInitialData = value; OnPropertyChanged(); }
    }

    /// <summary>Optimistic local estimate of minutes consumed before server confirmation.</summary>
    public double PendingLocalMinutes => _pendingLocalMinutes;
    public double PendingLocalCredits => _pendingLocalMinutes;

    // ── Computed ──────────────────────────────────────────
    public string PlanId => CreditStatus?.PlanId ?? Subscription?.PlanId ?? "free";
    public bool IsFreePlan => PlanId == "free";
    public bool IsPro => PlanId == "pro" || PlanId == "unlimited";

    /// <summary>Whether the subscription has a payment failure (past_due or unpaid status from Stripe).</summary>
    public bool HasPaymentFailure
    {
        get
        {
            var status = Subscription?.Status;
            if (string.IsNullOrEmpty(status)) return false;
            return status == "past_due" || status == "unpaid";
        }
    }

    public double MinutesUsed => UsageSummary?.TotalMinutes ?? 0;
    public int MinutesLimit => CurrentPlan?.UsageLimitMinutes ?? 20;
    public double CreditsUsed => CreditStatus?.CreditsUsed
        ?? (UsageSummary?.TotalCredits > 0 ? UsageSummary.TotalCredits : MinutesUsed);
    public int CreditLimit
    {
        get
        {
            if (CreditStatus is { } status)
                return status.CreditLimit;
            if (CurrentPlan is { } plan)
                return IsBangladeshi ? plan.CreditLimitBdt ?? plan.CreditLimit : plan.CreditLimit;
            return 200;
        }
    }
    public string VisionTier => CurrentPlan?.VisionTier ?? "none";
    public bool CanUseVision => !string.Equals(VisionTier, "none", StringComparison.OrdinalIgnoreCase);

    public double UsagePercent
    {
        get
        {
            if (CreditLimit < 0) return 0;
            if (CreditLimit == 0) return 1;
            return Math.Min(1.0, (CreditsUsed + PendingLocalCredits) / CreditLimit);
        }
    }

    public List<string> AllowedModels => CurrentPlan?.AllowedModels ?? [.. AppConfig.PlanAnswerModels];

    public List<string> AvailableGeminiModels => AllowedModels
        .Distinct(StringComparer.Ordinal)
        .OrderBy(ModelSortKey)
        .ToList();

    public bool IsModelAllowed(string modelRawValue) => AllowedModels.Contains(modelRawValue);

    public int MaxRPM => CurrentPlan?.MaxRpm ?? 8;

    /// <summary>Saved profile slots for the active plan. -1 means unlimited.</summary>
    public int MaxProfiles => CurrentPlan?.MaxProfiles ?? 1;

    /// <summary>
    /// UI gate matching macOS ProfileHeaderView. The server remains authoritative
    /// when a profile is persisted, but the settings surface should not invite an
    /// action that the current plan cannot complete.
    /// </summary>
    public bool CanCreateProfile => MaxProfiles < 0 || ProfileManager.Shared.Profiles.Count < MaxProfiles;

    public bool CanUseAIInsights => CurrentPlan?.AiInsightsEnabled ?? false;

    public bool CanStartBillableRequest
    {
        get
        {
            if (CurrentPlan is null || UsageSummary is null)
            {
                return false;
            }

            if (FreeTierRefusal is not null)
            {
                return false;
            }

            if (CreditLimit < 0)
            {
                return true;
            }

            return (CreditsUsed + PendingLocalCredits) < CreditLimit
                || PackCreditsAvailable > 0
                || CanUseMeetingOverdraft;
        }
    }

    /// <summary>
    /// A meeting that is already running is not cut off the moment credits hit
    /// zero: the server lets it finish on a small overdraft that the next
    /// credit pack repays. A new meeting cannot start on it.
    /// </summary>
    public bool CanUseMeetingOverdraft =>
        IsLiveMeetingActive && CreditStatus is { MeetingOverdraftRemaining: > 0 };

    public bool IsOutOfCredits => CreditLimit >= 0 && (CreditStatus?.IsExhausted
        ?? (CreditsUsed + PendingLocalCredits >= CreditLimit && PackCreditsAvailable <= 0));

    public DateTimeOffset? CreditsResetAt => CreditStatus?.ResetsAt;
    public bool IsInPaymentGrace => CreditStatus?.InPaymentGrace ?? false;

    /// <summary>The one sentence every surface shows when credits run out. macOS parity.</summary>
    public static string OutOfCreditsMessageFor(DateTimeOffset? resetsAt)
    {
        var message = "You're out of credits. Add a credit pack in Settings › Subscription to keep going instantly, or upgrade your plan";
        return resetsAt is { } date
            ? $"{message} — your monthly credits refill on {date.ToLocalTime():MMM d, yyyy}."
            : message + ".";
    }

    public string OutOfCreditsMessage => FreeTierRefusal is { } reason
        ? FreeTierRefusalMessage(reason)
        : OutOfCreditsMessageFor(CreditsResetAt);

    /// <summary>Mirrors the AI endpoints' text for each Free-tier admission code.</summary>
    public static string FreeTierRefusalMessage(string reason) => reason switch
    {
        "free_device_limit" => "Another account already used this PC's Free credits this month. Upgrade to keep going, or sign in to that account.",
        "disposable_email" => "Free credits need a permanent email address. Sign up with your regular email, or upgrade.",
        "duplicate_email" => "This email is an alias of an account that already has Free credits. Sign in to that account, or upgrade.",
        _ => "Free credits are unavailable for this account. Upgrade to keep going.",
    };

    // macOS uses plan-indexed cooldown arrays to prevent accidental duplicate
    // calls. Keep the same policy on Windows; the native UI only owns the
    // capture mechanics, while this service owns entitlement timing.
    public bool TryBeginScreenCapture() => TryBeginFeature("capture", ref _lastScreenCaptureAtUtc, AppConfig.ScreenCaptureCooldowns);
    public bool TryBeginRegeneration() => TryBeginFeature("regeneration", ref _lastRegenerationAtUtc, AppConfig.RegenerationCooldowns);
    public bool TryBeginIntentClassification() => TryBeginFeature("intentBubble", ref _lastIntentAtUtc, AppConfig.IntentCooldowns);

    public bool TryBeginAlternatives() => TryBeginAction("alternatives", DateTimeOffset.UtcNow);

    private bool TryBeginAction(string action, DateTimeOffset now)
    {
        var rank = Math.Clamp(CurrentPlan?.SortOrder ?? 0, 0, AppConfig.HourlyCaps.Length - 1);
        return _featureActions.TryBegin(action, AppConfig.HourlyCaps[rank], now);
    }

    private bool TryBeginFeature(string action, ref DateTime lastStartedAtUtc, IReadOnlyList<double> cooldowns)
    {
        var rank = Math.Clamp(CurrentPlan?.SortOrder ?? 0, 0, cooldowns.Count - 1);
        var cooldown = cooldowns[Math.Min(rank, cooldowns.Count - 1)];
        lock (_featureCooldownLock)
        {
            var now = DateTime.UtcNow;
            if ((now - lastStartedAtUtc).TotalSeconds < cooldown)
                return false;
            if (!TryBeginAction(action, new DateTimeOffset(now))) return false;
            lastStartedAtUtc = now;
            return true;
        }
    }

    // ── Usage Alerts ────────────────────────────────────────
    public bool IsNearLimit => UsagePercent >= 0.80;
    public bool IsApproachingLimit => UsagePercent >= 0.90;
    public bool IsAtLimit => UsagePercent >= 1.0;
    private double _lastWarningThreshold;
    private string? _lastKnownPeriodStart;

    /// <summary>
    /// Minute multiplier for expensive models — Pro models cost 16x more per token,
    /// so their usage counts as 3x minutes to protect margins.
    /// </summary>
    public static double ModelMinuteMultiplier(string modelRawValue)
    {
        if (modelRawValue.Contains("pro", StringComparison.OrdinalIgnoreCase)) return 3.0;
        if (modelRawValue.Contains("3.0", StringComparison.Ordinal)) return 1.5;
        return 1.0;
    }

    /// <summary>Record optimistic local minutes before server confirms. Pass model for cost-weighted multiplier.</summary>
    public void AddPendingMinutes(double minutes, string? model = null)
    {
        var multiplier = model is not null ? ModelMinuteMultiplier(model) : 1.0;
        System.Threading.Interlocked.Exchange(ref _pendingLocalMinutes,
            _pendingLocalMinutes + minutes * multiplier);
        CheckUsageThresholds();
    }

    private void CheckUsageThresholds()
    {
        var percent = UsagePercent;
        double[] thresholds = [1.0, 0.9, 0.8];
        foreach (var threshold in thresholds)
        {
            if (percent >= threshold && _lastWarningThreshold < threshold)
            {
                _lastWarningThreshold = threshold;
                AppLogger.Core.Warning($"Usage alert: {(int)(threshold * 100)}% of monthly limit reached");
                EventBus.Shared.PublishUsageWarning(threshold);
                break;
            }
        }
    }

    /// <summary>
    /// Billing currency as the server has it ("USD" or "BDT"), or null before
    /// the first successful refresh.
    /// </summary>
    /// <remarks>
    /// Read-only here. The server derives it from the geo-IP of the request and
    /// stores it on a profile column the client cannot write, which is the same
    /// value checkout prices against.
    /// </remarks>
    public string? ServerCurrency { get; private set; }

    /// <summary>
    /// Whether to show taka prices.
    /// </summary>
    /// <remarks>
    /// This was previously read from <c>TimeZoneInfo.Local</c> and
    /// <c>RegionInfo.CurrentRegion</c> — machine settings the user controls.
    /// Since the BDT Stripe prices are live, changing the Windows region to
    /// Bangladesh was enough to buy Starter for ৳499 instead of $9.99. The
    /// answer comes from the server now.
    ///
    /// Defaults to false before the first refresh: showing the international
    /// price and correcting it is recoverable; showing the local price and
    /// charging the international one is not.
    /// </remarks>
    public bool IsBangladeshi =>
        string.Equals(ServerCurrency, "BDT", StringComparison.OrdinalIgnoreCase);

    // ── Offline Grace Period ────────────────────────────────
    public bool IsUsingCachedData { get; private set; }
    private const string CachedPlansKey = "subscription_cached_plans";
    private const string CachedSubKey = "subscription_cached_sub";
    private const string CachedDateKey = "subscription_cached_date";
    private const double GracePeriodHours = 24;
    private const double MaxGracePeriodHours = 72;

    // ── Init ──────────────────────────────────────────────
    private SubscriptionService() { }

    public void Reset()
    {
        CurrentPlan = null;
        Subscription = null;
        UsageSummary = null;
        CreditStatus = null;
        AllPlans = BuildFallbackPlans();
        CreditPacks = new List<CreditPackRow>();
        PackCreditsAvailable = 0;
        IsLoading = false;
        HasLoadedInitialData = false;
        IsUsingCachedData = false;
        System.Threading.Interlocked.Exchange(ref _pendingLocalMinutes, 0);
        lock (_featureCooldownLock)
        {
            _lastScreenCaptureAtUtc = DateTime.MinValue;
            _lastRegenerationAtUtc = DateTime.MinValue;
            _lastIntentAtUtc = DateTime.MinValue;
        }
    }

    // ── Data Loading ──────────────────────────────────────
    private DateTimeOffset? _lastRefreshStartedAt;

    /// <summary>
    /// Refresh when the last one is older than <paramref name="maxAge"/> — for
    /// triggers that fire often (window activation) but should still see
    /// changes made on the website or another device. macOS parity.
    /// </summary>
    public async Task RefreshIfStaleAsync(TimeSpan maxAge)
    {
        if (!SupabaseService.Shared.IsAuthenticated) return;
        if (_lastRefreshStartedAt is { } last && DateTimeOffset.UtcNow - last < maxAge) return;
        await RefreshAsync();
    }

    public async Task RefreshAsync()
    {
        _lastRefreshStartedAt = DateTimeOffset.UtcNow;
        IsLoading = true;

        try
        {
            // Match macOS: public plan/pack catalogues load even while signed
            // out; only the user subscription, usage, and balance need auth.
            try
            {
                var fetchedPlans = await SupabaseService.Shared.FetchPlansAsync();
                AllPlans = fetchedPlans.Count > 0 ? fetchedPlans : BuildFallbackPlans();
            }
            catch (Exception ex)
            {
                AppLogger.Net.Warning($"Plan catalogue fetch failed; keeping cached/fallback cards: {ex.Message}");
                if (AllPlans.Count == 0) AllPlans = BuildFallbackPlans();
            }

            try
            {
                var fetchedPacks = await SupabaseService.Shared.FetchCreditPacksAsync();
                CreditPacks = fetchedPacks.Count > 0
                    ? fetchedPacks
                    : new List<CreditPackRow>(FallbackCreditPacks);
            }
            catch (Exception ex)
            {
                AppLogger.Net.Warning($"Credit-pack catalogue fetch failed; using fallbacks: {ex.Message}");
                if (CreditPacks.Count == 0)
                    CreditPacks = new List<CreditPackRow>(FallbackCreditPacks);
            }

            if (!SupabaseService.Shared.IsAuthenticated)
            {
                HasLoadedInitialData = true;
                IsLoading = false;
                return;
            }

            // Billing region before anything is priced. A failure leaves the
            // last known value in place rather than guessing from the locale.
            ServerCurrency = await FetchBillingCurrencyAsync() ?? ServerCurrency;
            Subscription = await SupabaseService.Shared.FetchSubscriptionAsync();
            // The server decides the effective plan (payment grace included)
            // and the allowance window (monthly, even on annual billing).
            // Tolerated failure keeps this build working against a database
            // that predates `get_my_credit_status`.
            try
            {
                CreditStatus = await SupabaseService.Shared.FetchCreditStatusAsync();
            }
            catch (Exception ex)
            {
                AppLogger.Net.Warning($"Credit status fetch failed; deriving from raw rows: {ex.Message}");
                CreditStatus = null;
            }
            CurrentPlan = AllPlans.Find(p => p.Id == PlanId);
            // Free accounts only: paid plans are always admitted.
            try
            {
                FreeTierRefusal = PlanId == "free"
                    ? await SupabaseService.Shared.FetchFreeAdmissionRefusalAsync()
                    : null;
            }
            catch (Exception ex)
            {
                AppLogger.Net.Warning($"Free admission check failed; the server still enforces it: {ex.Message}");
                FreeTierRefusal = null;
            }
            UsageSummary = await SupabaseService.Shared.FetchUsageSummaryAsync(
                CreditStatus?.PeriodStart is { Length: > 0 } windowStart ? windowStart : Subscription?.CurrentPeriodStart);
            if (CreditStatus is { } status)
            {
                PackCreditsAvailable = status.PackCredits;
            }
            else
            {
                try
                {
                    PackCreditsAvailable = await SupabaseService.Shared.FetchCreditPackBalanceAsync();
                }
                catch (Exception ex)
                {
                    AppLogger.Net.Warning($"Credit-pack balance fetch failed; keeping last known balance: {ex.Message}");
                }
            }

            // Reset usage warning threshold when billing period changes
            if (UsageSummary?.PeriodStart is { } newPeriod && newPeriod != _lastKnownPeriodStart)
            {
                _lastWarningThreshold = 0;
                _lastKnownPeriodStart = newPeriod;
            }

            // Server data is now authoritative — clear optimistic local estimate
            System.Threading.Interlocked.Exchange(ref _pendingLocalMinutes, 0);
            HasLoadedInitialData = true;
            IsUsingCachedData = false;

            // Persist for offline grace period
            PersistToCache();
        }
        catch (Exception ex)
        {
            AppLogger.Net.Error($"SubscriptionService refresh failed: {ex.Message}");
            if (!RestoreFromCache())
            {
                // No cache available — keep whatever state we have
            }
            HasLoadedInitialData = true;
        }

        IsLoading = false;
    }

    private static string CacheFilePath => Path.Combine(AppConfig.AppDataDirectory, "subscription_cache.json");

    private void PersistToCache()
    {
        try
        {
            Directory.CreateDirectory(AppConfig.AppDataDirectory);
            var cache = new SubscriptionCacheData
            {
                Plans = AllPlans,
                CreditPacks = CreditPacks,
                PackCreditsAvailable = PackCreditsAvailable,
                Subscription = Subscription,
                UsageSummary = UsageSummary,
                CachedAtUnix = DateTimeOffset.UtcNow.ToUnixTimeSeconds()
            };
            var jsonBytes = Encoding.UTF8.GetBytes(JsonSerializer.Serialize(cache));
            var protectedBytes = ProtectedData.Protect(jsonBytes, null, DataProtectionScope.CurrentUser);
            File.WriteAllBytes(CacheFilePath, protectedBytes);
        }
        catch { /* non-critical */ }
    }

    private bool RestoreFromCache()
    {
        try
        {
            if (!File.Exists(CacheFilePath)) return false;
            var protectedBytes = File.ReadAllBytes(CacheFilePath);
            var jsonBytes = ProtectedData.Unprotect(protectedBytes, null, DataProtectionScope.CurrentUser);
            var cache = JsonSerializer.Deserialize<SubscriptionCacheData>(Encoding.UTF8.GetString(jsonBytes));
            if (cache == null) return false;

            var age = DateTimeOffset.UtcNow.ToUnixTimeSeconds() - cache.CachedAtUnix;
            if (age > MaxGracePeriodHours * 3600)
            {
                AppLogger.Net.Warning("Cached subscription data expired — defaulting to free tier");
                return false;
            }

            if (cache.Plans?.Count > 0) AllPlans = cache.Plans;
            if (cache.CreditPacks?.Count > 0) CreditPacks = cache.CreditPacks;
            PackCreditsAvailable = cache.PackCreditsAvailable;
            Subscription = cache.Subscription;
            UsageSummary = cache.UsageSummary;
            CurrentPlan = AllPlans.Find(p => p.Id == PlanId);
            IsUsingCachedData = true;

            if (age > GracePeriodHours * 3600)
                AppLogger.Net.Warning("Cached subscription data is >24h old — features may be inaccurate");

            AppLogger.Net.Info("Using cached subscription data (offline grace period)");
            return true;
        }
        catch { return false; }
    }

    private sealed class SubscriptionCacheData
    {
        public List<PlanRow>? Plans { get; set; }
        public List<CreditPackRow>? CreditPacks { get; set; }
        public double PackCreditsAvailable { get; set; }
        public UserSubscriptionRow? Subscription { get; set; }
        public UsageSummaryRow? UsageSummary { get; set; }
        public long CachedAtUnix { get; set; }
    }

    // ── Checkout ──────────────────────────────────────────
    /// <summary>
    /// Reconciles Stripe's post-checkout state before the billing screen opens.
    /// The deep-link handler calls this after a successful checkout so Windows
    /// does not show the stale pre-payment plan.
    /// </summary>
    public async Task SyncSubscriptionAsync()
    {
        if (!SupabaseService.Shared.IsAuthenticated) return;
        await SupabaseService.Shared.CallEdgeFunctionAsync("sync-subscription", new { });
    }

    public async Task<string> CreateCheckoutUrlAsync(string planId, string? promoCode = null, string billingInterval = "monthly")
    {
        var intentKey = $"plan:{planId}:{billingInterval}:{promoCode?.Trim().ToUpperInvariant() ?? string.Empty}";
        if (!_checkoutRequestIds.TryGetValue(intentKey, out var requestId))
        {
            requestId = Guid.NewGuid().ToString("D");
            _checkoutRequestIds[intentKey] = requestId;
        }
        var body = new Dictionary<string, object>
        {
            // No "currency": the edge function resolves it server-side and
            // ignores anything sent here.
            ["plan_id"] = planId,
            ["billing_interval"] = billingInterval,
            ["success_url"] = "meetingflow://subscription/success",
            ["cancel_url"] = "meetingflow://subscription/cancel",
            ["request_id"] = requestId,
        };
        if (!string.IsNullOrEmpty(promoCode))
            body["promo_code"] = promoCode;

        var result = await SupabaseService.Shared.CallEdgeFunctionAsync("create-checkout", body);
        var url = result.GetProperty("url").GetString() ?? throw new SupabaseException("No checkout URL");
        _checkoutRequestIds.Remove(intentKey);
        return url;
    }

    /// <summary>Creates a one-time checkout for a non-expiring credit pack.</summary>
    public async Task<string> CreateCreditPackCheckoutUrlAsync(string packId)
    {
        if (IsBangladeshi)
            throw new SupabaseException("Local credit-pack payments are coming soon.");

        var intentKey = $"pack:{packId}";
        if (!_checkoutRequestIds.TryGetValue(intentKey, out var requestId))
        {
            requestId = Guid.NewGuid().ToString("D");
            _checkoutRequestIds[intentKey] = requestId;
        }
        var result = await SupabaseService.Shared.CallEdgeFunctionAsync("create-checkout", new Dictionary<string, object>
        {
            ["pack_id"] = packId,
            ["request_id"] = requestId,
            ["success_url"] = "meetingflow://subscription/success",
            ["cancel_url"] = "meetingflow://subscription/cancel",
        });
        var url = result.GetProperty("url").GetString() ?? throw new SupabaseException("No checkout URL");
        _checkoutRequestIds.Remove(intentKey);
        return url;
    }

    public async Task<string> CreatePortalUrlAsync()
    {
        var body = new Dictionary<string, object>
        {
            ["return_url"] = "meetingflow://settings"
        };
        var result = await SupabaseService.Shared.CallEdgeFunctionAsync("create-portal", body);
        return result.GetProperty("url").GetString() ?? throw new SupabaseException("No portal URL");
    }

    // ── Billing Region ────────────────────────────────────
    private sealed class BillingRegionRow
    {
        [JsonPropertyName("currency")] public string? Currency { get; set; }
        [JsonPropertyName("country_code")] public string? CountryCode { get; set; }
    }

    /// <summary>
    /// Read the account's server-recorded billing currency. Returns null when
    /// the row is unreachable, so the caller can keep the last known value.
    /// </summary>
    private static async Task<string?> FetchBillingCurrencyAsync()
    {
        try
        {
            var userId = SupabaseService.Shared.CurrentUser?.Id;
            if (string.IsNullOrEmpty(userId)) return null;

            using var client = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
            var request = new HttpRequestMessage(
                HttpMethod.Get,
                $"{SupabaseService.RestUrl}/profiles?select=currency,country_code&id=eq.{userId}&limit=1");
            request.Headers.Authorization =
                new AuthenticationHeaderValue("Bearer", SupabaseService.Shared.GetAccessToken());
            request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());

            var response = await client.SendAsync(request);
            if (!response.IsSuccessStatusCode)
            {
                AppLogger.Net.Warning($"Billing region fetch failed: HTTP {(int)response.StatusCode}");
                return null;
            }

            var rows = JsonSerializer.Deserialize<List<BillingRegionRow>>(
                await response.Content.ReadAsStringAsync());
            return rows?.Count > 0 ? rows[0].Currency?.ToUpperInvariant() : null;
        }
        catch (Exception ex)
        {
            AppLogger.Net.Warning($"Billing region fetch failed: {ex.Message}");
            return null;
        }
    }

    // ── Promo Code Validation ─────────────────────────────
    public async Task<(bool IsValid, int? DiscountPercent, string? ErrorMessage)> ValidatePromoCodeAsync(string code)
    {
        var userId = SupabaseService.Shared.CurrentUser?.Id ?? "";
        var client = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
        var request = new HttpRequestMessage(HttpMethod.Post,
            $"{SupabaseService.RestUrl}/rpc/validate_promo_code");

        var token = SupabaseService.Shared.GetAccessToken();
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        var currency = IsBangladeshi ? "BDT" : "USD";  // server-derived; see ServerCurrency
        request.Content = new StringContent(
            JsonSerializer.Serialize(new { p_code = code.Trim().ToUpperInvariant(), p_user_id = userId, p_currency = currency }),
            Encoding.UTF8, "application/json");

        var response = await client.SendAsync(request);
        var body = await response.Content.ReadAsStringAsync();
        var results = JsonSerializer.Deserialize<List<PromoResult>>(body);
        var result = results?.Count > 0 ? results[0] : new PromoResult();
        return (result.IsValid, result.DiscountPercent, result.ErrorMessage);
    }

    // ── Price Formatting ──────────────────────────────────
    // Known BDT fallback prices keyed by USD cents (matches macOS fallbackPlans).
    private static readonly Dictionary<int, int> BdtFallbackPrices = new()
    {
        [999] = 49900,    // Starter  → ৳499
        [1499] = 79900,   // Pro      → ৳799
        [1999] = 149900,  // Premium  → ৳1499
    };

    public string FormatPrice(int usdCents, int bdtCents) => FormatPrice(usdCents, bdtCents, IsBangladeshi);

    /// <summary>
    /// Locale-aware price formatting. <paramref name="bangladeshi"/> is normally driven by
    /// <see cref="IsBangladeshi"/>; exposed as a parameter so the BDT branch is unit-testable
    /// without depending on the host machine's region.
    /// </summary>
    public string FormatPrice(int usdCents, int bdtCents, bool bangladeshi)
    {
        if (bangladeshi)
        {
            var actualBdtCents = bdtCents;

            // Fallback logic: if Supabase bdtCents is 0 but it's a paid plan, use local fallback
            if (bdtCents == 0 && usdCents > 0)
            {
                if (BdtFallbackPrices.TryGetValue(usdCents, out var fallback))
                {
                    actualBdtCents = fallback;
                }
                else
                {
                    // Exchange-rate fallback (~120 BDT per USD)
                    actualBdtCents = (int)(usdCents * 1.20);
                }
            }

            var amount = (int)(actualBdtCents / 100.0);
            return $"৳{ToBanglaDigits(amount)}";
        }
        else
        {
            var amount = usdCents / 100.0;
            return $"${amount:F2}";
        }
    }

    /// <summary>Format annual price (per-year total, exact cents matching Stripe — macOS parity).</summary>
    public string FormatAnnualPrice(int usdCents, int bdtCents)
    {
        return FormatPrice(AnnualTotalUsdCents(usdCents), AnnualTotalBdtCents(bdtCents));
    }

    /// <summary>Format effective monthly price when billed annually (annual / 12).</summary>
    public string FormatAnnualMonthlyPrice(int usdCents, int bdtCents)
    {
        return FormatPrice(AnnualTotalUsdCents(usdCents) / 12, AnnualTotalBdtCents(bdtCents) / 12);
    }

    /// <summary>Map monthly USD cents → exact annual total USD cents (matches macOS / Stripe).</summary>
    private static int AnnualTotalUsdCents(int usdCents) => usdCents switch
    {
        999 => 9999,    // Starter: $99.99/yr
        1499 => 14999,  // Pro:     $149.99/yr
        1999 => 19999,  // Premium: $199.99/yr
        _ => (int)(usdCents * 12 * 0.84) // Fallback ~16% off
    };

    /// <summary>Map monthly BDT cents → exact annual total BDT cents (matches macOS / Stripe).</summary>
    private static int AnnualTotalBdtCents(int bdtCents) => bdtCents switch
    {
        49900 => 499900,    // Starter: ৳4,999/yr
        79900 => 799900,    // Pro:     ৳7,999/yr
        149900 => 1499900,  // Premium: ৳14,999/yr
        _ => (int)(bdtCents * 12 * 0.84)
    };

    /// <summary>Render an integer using Bengali (Bangla) digits — matches macOS toBanglaDigits.</summary>
    private static string ToBanglaDigits(int number)
    {
        const string bangla = "০১২৩৪৫৬৭৮৯";
        var s = number.ToString(System.Globalization.CultureInfo.InvariantCulture);
        var sb = new StringBuilder(s.Length);
        foreach (var ch in s)
            sb.Append(ch is >= '0' and <= '9' ? bangla[ch - '0'] : ch);
        return sb.ToString();
    }

    public string ClampModelSelection(string? preferredModel)
    {
        // Match macOS: before the initial plan fetch, preserve the user's stored
        // choice and let the model picker show every known option.
        // A retired Gemini id from an older build is never a valid choice.
        if (string.IsNullOrWhiteSpace(preferredModel) ||
            Array.IndexOf(AppConfig.PlanAnswerModels, preferredModel) < 0)
            preferredModel = AppConfig.PrimaryGeminiModel;
        if (CurrentPlan is null)
            return preferredModel;

        var fallback = AvailableGeminiModels.FirstOrDefault() ?? AppConfig.PrimaryGeminiModel;
        if (string.IsNullOrWhiteSpace(preferredModel))
        {
            return fallback;
        }

        return IsModelAllowed(preferredModel) ? preferredModel : fallback;
    }

    public string EffectiveModel(string? preferredModel) => ClampModelSelection(preferredModel);

    private static int ModelSortKey(string model)
    {
        var index = Array.FindIndex(ModelPreferenceOrder, candidate =>
            string.Equals(candidate, model, StringComparison.Ordinal));
        return index >= 0 ? index : int.MaxValue;
    }

    // ── INotifyPropertyChanged ────────────────────────────
    public event PropertyChangedEventHandler? PropertyChanged;
    private void OnPropertyChanged([CallerMemberName] string? name = null)
    {
        var handler = PropertyChanged;
        if (handler is null) return;

        var args = new PropertyChangedEventArgs(name);

        // Marshal to the UI thread via DispatcherQueue (WinUI 3)
        var dispatcher = _dispatcherQueue ?? DispatcherQueue.GetForCurrentThread();
        if (dispatcher is not null)
        {
            dispatcher.TryEnqueue(() => handler.Invoke(this, args));
        }
        else
        {
            // No dispatcher available (e.g. unit-test context) — invoke directly
            handler.Invoke(this, args);
        }
    }
}

internal class PromoResult
{
    public bool IsValid { get; set; }
    public int? DiscountPercent { get; set; }
    public string? ErrorMessage { get; set; }
}
