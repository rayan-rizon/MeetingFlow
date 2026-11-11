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
    private static readonly string[] ModelPreferenceOrder = [.. AppConfig.SelectableAnswerModels, AppConfig.FallbackGeminiModel];

    private static readonly List<CreditPackRow> FallbackCreditPacks =
    [
        new("boost", "Boost", 250, 250, 499, 0, null, null, 10),
        new("plus", "Plus", 550, 550, 999, 0, null, null, 20),
        new("power", "Power", 1200, 1200, 1999, 0, null, null, 30),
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
    // The server row always wins when one arrives. The rows come from
    // shared/crates/core/src/billing_catalogue.json; BillingConstantsParityTests
    // on macOS fails if these drift from it.

    private static List<PlanRow> BuildFallbackPlans() =>
    [
        new PlanRow(
            Id: "free", Name: "Free",
            PriceUsdCents: 0, PriceBdtCents: 0,
            UsageLimitMinutes: 26, MaxRpm: 10,
            AllowedModels: [.. AppConfig.FreePlanAnswerModels],
            MaxLanguages: 5, MaxHistorySessions: 3, SortOrder: 0,
            StripePriceIdUsd: null, StripePriceIdBdt: null,
            StripePriceIdUsdAnnual: null, StripePriceIdBdtAnnual: null,
            Features: null)
        {
            CreditLimit = 120, CreditLimitBdt = 120,
            VisionTier = "basic", MaxProfiles = 1, AiInsightsEnabled = false, MonthlyCaptureLimit = 5
        },
        new PlanRow(
            Id: "starter", Name: "Starter",
            PriceUsdCents: 999, PriceBdtCents: 0,
            UsageLimitMinutes: 222, MaxRpm: 20,
            AllowedModels: [.. AppConfig.PlanAnswerModels],
            MaxLanguages: 20, MaxHistorySessions: 30, SortOrder: 1,
            StripePriceIdUsd: "price_1T82jO87jcnM05LFzQQPoEb7",
            StripePriceIdBdt: null,
            StripePriceIdUsdAnnual: "price_1TD2H487jcnM05LFP2HFYecK",
            StripePriceIdBdtAnnual: null,
            Features: null)
        {
            CreditLimit = 1_000, CreditLimitBdt = 1_000,
            VisionTier = "basic", MaxProfiles = 3, AiInsightsEnabled = false, MonthlyCaptureLimit = -1
        },
        new PlanRow(
            Id: "pro", Name: "Pro",
            PriceUsdCents: 1_499, PriceBdtCents: 0,
            UsageLimitMinutes: 555, MaxRpm: 40,
            AllowedModels: [.. AppConfig.PlanAnswerModels],
            MaxLanguages: -1, MaxHistorySessions: -1, SortOrder: 2,
            StripePriceIdUsd: "price_1T82jP87jcnM05LFYLuCGIv9",
            StripePriceIdBdt: null,
            StripePriceIdUsdAnnual: "price_1TD2H487jcnM05LFmPQiXmQA",
            StripePriceIdBdtAnnual: null,
            Features: null)
        {
            CreditLimit = 2_500, CreditLimitBdt = 2_500,
            VisionTier = "advanced", MaxProfiles = 10, AiInsightsEnabled = true, MonthlyCaptureLimit = -1
        },
        new PlanRow(
            Id: "unlimited", Name: "Premium",
            PriceUsdCents: 1_999, PriceBdtCents: 0,
            UsageLimitMinutes: 1111, MaxRpm: 60,
            AllowedModels: [.. AppConfig.PremiumPlanAnswerModels],
            MaxLanguages: -1, MaxHistorySessions: -1, SortOrder: 3,
            StripePriceIdUsd: "price_1T82jR87jcnM05LFvwh96Cj8",
            StripePriceIdBdt: null,
            StripePriceIdUsdAnnual: "price_1TD2H587jcnM05LFZjtT6SvH",
            StripePriceIdBdtAnnual: null,
            Features: null)
        {
            CreditLimit = 5_000, CreditLimitBdt = 5_000,
            VisionTier = "advanced", MaxProfiles = -1, AiInsightsEnabled = true, MonthlyCaptureLimit = -1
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
    private long _cachedAtUnix;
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

    /// <summary>
    /// What every surface says while the plan cannot be loaded because the network or
    /// our servers are down. It replaces the out-of-credits upsell, which was wrong:
    /// the user's credits are fine, we just cannot see them. macOS parity.
    /// </summary>
    public const string AccountUnreachableMessage =
        "Can't reach Meeting Flow right now, so answers are paused. Your plan and credits are safe — this retries automatically.";

    private bool _isAccountUnreachable;

    /// <summary>The last refresh failed on the network or our servers and no trusted balance is left.</summary>
    public bool IsAccountUnreachable
    {
        get => _isAccountUnreachable;
        private set
        {
            if (_isAccountUnreachable == value) return;
            _isAccountUnreachable = value;
            OnPropertyChanged();
            OnPropertyChanged(nameof(OutOfCreditsMessage));
            OnPropertyChanged(nameof(IsOutOfCredits));
        }
    }

    /// <summary>
    /// Whether a failed refresh means "we can't reach the account" rather than a
    /// sign-in problem. A rejected session is not an outage; a fresh cached balance
    /// is still trusted; no balance, or one past the grace period, is unreachable.
    /// </summary>
    public static bool RefreshFailureIsUnreachable(Exception error, bool hasUsage, double? cacheAgeSeconds)
    {
        if (SessionTokenPolicy.IsDefinitiveAuthRejection(error)) return false;
        if (!hasUsage) return true;
        return cacheAgeSeconds is { } age && age > GracePeriodHours * 3600;
    }

    /// <summary>Unreachable retry backoff: 5, 10, 20, 40 s, then once a minute.</summary>
    public static TimeSpan UnreachableRetryDelay(int attempt) =>
        TimeSpan.FromSeconds(Math.Min(60, 5 << Math.Clamp(attempt, 0, 4)));

    private CancellationTokenSource? _unreachableRetryCts;
    private int _unreachableRetryAttempt;

    private void ScheduleUnreachableRetry()
    {
        var cts = new CancellationTokenSource();
        var previous = Interlocked.Exchange(ref _unreachableRetryCts, cts);
        previous?.Cancel();
        var delay = UnreachableRetryDelay(_unreachableRetryAttempt++);
        _ = Task.Run(async () =>
        {
            try { await Task.Delay(delay, cts.Token); }
            catch (OperationCanceledException) { return; }
            if (!cts.IsCancellationRequested) await RefreshAsync();
        });
    }

    private void ClearUnreachable()
    {
        Interlocked.Exchange(ref _unreachableRetryCts, null)?.Cancel();
        _unreachableRetryAttempt = 0;
        IsAccountUnreachable = false;
    }

    private AutoTopUpStatus? _autoTopUp;

    /// <summary>
    /// Automatic Credit Boost purchases; null until loaded, or on a server without
    /// the feature, which hides the setting. macOS parity.
    /// </summary>
    public AutoTopUpStatus? AutoTopUp
    {
        get => _autoTopUp;
        private set { _autoTopUp = value; OnPropertyChanged(); }
    }

    /// <summary>Turns automatic Credit Boost purchases on (recording consent) or off.</summary>
    public async Task SetAutoTopUpAsync(bool enabled, string packId) =>
        AutoTopUp = await SupabaseService.Shared.SetAutoTopUpAsync(enabled, packId);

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
                return plan.CreditLimit;
            return 200;
        }
    }
    public string VisionTier => CurrentPlan?.VisionTier ?? "none";
    public bool CanUseVision => !string.Equals(VisionTier, "none", StringComparison.OrdinalIgnoreCase);

    /// <summary>
    /// Share of everything the account can spend that is gone (0–1): the monthly
    /// allowance plus Boost packs, the same pool the web dashboard and macOS count.
    /// Allowance-only showed "98% used" on an account holding thousands of pack credits.
    /// </summary>
    public double UsagePercent => UsageShare(CreditsUsed + PendingLocalCredits, CreditLimit, PackCreditsAvailable);

    public static double UsageShare(double used, int limit, double packCredits)
    {
        if (limit < 0) return 0;
        if (limit == 0) return 1;
        var pack = Math.Max(0, packCredits);
        if (pack <= 0) return Math.Min(1.0, used / limit);
        var remaining = Math.Max(0, limit - used) + pack;
        return Math.Clamp(1 - remaining / (limit + pack), 0, 1);
    }

    public List<string> AllowedModels => CurrentPlan?.AllowedModels ?? [.. AppConfig.PlanAnswerModels];

    /// <summary>
    /// What the model picker offers. On Free the fallback is an internal retry,
    /// not a pick, so the picker shows Luna alone.
    /// </summary>
    public List<string> AvailableGeminiModels
    {
        get
        {
            var all = AllowedModels.Distinct(StringComparer.Ordinal).OrderBy(ModelSortKey).ToList();
            if (!IsFreePlan) return all;
            var picks = all.Where(m => m != AppConfig.FallbackGeminiModel).ToList();
            return picks.Count > 0 ? picks : all;
        }
    }

    /// <summary>Screen captures a month the plan allows; null when it has no cap.</summary>
    public int? MonthlyCaptureLimit => CurrentPlan is { MonthlyCaptureLimit: >= 0 } plan ? plan.MonthlyCaptureLimit : null;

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
            if (IsCachedBalanceExpired)
                return false;
            // The credit-status RPC includes zero usage for new billing
            // periods, where no usage_summaries row exists yet.
            if (CurrentPlan is null || (UsageSummary is null && CreditStatus is null))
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

    public string BillableUnavailableReason => IsAccountUnreachable
        ? AccountUnreachableMessage
        : FreeTierRefusal is { } refusal
        ? FreeTierRefusalMessage(refusal)
        : (IsCachedBalanceExpired || CurrentPlan is null || (CreditStatus is null && UsageSummary is null)
            ? "Credit balance is unavailable. Refresh your subscription, then try again."
            : OutOfCreditsMessage);

    private bool IsCachedBalanceExpired => IsUsingCachedData
        && DateTimeOffset.UtcNow.ToUnixTimeSeconds() - _cachedAtUnix > GracePeriodHours * 3600;

    /// <summary>
    /// A meeting that is already running is not cut off the moment credits hit
    /// zero: the server lets it finish on a small overdraft that the next
    /// credit pack repays. A new meeting cannot start on it.
    /// </summary>
    public bool CanUseMeetingOverdraft =>
        IsLiveMeetingActive && CreditStatus is { MeetingOverdraftRemaining: > 0 };

    public bool IsOutOfCredits => CreditLimit >= 0 && !IsAccountUnreachable && (CreditStatus?.IsExhausted
        ?? (CreditsUsed + PendingLocalCredits >= CreditLimit && PackCreditsAvailable <= 0));

    public DateTimeOffset? CreditsResetAt => CreditStatus?.ResetsAt;
    public bool IsInPaymentGrace => CreditStatus?.InPaymentGrace ?? false;

    /// <summary>The one sentence every surface shows when credits run out. Boost packs are
    /// sold to paid plans only, so Free is pointed at a plan instead. macOS parity.</summary>
    public static string OutOfCreditsMessageFor(DateTimeOffset? resetsAt, bool canBuyPacks = true)
    {
        var message = canBuyPacks
            ? "You're out of credits. Add a Boost pack in Settings › Subscription to keep going instantly, or upgrade your plan"
            : "You're out of credits. Choose a plan in Settings › Subscription to keep going";
        return resetsAt is { } date
            ? $"{message} — your monthly credits refill on {date.ToLocalTime():MMM d, yyyy}."
            : message + ".";
    }

    public string OutOfCreditsMessage => IsAccountUnreachable
        ? AccountUnreachableMessage
        : FreeTierRefusal is { } reason
        ? FreeTierRefusalMessage(reason)
        : OutOfCreditsMessageFor(CreditsResetAt, !IsFreePlan);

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
    private readonly HashSet<Guid> _meteredAiRequests = new();
    public int PendingAIRequests { get { lock (_meteredAiRequests) return _meteredAiRequests.Count; } }
    public Guid BeginMeteredAIRequest() {
        var id = Guid.NewGuid(); lock (_meteredAiRequests) _meteredAiRequests.Add(id);
        EventBus.DispatchUI(() => OnPropertyChanged(nameof(PendingAIRequests))); return id;
    }
    public void FinishMeteredAIRequest(Guid id) {
        lock (_meteredAiRequests) { if (!_meteredAiRequests.Remove(id)) return; }
        EventBus.DispatchUI(() => OnPropertyChanged(nameof(PendingAIRequests)));
        ReconcileAIUsage();
    }

    private CancellationTokenSource? _reconcileCts;

    /// <summary>
    /// Refresh on every terminal path; the server settles provider usage.
    /// A later call replaces a pending one, so back-to-back answers share one
    /// schedule. The second pass catches a settlement that lands after the
    /// first. macOS parity.
    /// </summary>
    public void ReconcileAIUsage() {
        CancellationTokenSource cts;
        lock (_meteredAiRequests) {
            _reconcileCts?.Cancel();
            _reconcileCts = cts = new CancellationTokenSource();
        }
        _ = ReconcileAIUsageAsync(cts.Token);
    }
    private async Task ReconcileAIUsageAsync(CancellationToken token) {
        string? account = SupabaseService.Shared.CurrentUser?.Id;
        try {
            await Task.Delay(2500, token);
            if (account != SupabaseService.Shared.CurrentUser?.Id) return;
            await RefreshUsageAsync();
            await Task.Delay(4000, token);
            if (account != SupabaseService.Shared.CurrentUser?.Id) return;
            await RefreshUsageAsync();
        }
        catch (OperationCanceledException) { }
        catch (Exception ex) { AppLogger.Net.Warning($"AI usage refresh failed: {ex.Message}"); }
    }

    /// <summary>
    /// After an AI request only the balance moves, so only the balance is
    /// re-read: two calls instead of the full refresh's six. Anything else
    /// that changed (plan, payment state, billing window, a pack bought or
    /// auto-topped-up) falls through to the full refresh, as does every case
    /// the full refresh handles specially (first load, cached or unreachable
    /// account, a failed read). macOS parity.
    /// </summary>
    public async Task RefreshUsageAsync() {
        if (!HasLoadedInitialData || IsUsingCachedData || IsAccountUnreachable || IsLoading
            || !SupabaseService.Shared.IsAuthenticated || CreditStatus is not { } previous) {
            await RefreshAsync();
            return;
        }
        try {
            var status = await SupabaseService.Shared.FetchCreditStatusAsync();
            if (status is null || !UsageRefreshSuffices(previous, status)) {
                await RefreshAsync();
                return;
            }
            var usage = await SupabaseService.Shared.FetchUsageSummaryAsync(
                status.PeriodStart is { Length: > 0 } windowStart ? windowStart : Subscription?.CurrentPeriodStart);
            CreditStatus = status;
            UsageSummary = usage;
            PackCreditsAvailable = status.PackCredits;
            System.Threading.Interlocked.Exchange(ref _pendingLocalMinutes, 0);
            PersistToCache();
        }
        catch (Exception) {
            await RefreshAsync();
        }
    }

    /// <summary>
    /// True when the server's view differs from the last one only in what an
    /// AI request spends: credits used, overdraft used, and pack credits going
    /// down. A pack balance that went up is a purchase or an auto top-up,
    /// which also changes the auto top-up counter: full refresh.
    /// </summary>
    internal static bool UsageRefreshSuffices(CreditStatusRow previous, CreditStatusRow current) =>
        current.PlanId == previous.PlanId
        && current.SubscriptionStatus == previous.SubscriptionStatus
        && current.InPaymentGrace == previous.InPaymentGrace
        && current.GraceEndsAt == previous.GraceEndsAt
        && current.PeriodStart == previous.PeriodStart
        && current.ResetsAt == previous.ResetsAt
        && current.CreditLimit == previous.CreditLimit
        && current.OverdraftLimit == previous.OverdraftLimit
        && current.PackCredits <= previous.PackCredits;

    public bool TryBeginScreenCapture() => TryBeginFeature("capture", ref _lastScreenCaptureAtUtc, AppConfig.ScreenCaptureCooldowns);
    public bool TryBeginRegeneration() => TryBeginFeature("regeneration", ref _lastRegenerationAtUtc, AppConfig.RegenerationCooldowns);
    public bool TryBeginIntentClassification() => TryBeginFeature("intentBubble", ref _lastIntentAtUtc, AppConfig.IntentCooldowns);

    public bool TryBeginAlternatives() => TryBeginAction("alternatives", DateTimeOffset.UtcNow);

    /// <summary>
    /// A capture follow-up or solution (a text request built from an earlier
    /// reading): hourly cap only, no cooldown — each one is a distinct action.
    /// </summary>
    public bool TryBeginCaptureTextRequest() => TryBeginAction("regeneration", DateTimeOffset.UtcNow);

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
    /// Always false: Bangladesh (BDT) pricing and local payment were retired on
    /// 2026-09-27, and every price is global USD. Kept so existing UI gates
    /// resolve to the USD path without touching each call site.
    /// </summary>
    public bool IsBangladeshi => false;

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
        lock (_meteredAiRequests) _meteredAiRequests.Clear();
        LiveMeetingNotesService.Shared.Reset();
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
        AutoTopUp = null;
        ClearUnreachable();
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
                ClearUnreachable();
                HasLoadedInitialData = true;
                IsLoading = false;
                return;
            }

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
            // A failed read keeps the last known setting: a blip must not make the
            // row vanish. Only a server without the feature leaves it null.
            try
            {
                AutoTopUp = await SupabaseService.Shared.FetchAutoTopUpAsync();
            }
            catch (Exception ex)
            {
                AppLogger.Net.Warning($"Auto top-up status unavailable: {ex.Message}");
            }
            UsageSummary = await SupabaseService.Shared.FetchUsageSummaryAsync(
                CreditStatus?.PeriodStart is { Length: > 0 } windowStart ? windowStart : Subscription?.CurrentPeriodStart);
            AppLogger.Net.Info($"Subscription readiness: plan={PlanId}, creditStatus={CreditStatus is not null}, usageSummary={UsageSummary is not null}");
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
            ClearUnreachable();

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

            // A network or server failure with no trusted balance is our outage,
            // not the user's plan: say so instead of "out of credits", and keep
            // retrying until the account loads (macOS parity).
            double? cacheAge = IsUsingCachedData
                ? DateTimeOffset.UtcNow.ToUnixTimeSeconds() - _cachedAtUnix
                : null;
            bool unreachable = RefreshFailureIsUnreachable(
                ex, hasUsage: UsageSummary is not null || CreditStatus is not null, cacheAge);
            IsAccountUnreachable = unreachable;
            if (unreachable) ScheduleUnreachableRetry();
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
                CreditStatus = CreditStatus,
                CachedAtUnix = DateTimeOffset.UtcNow.ToUnixTimeSeconds(),
                UserId = SupabaseService.Shared.CurrentUser?.Id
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
            // Another account's plan must never stand in for this one's (macOS cachedUserKey).
            if (cache.UserId is null || cache.UserId != SupabaseService.Shared.CurrentUser?.Id) return false;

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
            CreditStatus = cache.CreditStatus;
            _cachedAtUnix = cache.CachedAtUnix;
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
        public CreditStatusRow? CreditStatus { get; set; }
        public long CachedAtUnix { get; set; }
        /// <summary>Whose subscription this cache holds.</summary>
        public string? UserId { get; set; }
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
        var quotedPlan = AllPlans.FirstOrDefault(plan => plan.Id == planId);
        if (quotedPlan is not null)
            body["expected_price_usd_cents"] = billingInterval == "annual" ? quotedPlan.AnnualPriceUsdCents : quotedPlan.PriceUsdCents;
        if (!string.IsNullOrEmpty(promoCode))
            body["promo_code"] = promoCode;

        var result = await SupabaseService.Shared.CallEdgeFunctionAsync("create-checkout", body);
        var url = result.GetProperty("url").GetString() ?? throw new SupabaseException("No checkout URL");
        _checkoutRequestIds.Remove(intentKey);
        return url;
    }

    /// <summary>Creates a one-time checkout for a 30-day Credit Boost pack.</summary>
    public async Task<string> CreateCreditPackCheckoutUrlAsync(string packId)
    {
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
            ["success_url"] = "meetingflow://subscription/success?purchase=pack",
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


    // ── Promo Code Validation ─────────────────────────────
    public async Task<(bool IsValid, int? DiscountPercent, string? ErrorMessage)> ValidatePromoCodeAsync(string code)
    {
        var userId = SupabaseService.Shared.CurrentUser?.Id ?? "";
        var client = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
        var request = new HttpRequestMessage(HttpMethod.Post,
            $"{SupabaseService.RestUrl}/rpc/validate_signup_promo");

        var token = SupabaseService.Shared.GetAccessToken();
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        request.Content = new StringContent(
            JsonSerializer.Serialize(new { p_code = code.Trim().ToUpperInvariant(), p_user_id = userId, p_plan_id = (string?)null }),
            Encoding.UTF8, "application/json");

        var response = await client.SendAsync(request);
        var body = await response.Content.ReadAsStringAsync();
        if (response.StatusCode is System.Net.HttpStatusCode.Unauthorized or System.Net.HttpStatusCode.Forbidden)
            throw new UserFacingException("Sign in again to check this promo code.");
        response.EnsureSuccessStatusCode();
        var results = JsonSerializer.Deserialize<List<PromoResult>>(body);
        var result = results?.Count > 0 ? results[0] : new PromoResult();
        return (result.IsValid, result.DiscountPercent, result.ErrorMessage);
    }

    // ── Price Formatting ──────────────────────────────────
    // Global USD only (BDT retired 2026-09-27). The BDT parameters are kept so
    // existing call sites compile; they are ignored.

    public string FormatPrice(int usdCents) => $"${usdCents / 100.0:F2}";

    public string FormatPrice(int usdCents, int bdtCents) => FormatPrice(usdCents);

    public string FormatPrice(int usdCents, int bdtCents, bool bangladeshi) => FormatPrice(usdCents);

    /// <summary>Format annual price (per-year total, exact cents matching Stripe — macOS parity).</summary>
    public string FormatAnnualPrice(int usdCents, int bdtCents = 0, int? annualUsdCents = null)
        => FormatPrice(annualUsdCents ?? AnnualTotalUsdCents(usdCents));

    /// <summary>Format effective monthly price when billed annually (annual / 12).</summary>
    public string FormatAnnualMonthlyPrice(int usdCents, int bdtCents = 0, int? annualUsdCents = null)
        => FormatPrice((annualUsdCents ?? AnnualTotalUsdCents(usdCents)) / 12);

    /// <summary>Map monthly USD cents → exact annual total USD cents (matches macOS / Stripe).</summary>
    private static int AnnualTotalUsdCents(int usdCents) => usdCents switch
    {
        999 => 9999,    // Starter: $99.99/yr
        1499 => 14999,  // Pro:     $149.99/yr
        1999 => 19999,  // Premium: $199.99/yr
        _ => (int)(usdCents * 12 * 0.84) // Fallback ~16% off
    };

    public string ClampModelSelection(string? preferredModel)
    {
        // Match macOS: before the initial plan fetch, preserve the user's stored
        // choice and let the model picker show every known option.
        // A retired Gemini id from an older build is never a valid choice.
        if (string.IsNullOrWhiteSpace(preferredModel) ||
            Array.IndexOf(AppConfig.PremiumPlanAnswerModels, preferredModel) < 0)
            preferredModel = AppConfig.PrimaryGeminiModel;
        if (CurrentPlan is null)
            return preferredModel;

        var fallback = AvailableGeminiModels.FirstOrDefault() ?? AppConfig.PrimaryGeminiModel;
        if (string.IsNullOrWhiteSpace(preferredModel))
        {
            return fallback;
        }

        return IsModelAllowed(preferredModel) && AvailableGeminiModels.Contains(preferredModel) ? preferredModel : fallback;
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
