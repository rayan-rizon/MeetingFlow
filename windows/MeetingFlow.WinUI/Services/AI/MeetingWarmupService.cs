using System;
using System.ComponentModel;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Runtime.CompilerServices;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Gets the AI path ready the moment a meeting starts (macOS <c>MeetingWarmupService</c>).
///
/// The first answer of a meeting used to pay for everything at once: the
/// server's account checks, a cold provider connection and an uncached system
/// instruction. Starting a meeting now runs the server's admission checks and
/// primes the model's prompt cache in the background. An account problem
/// (no credits, unverified email, profile limit) surfaces when the meeting
/// starts instead of as a failed first answer, and a low balance is announced
/// before live transcription silently falls back to the slower on-device lane.
/// </summary>
public sealed class MeetingWarmupService : INotifyPropertyChanged
{
    public static readonly MeetingWarmupService Shared = new();

    public enum WarmupState { Idle, Checking, Ready, Failed }

    /// <summary>
    /// Live transcription reserves about two minutes of credit per connection
    /// (11.5 for Nova-3, 15.6 for Flux). Below that the relay refuses the socket.
    /// </summary>
    public const double LowCreditThreshold = 16;

    private static readonly TimeSpan RequestTimeout = TimeSpan.FromSeconds(12);
    private static readonly TimeSpan ReadyLinger = TimeSpan.FromSeconds(4);

    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(15) };
    private CancellationTokenSource? _cts;
    private WarmupState _state = WarmupState.Idle;
    private string? _failureMessage;

    private MeetingWarmupService() { }

    public event PropertyChangedEventHandler? PropertyChanged;

    public WarmupState State
    {
        get => _state;
        private set { if (_state != value) { _state = value; Raise(); Raise(nameof(IsReady)); } }
    }

    public bool IsReady => _state == WarmupState.Ready;

    /// <summary>The account problem the server reported, when <see cref="State"/> is Failed.</summary>
    public string? FailureMessage
    {
        get => _failureMessage;
        private set { if (_failureMessage != value) { _failureMessage = value; Raise(); } }
    }

    /// <summary>Re-run after a failure the user may have fixed (for example, credits).</summary>
    public void Retry(Func<string> systemInstruction) => Start(systemInstruction);

    public void Start(Func<string> systemInstruction)
    {
        CancellationTokenSource cts;
        lock (this)
        {
            _cts?.Cancel();
            _cts?.Dispose();
            _cts = new CancellationTokenSource();
            cts = _cts;
        }

        State = WarmupState.Checking;
        FailureMessage = null;
        string instruction;
        try { instruction = systemInstruction(); }
        catch (Exception ex)
        {
            AppLogger.AI.Warning($"Meeting warm-up skipped: {ex.Message}");
            State = WarmupState.Idle;
            return;
        }

        _ = RunAsync(instruction, cts);
    }

    public void Reset()
    {
        lock (this)
        {
            _cts?.Cancel();
            _cts?.Dispose();
            _cts = null;
        }
        State = WarmupState.Idle;
        FailureMessage = null;
    }

    private async Task RunAsync(string systemInstruction, CancellationTokenSource cts)
    {
        try
        {
            WarmupResult result = await WarmUpAsync(systemInstruction, cts.Token);
            if (cts.IsCancellationRequested) return;

            State = WarmupState.Ready;
            if (LowCreditWarning(result.CreditsUsed, result.CreditsLimit, result.PackCredits) is { } warning)
            {
                EventBus.Shared.PublishWarning(new WarningEvent("AI", warning));
            }

            AppLogger.AI.Info($"Meeting warm-up ready — model primed={result.ModelReady} in {result.ModelMilliseconds?.ToString() ?? "-1"}ms");

            // "AI ready" is good news worth a moment, not a permanent fixture.
            await Task.Delay(ReadyLinger, cts.Token);
            if (!cts.IsCancellationRequested) State = WarmupState.Idle;
        }
        catch (OperationCanceledException)
        {
            // Superseded by a retry or the end of the meeting. A request that timed
            // out is not: it must not leave "Preparing AI…" on screen.
            if (!cts.IsCancellationRequested) StandDown("the request timed out");
        }
        catch (UserFacingException ex)
        {
            if (cts.IsCancellationRequested) return;
            FailureMessage = ex.Message;
            State = WarmupState.Failed;
            AppLogger.AI.Error($"Meeting warm-up failed: {ex.Message}");
            EventBus.Shared.PublishWarning(new WarningEvent("AI", ex.Message));
        }
        catch (Exception ex)
        {
            if (!cts.IsCancellationRequested) StandDown(ex.Message);
        }
    }

    /// <summary>
    /// The warm-up only primes a cache; the meeting works without it. A slow or
    /// dropped request is not the user's problem, so stand down quietly and let the
    /// first answer pay for it instead of flagging a healthy meeting as broken.
    /// </summary>
    private void StandDown(string reason)
    {
        FailureMessage = null;
        State = WarmupState.Idle;
        AppLogger.AI.Warning($"Meeting warm-up skipped: {reason}");
    }

    internal readonly record struct WarmupResult(
        bool ModelReady,
        int? ModelMilliseconds,
        double? CreditsUsed,
        double? CreditsLimit,
        double PackCredits);

    /// <summary>
    /// Runs every server admission check and primes the model's prompt cache with
    /// this meeting's system instruction. Throws with the same user-facing message
    /// an answer would produce. Not billed to the user.
    /// </summary>
    private async Task<WarmupResult> WarmUpAsync(string systemInstruction, CancellationToken cancellationToken)
    {
        string token = await SupabaseService.Shared.GetAccessTokenAsync(false);
        using var request = new HttpRequestMessage(HttpMethod.Post, SupabaseService.ProxyUrl);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        request.Headers.Add("x-request-type", "openrouter_warmup");
        request.Headers.Add("x-model", AppConfig.PrimaryGeminiModel);
        request.Headers.Add("x-requested-model", AppConfig.PrimaryGeminiModel);
        request.Headers.Add("x-request-priority", "background");
        request.Headers.Add(DeviceIdentity.HeaderName, DeviceIdentity.Identifier);
        if (ProxyProfileIdentifier.Current() is { } profileId) request.Headers.Add("x-profile-id", profileId);

        request.Content = new StringContent(
            JsonSerializer.Serialize(new
            {
                prompt = string.Empty,
                temperature = 0,
                max_output_tokens = 1,
                system_instruction = systemInstruction,
            }),
            Encoding.UTF8,
            "application/json");

        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(RequestTimeout);

        using var response = await _http.SendAsync(request, timeout.Token);
        string body = await response.Content.ReadAsStringAsync(timeout.Token);
        if (!response.IsSuccessStatusCode)
        {
            // Sign-in, verification, plan and credits are the user's to fix and are
            // shown. Overload, pacing and server hiccups fix themselves and are not.
            if ((int)response.StatusCode is 401 or 403 or 426 || ((int)response.StatusCode == 429 && WindowsResponseManager.IsCreditsExhausted(body)))
            {
                throw new UserFacingException(ErrorMessageFor((int)response.StatusCode, body));
            }

            throw new HttpRequestException($"HTTP {(int)response.StatusCode}");
        }

        return Parse(body);
    }

    internal static WarmupResult Parse(string body)
    {
        try
        {
            using var doc = JsonDocument.Parse(body);
            var root = doc.RootElement;
            return new WarmupResult(
                root.TryGetProperty("model_ready", out var ready) && ready.ValueKind == JsonValueKind.True,
                root.TryGetProperty("model_ms", out var ms) && ms.ValueKind == JsonValueKind.Number ? (int?)ms.GetInt32() : null,
                Number(root, "credits_used"),
                Number(root, "credits_limit"),
                Number(root, "pack_credits") ?? 0);
        }
        catch (JsonException)
        {
            return new WarmupResult(false, null, null, null, 0);
        }
    }

    private static double? Number(JsonElement root, string name) =>
        root.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.Number ? value.GetDouble() : null;

    private static string ErrorMessageFor(int status, string body)
    {
        if (status == 429 && WindowsResponseManager.IsCreditsExhausted(body))
        {
            return SubscriptionService.Shared.OutOfCreditsMessage;
        }

        if (status is 403 or 426)
        {
            var refusal = WindowsResponseManager.ParseProxyRefusal(body);
            return (refusal.Suspended ? refusal.Message ?? WindowsResponseManager.SuspendedMessage : refusal.VerificationRequired ? "Confirm your email address, then sign in again to use AI features." : refusal.IsFreeTierRefusal ? "Choose a paid plan in Subscription to use this AI feature." : status == 426
                ? "Update Meeting Flow to keep using AI features."
                : "This feature isn't available on your plan.");
        }

        if (status == 401) return "Session expired. Please sign in again.";
        if (status == 429) return "AI is busy right now. Try again in a moment.";
        return "AI is not ready right now.";
    }

    /// <summary>Port of <c>MeetingWarmupService.lowCreditWarning</c>.</summary>
    public static string? LowCreditWarning(double? used, double? limit, double packCredits = 0)
    {
        if (used is not { } spent || limit is not { } cap || cap <= 0) return null;
        double remaining = Math.Max(0, cap - spent) + Math.Max(0, packCredits);
        if (remaining >= LowCreditThreshold) return null;
        string shown = remaining < 10
            ? remaining.ToString("0.0", System.Globalization.CultureInfo.InvariantCulture)
            : ((int)remaining).ToString(System.Globalization.CultureInfo.InvariantCulture);
        return $"Only {shown} credits left — not enough to keep live transcription running. Upgrade to continue.";
    }

    private void Raise([CallerMemberName] string? name = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}
