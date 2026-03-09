using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Globalization;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Runtime.CompilerServices;
using System.Text;
using System.Text.Json;
using System.Threading.Tasks;
using System.Linq;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Manages subscription state, plan checking, model access, and checkout flows.
/// Windows equivalent of SubscriptionService.swift (macOS).
/// </summary>
public sealed class SubscriptionService : INotifyPropertyChanged
{
    // ── Singleton ─────────────────────────────────────────
    public static readonly SubscriptionService Shared = new();
    private static readonly string[] ModelPreferenceOrder =
    [
        "gemini-2.5-flash",
        "gemini-2.5-pro",
        "gemini-2.0-flash",
        "gemini-2.5-flash-lite",
        "gemini-3.0-flash",
        "gemini-3.0-pro"
    ];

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

    /// <summary>Record optimistic local minutes before server confirms (e.g., STT audio duration).</summary>
    public void AddPendingMinutes(double minutes)
    {
        System.Threading.Interlocked.Exchange(ref _pendingLocalMinutes,
            _pendingLocalMinutes + minutes);
    }

    /// <summary>
    /// Detect if the system locale is Bangladeshi for BDT pricing.
    /// </summary>
    public bool IsBangladeshi
    {
        get
        {
            var region = RegionInfo.CurrentRegion;
            return region.TwoLetterISORegionName == "BD";
        }
    }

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
            Subscription = await SupabaseService.Shared.FetchSubscriptionAsync();
            CurrentPlan = AllPlans.Find(p => p.Id == PlanId);
            UsageSummary = await SupabaseService.Shared.FetchUsageSummaryAsync();

            // Server data is now authoritative — clear optimistic local estimate
            System.Threading.Interlocked.Exchange(ref _pendingLocalMinutes, 0);
            HasLoadedInitialData = true;
        }
        catch (Exception ex)
        {
            AppLogger.Net.Error($"SubscriptionService refresh failed: {ex.Message}");
            HasLoadedInitialData = true;
        }

        IsLoading = false;
    }

    // ── Checkout ──────────────────────────────────────────
    public async Task<string> CreateCheckoutUrlAsync(string planId, string? promoCode = null)
    {
        var body = new Dictionary<string, object>
        {
            ["plan_id"] = planId,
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

    // ── Promo Code Validation ─────────────────────────────
    public async Task<(bool IsValid, int? DiscountPercent, string? ErrorMessage)> ValidatePromoCodeAsync(string code)
    {
        var userId = SupabaseService.Shared.CurrentUser?.Id ?? "";
        var client = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
        var request = new HttpRequestMessage(HttpMethod.Post,
            $"https://rapewbvtyyscdjrmpqxc.supabase.co/rest/v1/rpc/validate_promo_code");

        var token = SupabaseService.Shared.GetAccessToken();
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        request.Content = new StringContent(
            JsonSerializer.Serialize(new { p_code = code.Trim().ToUpperInvariant(), p_user_id = userId }),
            Encoding.UTF8, "application/json");

        var response = await client.SendAsync(request);
        var body = await response.Content.ReadAsStringAsync();
        var results = JsonSerializer.Deserialize<List<PromoResult>>(body);
        var result = results?.Count > 0 ? results[0] : new PromoResult();
        return (result.IsValid, result.DiscountPercent, result.ErrorMessage);
    }

    // ── Price Formatting ──────────────────────────────────
    public string FormatPrice(int usdCents, int bdtCents)
    {
        if (IsBangladeshi)
        {
            var amount = bdtCents / 100.0;
            return $"৳{(int)amount}";
        }
        else
        {
            var amount = usdCents / 100.0;
            return $"${amount:F2}";
        }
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
        => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}

internal class PromoResult
{
    public bool IsValid { get; set; }
    public int? DiscountPercent { get; set; }
    public string? ErrorMessage { get; set; }
}
