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
    private static readonly string[] ModelPreferenceOrder =
    [
        "deepseek/deepseek-v4-flash-0731",
        "gemini-2.5-flash",
        "gemini-2.5-pro",
        "gemini-2.5-flash-lite"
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

    // ── State ─────────────────────────────────────────────
    private PlanRow? _currentPlan;
    private UserSubscriptionRow? _subscription;
    private UsageSummaryRow? _usageSummary;
    private List<PlanRow> _allPlans = new();
    private bool _isLoading;
    private bool _hasLoadedInitialData;
    private double _pendingLocalMinutes;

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

    public List<PlanRow> AllPlans
    {
        get => _allPlans;
        private set { _allPlans = value; OnPropertyChanged(); }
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

    // ── Computed ──────────────────────────────────────────
    public string PlanId => Subscription?.PlanId ?? "free";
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

    public double UsagePercent
    {
        get
        {
            if (MinutesLimit <= 0) return 0;
            return Math.Min(1.0, MinutesUsed / MinutesLimit);
        }
    }

    public List<string> AllowedModels => CurrentPlan?.AllowedModels ?? new List<string> { "gemini-2.5-flash-lite" };

    public List<string> AvailableGeminiModels => AllowedModels
        .Distinct(StringComparer.Ordinal)
        .OrderBy(ModelSortKey)
        .ToList();

    public bool IsModelAllowed(string modelRawValue) => AllowedModels.Contains(modelRawValue);

    public int MaxRPM => CurrentPlan?.MaxRpm ?? 8;

    public bool CanStartBillableRequest
    {
        get
        {
            if (CurrentPlan is null || UsageSummary is null)
            {
                return false;
            }

            if (CurrentPlan.UsageLimitMinutes < 0)
            {
                return true;
            }

            return (UsageSummary.TotalMinutes + _pendingLocalMinutes) < CurrentPlan.UsageLimitMinutes;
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
        AllPlans = new List<PlanRow>();
        IsLoading = false;
        HasLoadedInitialData = false;
        IsUsingCachedData = false;
        System.Threading.Interlocked.Exchange(ref _pendingLocalMinutes, 0);
    }

    // ── Data Loading ──────────────────────────────────────
    public async Task RefreshAsync()
    {
        if (!SupabaseService.Shared.IsAuthenticated) return;
        IsLoading = true;

        try
        {
            AllPlans = await SupabaseService.Shared.FetchPlansAsync();
            // Billing region before anything is priced. A failure leaves the
            // last known value in place rather than guessing from the locale.
            ServerCurrency = await FetchBillingCurrencyAsync() ?? ServerCurrency;
            Subscription = await SupabaseService.Shared.FetchSubscriptionAsync();
            CurrentPlan = AllPlans.Find(p => p.Id == PlanId);
            UsageSummary = await SupabaseService.Shared.FetchUsageSummaryAsync(Subscription?.CurrentPeriodStart);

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
        public UserSubscriptionRow? Subscription { get; set; }
        public UsageSummaryRow? UsageSummary { get; set; }
        public long CachedAtUnix { get; set; }
    }

    // ── Checkout ──────────────────────────────────────────
    public async Task<string> CreateCheckoutUrlAsync(string planId, string? promoCode = null, string billingInterval = "monthly")
    {
        var body = new Dictionary<string, object>
        {
            // No "currency": the edge function resolves it server-side and
            // ignores anything sent here.
            ["plan_id"] = planId,
            ["billing_interval"] = billingInterval,
            ["success_url"] = "meetingflow://subscription/success",
            ["cancel_url"] = "meetingflow://subscription/cancel",
        };
        if (!string.IsNullOrEmpty(promoCode))
            body["promo_code"] = promoCode;

        var result = await SupabaseService.Shared.CallEdgeFunctionAsync("create-checkout", body);
        return result.GetProperty("url").GetString() ?? throw new SupabaseException("No checkout URL");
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
        var fallback = AvailableGeminiModels.FirstOrDefault() ?? "gemini-2.5-flash-lite";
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
