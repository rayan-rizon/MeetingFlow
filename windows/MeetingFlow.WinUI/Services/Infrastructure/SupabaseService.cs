using System;
using System.Collections.Generic;
using System.Globalization;
using System.ComponentModel;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Runtime.CompilerServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Threading;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Centralized Supabase authentication and API client for Windows.
/// Windows equivalent of SupabaseService.swift (macOS).
/// Handles sign-in, sign-up, Google/Apple OAuth, session management,
/// and authenticated requests to Edge Functions.
/// </summary>
public sealed class SupabaseService : INotifyPropertyChanged
{
    // ── Singleton ─────────────────────────────────────────
    public static readonly SupabaseService Shared = new();

    // ── Configuration ─────────────────────────────────────
    private const string ProjectURL = "https://rapewbvtyyscdjrmpqxc.supabase.co";
    private const string AnonKey = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InJhcGV3YnZ0eXlzY2Rqcm1wcXhjIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NzI4MDc0ODcsImV4cCI6MjA4ODM4MzQ4N30.Xgzchz_WJf7Wen6HSvtIutkgjx3uCMmNc_IRsNphsyY";
    private const string RedirectURL = "meetingflow://auth/callback";

    /// <summary>Canonical proxy endpoint for AI requests (Gemini, OpenAI STT).</summary>
    /// <summary>Region of the project database (Singapore).</summary>
    public const string DatabaseRegion = "ap-southeast-1";
    /// <summary>
    /// Pinned to the database's region: run nearest the user, every admission
    /// check crossed regions (~250-400ms each, ~1s before the model started).
    /// Mirrors SupabaseService.proxyURL on macOS.
    /// </summary>
    public const string HealthProbeUrl = ProjectURL + "/auth/v1/health";
    public const string ProxyUrl = ProjectURL + "/functions/v1/ai-proxy?forceFunctionRegion=" + DatabaseRegion;
    /// <summary>Authenticated, metered WebSocket relay for Deepgram Flux.</summary>
    public const string FluxRelayUrl = ProjectURL + "/functions/v1/flux-relay";
    /// <summary>Canonical REST API base URL for direct Supabase table/RPC queries.</summary>
    public const string RestUrl = ProjectURL + "/rest/v1";

    private const string AccessTokenKey = "SupabaseAccessToken";
    private const string RefreshTokenKey = "SupabaseRefreshToken";

    // ── State ─────────────────────────────────────────────
    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(30) };
    private string? _accessToken;
    private string? _refreshToken;
    private bool _isAuthenticated;
    private bool _isLoading = true;
    private SupabaseUser? _currentUser;
    private readonly object _oauthLock = new();
    private OAuthAttempt? _pendingOAuth;
    private GoogleOAuthLoopback? _googleBrowserHandoff;
    private readonly object _restoreLock = new();
    private Task? _restoreTask;

    public bool IsAuthenticated
    {
        get => _isAuthenticated;
        private set
        {
            if (_isAuthenticated == value) return;
            _isAuthenticated = value;
            OnPropertyChanged();
            _softwareActivityCancellation?.Cancel();
            _softwareActivityCancellation?.Dispose();
            _softwareActivityCancellation = null;
            // Exclude debug builds and policy/integration test host assemblies.
#if !DEBUG
            if (value && System.Reflection.Assembly.GetEntryAssembly()?.GetName().Name == "MeetingFlow.WinUI")
            {
                _softwareActivityCancellation = new CancellationTokenSource();
                _ = RunSoftwareActivityAsync(_softwareActivityCancellation.Token);
            }
#endif
        }
    }

    public bool IsLoading
    {
        get => _isLoading;
        private set { _isLoading = value; OnPropertyChanged(); }
    }

    public SupabaseUser? CurrentUser
    {
        get => _currentUser;
        private set { _currentUser = value; OnPropertyChanged(); }
    }

    // ── Init ──────────────────────────────────────────────
    private SupabaseService()
    {
        _accessToken = CredentialService.Read(AccessTokenKey);
        _refreshToken = CredentialService.Read(RefreshTokenKey);
    }

    // ── Auth: Email/Password Sign Up ──────────────────────
    public async Task<SupabaseUser> SignUpAsync(string email, string password, string fullName)
    {
        var body = new { email, password, data = new { full_name = fullName } };
        var result = await PostAsync<AuthResponse>("/auth/v1/signup", body, authenticated: false);

        if (result.AccessToken is not null)
        {
            SetSession(result.AccessToken, result.RefreshToken);
        }

        var user = result.ToUser();
        CurrentUser = user;
        IsAuthenticated = result.AccessToken is not null;
        return user;
    }

    // ── Auth: Email/Password Sign In ──────────────────────
    public async Task<SupabaseUser> SignInAsync(string email, string password)
    {
        var body = new { email, password };
        var result = await PostAsync<AuthResponse>("/auth/v1/token?grant_type=password", body, authenticated: false);

        if (result.AccessToken is null)
            throw new SupabaseException("No session returned");

        SetSession(result.AccessToken, result.RefreshToken);
        var user = result.ToUser();
        CurrentUser = user;
        IsAuthenticated = true;
        return user;
    }

    // ── Auth: OAuth ───────────────────────────────────────
    internal event Action? GoogleSignInCompleted;

    public Task SignInWithGoogleAsync() => SignInWithOAuthAsync("google");
    public Task SignInWithAppleAsync() => SignInWithOAuthAsync("apple");

    internal void AcknowledgeGoogleBrowserHandoff() =>
        Volatile.Read(ref _googleBrowserHandoff)?.AcknowledgeAppOpened();

    private async Task SignInWithOAuthAsync(string provider)
    {
        var attempt = new OAuthAttempt();
        using var loopback = provider == "google" ? new GoogleOAuthLoopback(attempt.Nonce) : null;
        attempt.LoopbackRedirect = loopback?.RedirectUri;
        lock (_oauthLock)
        {
            // Starting again supersedes whatever was in flight, rather than being refused.
            //
            // This used to throw "Google sign-in is already in progress" whenever an attempt was
            // still pending — and an attempt stays pending for five minutes if the user simply
            // closes the browser tab without finishing. The button was then dead for five
            // minutes with an error that suggested the app was already doing something, which is
            // exactly the state anyone retrying a failed sign-in lands in.
            if (_pendingOAuth is { Completion.Task.IsCompleted: false } superseded)
            {
                superseded.Completion.TrySetException(
                    new SupabaseException("Sign-in was restarted."));
            }

            _pendingOAuth = attempt;
        }

        try
        {
            var authURL = BuildOAuthUrl(provider, CreateOAuthChallenge(attempt.Verifier), attempt.LoopbackRedirect);
            AppLogger.Auth.Info($"Starting {provider} OAuth with PKCE.");
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo
            {
                FileName = authURL,
                UseShellExecute = true
            });

            if (loopback is null)
                await attempt.Completion.Task.WaitAsync(TimeSpan.FromMinutes(5));
            else
                await CompleteGoogleOAuthInBrowserAsync(attempt, loopback);
        }
        catch
        {
            ClearPendingOAuth(attempt);
            throw;
        }
    }

    private async Task CompleteGoogleOAuthInBrowserAsync(OAuthAttempt attempt, GoogleOAuthLoopback loopback)
    {
        var receive = loopback.ReceiveAsync();
        var completion = attempt.Completion.Task;
        var ready = await Task.WhenAny(receive, completion).WaitAsync(TimeSpan.FromMinutes(5));
        if (ready == receive && await receive is { } context)
        {
            try
            {
                await HandleOAuthCallbackAsync(context.Request.Url!.AbsoluteUri);
            }
            catch (Exception exception)
            {
                FailPendingOAuth(attempt, exception);
            }

            await SendGoogleBrowserResultAsync(loopback, context.Response, completion.IsCompletedSuccessfully);
        }

        await completion;
    }

    private async Task SendGoogleBrowserResultAsync(
        GoogleOAuthLoopback loopback, System.Net.HttpListenerResponse response, bool success)
    {
        if (success)
        {
            Volatile.Write(ref _googleBrowserHandoff, loopback);
            GoogleSignInCompleted?.Invoke();
        }

        try
        {
            await GoogleOAuthLoopback.RespondAsync(response, success);
            if (success) await loopback.WaitForBrowserCleanupAsync();
        }
        catch (Exception exception) when (exception is System.Net.HttpListenerException or System.IO.IOException)
        {
            AppLogger.Auth.Info("The browser disconnected before receiving the OAuth result.");
        }
        finally
        {
            if (success) Interlocked.CompareExchange(ref _googleBrowserHandoff, null, loopback);
        }
    }

    internal static string BuildOAuthUrl(string provider, string codeChallenge, Uri? loopbackRedirect = null)
    {
        if (provider is not ("google" or "apple"))
            throw new ArgumentException("Unsupported sign-in provider.", nameof(provider));

        if (provider == "google" && loopbackRedirect is null)
            throw new ArgumentException("Google sign-in requires a loopback redirect.", nameof(loopbackRedirect));

        if (string.IsNullOrWhiteSpace(codeChallenge))
            throw new ArgumentException("PKCE challenge is required.", nameof(codeChallenge));

        var redirect = loopbackRedirect?.AbsoluteUri ?? RedirectURL;
        return $"{ProjectURL}/auth/v1/authorize?provider={provider}" +
            $"&redirect_to={Uri.EscapeDataString(redirect)}" +
            $"&code_challenge={Uri.EscapeDataString(codeChallenge)}&code_challenge_method=s256";
    }

    internal static string CreateOAuthNonce() =>
        Convert.ToBase64String(RandomNumberGenerator.GetBytes(32))
            .TrimEnd('=')
            .Replace('+', '-')
            .Replace('/', '_');

    internal static string CreateOAuthVerifier() => CreateOAuthNonce();

    internal static string CreateOAuthChallenge(string verifier) =>
        Convert.ToBase64String(SHA256.HashData(Encoding.ASCII.GetBytes(verifier)))
            .TrimEnd('=')
            .Replace('+', '-')
            .Replace('/', '_');

    internal static Dictionary<string, string> ParseOAuthCallbackParameters(string callbackUrl)
    {
        var uri = new Uri(callbackUrl);
        var parameters = new Dictionary<string, string>(StringComparer.Ordinal);

        static void AddPairs(string value, Dictionary<string, string> target)
        {
            foreach (var pair in value.Split('&', StringSplitOptions.RemoveEmptyEntries))
            {
                var parts = pair.Split('=', 2);
                if (parts.Length == 2)
                {
                    var key = Uri.UnescapeDataString(parts[0]);
                    if (!target.TryAdd(key, Uri.UnescapeDataString(parts[1])))
                        throw new SupabaseException("Ambiguous OAuth callback parameters.");
                }
            }
        }

        // PKCE codes normally arrive in the query string, while provider errors
        // may be represented in either component. Parse both without accepting
        // legacy bearer-token callbacks as a session source.
        AddPairs(uri.Query.TrimStart('?'), parameters);
        AddPairs(uri.Fragment.TrimStart('#'), parameters);

        return parameters;
    }

    /// <summary>
    /// Handle the OAuth callback from the browser listener or custom URI handler.
    /// Supabase returns a one-use PKCE authorization code on success.
    /// </summary>
    public async Task HandleOAuthCallbackAsync(string callbackUrl)
    {
        var attempt = ValidateAndConsumePendingOAuthCallback(callbackUrl);

        var parameters = ParseOAuthCallbackParameters(callbackUrl);

        // Check for error first
        if (parameters.TryGetValue("error", out var error))
        {
            var description = parameters.GetValueOrDefault("error_description", "");
            // Provide a helpful hint for the most common misconfiguration
            if (error.Contains("oauth_state", StringComparison.OrdinalIgnoreCase) ||
                description.Contains("oauth state", StringComparison.OrdinalIgnoreCase))
            {
                var exception = new SupabaseException(
                    "The sign-in request expired or could not be verified. Please try signing in again.");
                FailPendingOAuth(attempt, exception);
                throw exception;
            }
            var oauthException = new SupabaseException($"OAuth error: {error} — {description}");
            FailPendingOAuth(attempt, oauthException);
            throw oauthException;
        }

        // Only an authorization code exchanged with this attempt's private
        // verifier can install a session. Bearer callbacks are never accepted.
        if (parameters.TryGetValue("code", out var authCode) && !string.IsNullOrWhiteSpace(authCode))
        {
            try
            {
                var result = await PostAsync<AuthResponse>(
                    "/auth/v1/token?grant_type=pkce",
                    new { auth_code = authCode, code_verifier = attempt.Verifier },
                    authenticated: false);
                if (result.AccessToken is null || result.RefreshToken is null ||
                    string.IsNullOrWhiteSpace(result.User?.Id))
                {
                    throw new SupabaseException("OAuth code exchange returned an incomplete session.");
                }

                CompletePendingOAuth(attempt, result);
            }
            catch (Exception exception)
            {
                FailPendingOAuth(attempt, exception);
                throw;
            }
            return;
        }

        var missingCredentials = new SupabaseException("OAuth callback is missing an authorization code.");
        FailPendingOAuth(attempt, missingCredentials);
        throw missingCredentials;
    }

    /// <summary>
    /// Shape check for a callback URL: right scheme, right host and path, no embedded
    /// credentials or port. Independent of the nonce, so it still runs when Supabase returns
    /// the bare allow-listed redirect.
    /// </summary>
    internal static bool IsValidOAuthCallbackShape(string callbackUrl)
        => Uri.TryCreate(callbackUrl, UriKind.Absolute, out var uri)
            && uri.Scheme.Equals("meetingflow", StringComparison.OrdinalIgnoreCase)
            && uri.Host.Equals("auth", StringComparison.OrdinalIgnoreCase)
            && string.IsNullOrEmpty(uri.UserInfo)
            && uri.IsDefaultPort
            && uri.AbsolutePath.Equals("/callback", StringComparison.Ordinal);

    /// <summary>True when the callback carries a "flow" nonce that must therefore be verified.</summary>
    internal static bool OAuthCallbackCarriesNonce(string callbackUrl)
        => Uri.TryCreate(callbackUrl, UriKind.Absolute, out _)
            && ParseOAuthCallbackParameters(callbackUrl).ContainsKey("flow");

    internal static bool IsExpectedOAuthCallback(string callbackUrl, string expectedNonce)
    {
        if (!IsValidOAuthCallbackShape(callbackUrl)) return false;

        var parameters = ParseOAuthCallbackParameters(callbackUrl);
        if (!parameters.TryGetValue("flow", out var receivedNonce)) return false;

        var expected = Encoding.UTF8.GetBytes(expectedNonce);
        var received = Encoding.UTF8.GetBytes(receivedNonce);
        return expected.Length == received.Length &&
            CryptographicOperations.FixedTimeEquals(expected, received);
    }

    private OAuthAttempt ValidateAndConsumePendingOAuthCallback(string callbackUrl)
    {
        lock (_oauthLock)
        {
            if (_pendingOAuth is not { Completion.Task.IsCompleted: false } attempt ||
                attempt.CallbackConsumed)
            {
                throw new SupabaseException("Unexpected OAuth callback without an active sign-in request.");
            }

            var matchesRedirect = attempt.LoopbackRedirect is { } redirect
                ? Uri.TryCreate(callbackUrl, UriKind.Absolute, out var uri) &&
                  uri.GetLeftPart(UriPartial.Path) == redirect.AbsoluteUri
                : IsValidOAuthCallbackShape(callbackUrl);
            if (!matchesRedirect)
                throw new SupabaseException("OAuth callback did not match the active sign-in request.");

            if (OAuthCallbackCarriesNonce(callbackUrl)
                && !IsExpectedOAuthCallback(callbackUrl, attempt.Nonce))
            {
                throw new SupabaseException("OAuth callback did not match the active sign-in request.");
            }

            var parameters = ParseOAuthCallbackParameters(callbackUrl);
            if (parameters.ContainsKey("access_token") || parameters.ContainsKey("refresh_token") ||
                (!parameters.ContainsKey("error") &&
                 (!parameters.TryGetValue("code", out var code) || string.IsNullOrWhiteSpace(code))))
                throw new SupabaseException("OAuth requires an attempt-bound authorization code.");

            attempt.CallbackConsumed = true;
            return attempt;
        }
    }

    // ── Auth: Sign Out ────────────────────────────────────
    public async Task SignOutAsync()
    {
        try
        {
            await PostAsync<object>("/auth/v1/logout", new { }, authenticated: true);
        }
        catch { /* ignore */ }

        ClearSession();
        FailPendingOAuth(new SupabaseException("Sign-in was cancelled."));
        CurrentUser = null;
        IsAuthenticated = false;
    }

    // ── Auth: Password Reset ──────────────────────────────
    public async Task ResetPasswordAsync(string email)
    {
        await PostAsync<object>("/auth/v1/recover", new { email }, authenticated: false);
    }

    // ── Session Management ────────────────────────────────
    public Task TryRestoreSessionAsync()
    {
        lock (_restoreLock)
        {
            return _restoreTask ??= RestoreSessionWithWatchdogAsync();
        }
    }

    private async Task RestoreSessionWithWatchdogAsync(int retryAttempt = 0)
    {
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        try
        {
            await RestoreSessionAsync(retryAttempt, timeout.Token);
        }
        catch (OperationCanceledException) when (timeout.IsCancellationRequested)
        {
            // A slow network or an auth outage is not a rejected session: keep the tokens.
            IsLoading = false;
            AppLogger.Net.Warning("Session restore exceeded the 30 second watchdog; retrying");
            ScheduleSessionRestoreRetry(retryAttempt);
        }
    }

    private async Task RestoreSessionAsync(int retryAttempt, CancellationToken cancellationToken)
    {
        // No stored session at all — nothing to restore.
        if (_accessToken is null && _refreshToken is null)
        {
            IsLoading = false;
            return;
        }

        try
        {
            CurrentUser = await FetchRestoredUserAsync(cancellationToken);
            IsAuthenticated = true;
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested) { throw; }
        catch (Exception ex) when (!SessionTokenPolicy.IsDefinitiveAuthRejection(ex))
        {
            // Only the server rejecting the session ends it. A launch that is offline, times
            // out or meets an outage used to delete a valid refresh token here and sign the
            // user out for good.
            AppLogger.Net.Warning($"Session restore deferred ({ex.Message}); retrying");
            ScheduleSessionRestoreRetry(retryAttempt);
        }
        catch
        {
            // A sign-in that completed while this restore was in flight owns the tokens now.
            if (!IsAuthenticated)
            {
                ClearSession();
                CurrentUser = null;
            }
        }
        finally
        {
            IsLoading = false;
        }
    }

    private async Task<SupabaseUser> FetchRestoredUserAsync(CancellationToken cancellationToken)
    {
        if (_accessToken is not null)
        {
            try { return await GetUserAsync(cancellationToken); }
            catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested) { throw; }
            catch { /* Expired or unreadable access token: the refresh below decides. */ }
        }

        // Also covers an access token missing beside a refresh token (e.g. it failed to persist
        // on an older build): recover by refreshing rather than appearing signed out.
        await RefreshSessionAsync(cancellationToken);
        return await GetUserAsync(cancellationToken);
    }

    private CancellationTokenSource? _sessionRestoreRetry;

    /// <summary>Backs off to once a minute; stops once signed in or signed out.</summary>
    private void ScheduleSessionRestoreRetry(int attempt)
    {
        _sessionRestoreRetry?.Cancel();
        _sessionRestoreRetry?.Dispose();
        _sessionRestoreRetry = new CancellationTokenSource();
        _ = RetrySessionRestoreAsync(attempt, _sessionRestoreRetry.Token);
    }

    private async Task RetrySessionRestoreAsync(int attempt, CancellationToken cancellationToken)
    {
        try { await Task.Delay(SessionTokenPolicy.RestoreRetryDelay(attempt), cancellationToken); }
        catch (OperationCanceledException) { return; }
        if (IsAuthenticated || _refreshToken is null) return;
        await RestoreSessionWithWatchdogAsync(attempt + 1);
    }

    private async Task RefreshSessionAsync(CancellationToken cancellationToken = default)
    {
        var observedAccess = _accessToken;
        await _sessionRefreshGate.WaitAsync(cancellationToken);
        try
        {
            if (_accessToken != observedAccess && !SessionTokenPolicy.NeedsRefresh(_accessToken, DateTimeOffset.UtcNow)) return;
            if (_refreshToken is null)
                throw new SupabaseException("No refresh token");

            var body = new { refresh_token = _refreshToken };
            var result = await PostAsync<AuthResponse>("/auth/v1/token?grant_type=refresh_token", body, authenticated: false, cancellationToken: cancellationToken);

            if (result.AccessToken is null)
                throw new SupabaseException("Refresh failed");

            SetSession(result.AccessToken, result.RefreshToken);
        }
        finally { _sessionRefreshGate.Release(); }
    }

    private readonly SemaphoreSlim _sessionRefreshGate = new(1, 1);

    private async Task EnsureFreshSessionAsync(CancellationToken cancellationToken = default)
    {
        if (_refreshToken is null) return;
        var now = DateTimeOffset.UtcNow;
        if (SessionTokenPolicy.NeedsRefresh(_accessToken, now))
        {
            await RefreshSessionAsync(cancellationToken);
        }
        else if (SessionTokenPolicy.NeedsRefresh(_accessToken, now, SessionTokenPolicy.BackgroundRefreshLeadSeconds))
        {
            // Refresh ahead of expiry, off the answer's path: waiting until the
            // token had lapsed put the refresh in front of the next answer
            // (macOS parity, 2026-10-27). The still-valid token is used meanwhile.
            RefreshAheadOfExpiry();
        }
    }

    private Task? _aheadOfExpiryRefresh;

    private void RefreshAheadOfExpiry()
    {
        if (_aheadOfExpiryRefresh is { IsCompleted: false }) return;
        // Not awaited, and started on the caller's context like every other
        // refresh, so the session update lands where it always has.
        _aheadOfExpiryRefresh = RefreshAheadOfExpiryAsync();
    }

    private async Task RefreshAheadOfExpiryAsync()
    {
        try { await RefreshSessionAsync(); }
        catch (Exception ex)
        {
            // The token is still valid; an expired one falls back to the inline refresh.
            AppLogger.Auth.Warning($"Background token refresh failed: {ex.Message}");
        }
    }

    private CancellationTokenSource? _softwareActivityCancellation;
    private static readonly string SoftwareInstallationId = ResolveSoftwareInstallationId();

    private static string ResolveSoftwareInstallationId()
    {
        // A random local identifier, separate from hardware-based abuse checks.
        var generated = Guid.NewGuid().ToString();
        try
        {
            var folder = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "MeetingFlow");
            var path = System.IO.Path.Combine(folder, "software-analytics-installation-id");
            if (System.IO.File.Exists(path) && Guid.TryParse(System.IO.File.ReadAllText(path).Trim(), out var stored)) return stored.ToString();
            System.IO.Directory.CreateDirectory(folder);
            System.IO.File.WriteAllText(path, generated);
        }
        catch { /* A single process-scoped ID if local storage is unavailable. */ }
        return generated;
    }

    private async Task RunSoftwareActivityAsync(CancellationToken cancellationToken)
    {
        while (!cancellationToken.IsCancellationRequested && IsAuthenticated)
        {
            try
            {
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                timeout.CancelAfter(TimeSpan.FromSeconds(8));
                var version = AppSupport.CurrentVersion();
                if (version == "—") version = "unknown";
                var build = System.Reflection.Assembly.GetExecutingAssembly().GetName().Version?.ToString() ?? "unknown";
                await PostAsync<bool>("/rest/v1/rpc/record_software_activity", new
                {
                    p_installation_id = SoftwareInstallationId, p_platform = "windows",
                    p_architecture = System.Runtime.InteropServices.RuntimeInformation.ProcessArchitecture == System.Runtime.InteropServices.Architecture.Arm64 ? "arm64" : "x64",
                    p_version = version, p_build = build,
                    p_channel = version.Contains("beta", StringComparison.OrdinalIgnoreCase) ? "beta" : "stable"
                }, authenticated: true, cancellationToken: timeout.Token);
            }
            catch { /* Analytics must never interrupt authentication or meetings. */ }
            try { await Task.Delay(TimeSpan.FromMinutes(15), cancellationToken); }
            catch (OperationCanceledException) { return; }
        }
    }

    private string? _countryCaptureToken;

    private async Task CaptureAccountCountryAsync()
    {
        var token = _accessToken;
        if (token is null || _countryCaptureToken == token) return;
        _countryCaptureToken = token;
        try
        {
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
            using var request = new HttpRequestMessage(HttpMethod.Post,
                "https://www.meetingflowapp.com/api/account/country");
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
            using var response = await _http.SendAsync(request, timeout.Token);
            response.EnsureSuccessStatusCode();
            using var result = JsonDocument.Parse(await response.Content.ReadAsStringAsync(timeout.Token));
            if (!result.RootElement.GetProperty("captured").GetBoolean() && _countryCaptureToken == token)
                _countryCaptureToken = null;
        }
        catch
        {
            // Analytics must never interrupt sign-in. Retry on a later session.
            if (_countryCaptureToken == token) _countryCaptureToken = null;
        }
    }

    private void SetSession(string? access, string? refresh)
    {
        _accessToken = access;
        _refreshToken = refresh;
        _ = CaptureAccountCountryAsync();

        if (access is not null) CredentialService.Save(AccessTokenKey, access);
        else CredentialService.Delete(AccessTokenKey);

        if (refresh is not null) CredentialService.Save(RefreshTokenKey, refresh);
        else CredentialService.Delete(RefreshTokenKey);
    }

    private void ClearSession()
    {
        _accessToken = null;
        _refreshToken = null;
        CredentialService.Delete(AccessTokenKey);
        CredentialService.Delete(RefreshTokenKey);
    }

    private void CompletePendingOAuth(OAuthAttempt attempt, AuthResponse result)
    {
        lock (_oauthLock)
        {
            if (!ReferenceEquals(_pendingOAuth, attempt) || attempt.Completion.Task.IsCompleted)
                throw new SupabaseException("OAuth sign-in attempt expired before completion.");

            var user = result.ToUser();
            SetSession(result.AccessToken, result.RefreshToken);
            CurrentUser = user;
            IsLoading = false;
            IsAuthenticated = true;
            _pendingOAuth = null;
        }
        attempt.Completion.TrySetResult(true);
    }

    /// <summary>
    /// Complete an implicit-flow sign-in, where the callback delivered the session directly
    /// instead of an authorization code to exchange.
    /// </summary>
    private void CompletePendingOAuth(
        OAuthAttempt attempt, string accessToken, string refreshToken, SupabaseUser user)
    {
        lock (_oauthLock)
        {
            if (!ReferenceEquals(_pendingOAuth, attempt) || attempt.Completion.Task.IsCompleted)
                throw new SupabaseException("OAuth sign-in attempt expired before completion.");

            SetSession(accessToken, refreshToken);
            CurrentUser = user;
            IsLoading = false;
            IsAuthenticated = true;
            _pendingOAuth = null;
        }
        attempt.Completion.TrySetResult(true);
    }

    private void FailPendingOAuth(Exception exception)
    {
        OAuthAttempt? attempt;
        lock (_oauthLock)
        {
            attempt = _pendingOAuth;
            _pendingOAuth = null;
        }
        attempt?.Completion.TrySetException(exception);
    }

    private void FailPendingOAuth(OAuthAttempt attempt, Exception exception)
    {
        lock (_oauthLock)
        {
            if (!ReferenceEquals(_pendingOAuth, attempt)) return;
            _pendingOAuth = null;
        }
        attempt.Completion.TrySetException(exception);
    }

    private void ClearPendingOAuth(OAuthAttempt attempt)
    {
        lock (_oauthLock)
        {
            if (ReferenceEquals(_pendingOAuth, attempt)) _pendingOAuth = null;
        }
    }

    private sealed class OAuthAttempt
    {
        internal TaskCompletionSource<bool> Completion { get; } =
            new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal string Nonce { get; } = CreateOAuthNonce();
        internal string Verifier { get; } = CreateOAuthVerifier();
        internal Uri? LoopbackRedirect { get; set; }
        internal bool CallbackConsumed { get; set; }
    }

    // ── User ──────────────────────────────────────────────
    private async Task<SupabaseUser> GetUserAsync(CancellationToken cancellationToken = default)
    {
        var json = await GetJsonAsync("/auth/v1/user", authenticated: true, cancellationToken: cancellationToken);
        _ = CaptureAccountCountryAsync();
        var id = json.GetProperty("id").GetString() ?? "";
        var email = json.TryGetProperty("email", out var e) ? e.GetString() : null;
        string? fullName = null, avatarUrl = null;
        if (json.TryGetProperty("user_metadata", out var meta))
        {
            fullName = meta.TryGetProperty("full_name", out var fn) ? fn.GetString() : null;
            avatarUrl = meta.TryGetProperty("avatar_url", out var av) ? av.GetString() : null;
        }
        return new SupabaseUser(id, email, fullName, avatarUrl);
    }

    public async Task<SupabaseUser> UpdateUserMetadataAsync(object metadata)
    {
        if (_accessToken is null)
            throw new SupabaseException("Not authenticated");

        var body = new { data = metadata };

        var request = new HttpRequestMessage(HttpMethod.Put, $"{ProjectURL}/auth/v1/user");
        request.Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json");
        request.Headers.Add("apikey", AnonKey);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", _accessToken);

        var response = await _http.SendAsync(request);
        var responseBody = await response.Content.ReadAsStringAsync();

        if (!response.IsSuccessStatusCode)
        {
            if ((int)response.StatusCode == 401)
                throw new SupabaseException("Not authenticated");
            throw new SupabaseException($"API error ({(int)response.StatusCode}): {responseBody}", (int)response.StatusCode);
        }

        var json = JsonSerializer.Deserialize<JsonElement>(responseBody, JsonOpts);

        var id = json.GetProperty("id").GetString() ?? "";
        var email = json.TryGetProperty("email", out var e) ? e.GetString() : null;
        string? fullName = null, avatarUrl = null;
        if (json.TryGetProperty("user_metadata", out var meta))
        {
            fullName = meta.TryGetProperty("full_name", out var fn) ? fn.GetString() : null;
            avatarUrl = meta.TryGetProperty("avatar_url", out var av) ? av.GetString() : null;
        }

        var updatedUser = new SupabaseUser(id, email, fullName, avatarUrl);
        CurrentUser = updatedUser;
        return updatedUser;
    }

    // ── Public Token Access ───────────────────────────────
    public string GetAccessToken()
    {
        return _accessToken ?? throw new SupabaseException("Not authenticated");
    }

    public static string GetAnonKeyValue() => AnonKey;

    public async Task<string> GetAccessTokenAsync(bool forceRefresh = false)
    {
        if (!forceRefresh) await EnsureFreshSessionAsync();
        if (forceRefresh)
        {
            await RefreshSessionAsync();
        }

        if (_accessToken is null)
        {
            throw new SupabaseException("Not authenticated");
        }

        return _accessToken;
    }

    /// <summary>
    /// Returns false once the session is gone. A refresh that fails because the network or
    /// Supabase is unavailable keeps the session and rethrows, so callers report a connection
    /// failure instead of asking the user to sign in again.
    /// </summary>
    public async Task<bool> RefreshAccessTokenIfPossibleAsync()
    {
        if (_refreshToken is null)
        {
            return false;
        }

        try
        {
            await RefreshSessionAsync();
            return _accessToken is not null;
        }
        catch (Exception ex) when (!SessionTokenPolicy.IsDefinitiveAuthRejection(ex))
        {
            AppLogger.Auth.Warning($"Token refresh deferred, session kept: {ex.Message}");
            throw;
        }
        catch (Exception ex)
        {
            AppLogger.Auth.Warning($"Token refresh failed: {ex.Message}");
            ClearSession();
            CurrentUser = null;
            IsAuthenticated = false;
            return false;
        }
    }

    // ── Database Queries ──────────────────────────────────
    public async Task<List<PlanRow>> FetchPlansAsync()
    {
        var json = await GetJsonArrayAsync("/rest/v1/subscription_plans?is_active=eq.true&order=sort_order", authenticated: true);
        var plans = new List<PlanRow>();
        foreach (var item in json.EnumerateArray())
        {
            plans.Add(PlanRow.FromJson(item));
        }
        return plans;
    }

    public async Task<List<CreditPackRow>> FetchCreditPacksAsync()
    {
        var json = await GetJsonArrayAsync(
            "/rest/v1/credit_packs?is_active=eq.true&select=id,name,credits,credits_bdt,price_usd_cents,price_bdt_cents,stripe_price_id_usd,stripe_price_id_bdt,sort_order&order=sort_order",
            authenticated: false);
        var packs = new List<CreditPackRow>();
        foreach (var item in json.EnumerateArray())
            packs.Add(CreditPackRow.FromJson(item));
        return packs;
    }

    public async Task<double> FetchCreditPackBalanceAsync()
    {
        var userId = CurrentUser?.Id ?? throw new SupabaseException("Not authenticated");
        var json = await GetJsonArrayAsync(
            $"/rest/v1/credit_pack_balances?user_id=eq.{userId}&select=available_credits&limit=1",
            authenticated: true);
        foreach (var item in json.EnumerateArray())
        {
            if (item.TryGetProperty("available_credits", out var credits))
                return credits.GetDouble();
        }
        return 0;
    }

    /// <summary>
    /// What the server will enforce right now: plan after any payment grace,
    /// the current monthly window, and every balance. macOS parity:
    /// <c>SupabaseService.fetchCreditStatus()</c>.
    /// </summary>
    public async Task<CreditStatusRow?> FetchCreditStatusAsync()
    {
        var json = await PostJsonAsync("/rest/v1/rpc/get_my_credit_status", new { }, authenticated: true);
        if (json.ValueKind != JsonValueKind.Array) return null;
        foreach (var item in json.EnumerateArray())
            return CreditStatusRow.FromJson(item);
        return null;
    }

    /// <summary>
    /// Whether a Credit Boost pack is bought automatically when about ten minutes of
    /// credits are left, which pack, and how many this month. macOS parity:
    /// <c>SupabaseService.fetchAutoTopUp()</c>.
    /// </summary>
    public async Task<AutoTopUpStatus> FetchAutoTopUpAsync()
    {
        var json = await PostJsonAsync("/rest/v1/rpc/get_my_auto_top_up", new { }, authenticated: true);
        return AutoTopUpStatus.FromJson(json);
    }

    /// <summary>Turning it on records consent and clears a pause; the server refuses Free.</summary>
    public async Task<AutoTopUpStatus> SetAutoTopUpAsync(bool enabled, string packId)
    {
        var json = await PostJsonAsync("/rest/v1/rpc/set_my_auto_top_up",
            new { p_enabled = enabled, p_pack_id = packId }, authenticated: true);
        return AutoTopUpStatus.FromJson(json);
    }

    /// <summary>
    /// Why this device may not spend Free credits on this account (one Free
    /// account per device per month, no disposable or aliased mailboxes), or
    /// null when it may. Always null on a paid plan.
    /// </summary>
    public async Task<string?> FetchFreeAdmissionRefusalAsync()
    {
        var json = await PostJsonAsync(
            "/rest/v1/rpc/check_my_free_admission",
            new { p_device_id = DeviceIdentity.Identifier },
            authenticated: true);
        return json.ValueKind == JsonValueKind.String ? json.GetString() : null;
    }

    public async Task<UserSubscriptionRow?> FetchSubscriptionAsync()
    {
        var json = await GetJsonArrayAsync("/rest/v1/user_subscriptions?select=plan_id,status,current_period_end,current_period_start,cancel_at_period_end&limit=1", authenticated: true);
        foreach (var item in json.EnumerateArray())
        {
            return UserSubscriptionRow.FromJson(item);
        }
        return null;
    }

    public async Task<UsageSummaryRow?> FetchUsageSummaryAsync(string? subscriptionPeriodStart = null)
    {
        string periodStart;
        if (!string.IsNullOrEmpty(subscriptionPeriodStart))
        {
            periodStart = subscriptionPeriodStart;
        }
        else
        {
            var now = DateTime.UtcNow;
            periodStart = new DateTime(now.Year, now.Month, 1, 0, 0, 0, DateTimeKind.Utc).ToString("o");
        }
        var userId = CurrentUser?.Id ?? "";
        // Server timestamps carry "+00:00"; an unescaped '+' reaches PostgREST
        // as a space and the filter fails to parse.
        var encodedStart = Uri.EscapeDataString(periodStart);
        var json = await GetJsonArrayAsync($"/rest/v1/usage_summaries?user_id=eq.{userId}&period_start=gte.{encodedStart}&order=period_start.desc&limit=1", authenticated: true);
        foreach (var item in json.EnumerateArray())
        {
            return UsageSummaryRow.FromJson(item);
        }
        return null;
    }

    /// <summary>
    /// Claims an opaque server-side saved-profile slot. Profile contents remain
    /// local; the database trigger enforces the plan's slot count just like macOS.
    /// </summary>
    public async Task ClaimSavedProfileSlotAsync(Guid profileId)
    {
        if (CurrentUser?.Id is not { Length: > 0 } userId)
            throw new SupabaseException("Not authenticated");

        try
        {
            await PostAsync<JsonElement>(
                "/rest/v1/saved_profile_slots",
                new { user_id = userId, profile_id = profileId.ToString().ToLowerInvariant() },
                authenticated: true);
        }
        catch (SupabaseException ex) when (
            ex.Message.Contains("P0003", StringComparison.OrdinalIgnoreCase) ||
            ex.Message.Contains("profile limit", StringComparison.OrdinalIgnoreCase))
        {
            throw new SavedProfileSlotException();
        }
    }

    /// <summary>Best-effort release of a previously claimed saved-profile slot.</summary>
    public async Task ReleaseSavedProfileSlotAsync(Guid profileId)
    {
        if (CurrentUser?.Id is not { Length: > 0 } userId || string.IsNullOrEmpty(_accessToken)) return;
        try
        {
            var request = new HttpRequestMessage(
                HttpMethod.Delete,
                $"{ProjectURL}/rest/v1/saved_profile_slots?user_id=eq.{userId}&profile_id=eq.{profileId:D}");
            request.Headers.Add("apikey", AnonKey);
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", _accessToken);
            var response = await _http.SendAsync(request);
            if (!response.IsSuccessStatusCode)
                AppLogger.Net.Warning($"Saved profile slot release failed: HTTP {(int)response.StatusCode}");
        }
        catch (Exception ex)
        {
            AppLogger.Net.Warning($"Saved profile slot release failed: {ex.Message}");
        }
    }

    // ── Edge Function Calls ───────────────────────────────
    public async Task<JsonElement> CallEdgeFunctionAsync(string name, object? body = null)
    {
        if (_accessToken is null)
            throw new SupabaseException("Not authenticated");

        var json = body is not null
            ? await PostJsonAsync($"/functions/v1/{name}", body, authenticated: true)
            : await GetJsonAsync($"/functions/v1/{name}", authenticated: true);
        return json;
    }

    // ── Networking Helpers ────────────────────────────────
    /// <summary>
    /// Limited-time offers that are live now for this account. The database
    /// decides what is live; the app checks the window and links again.
    /// macOS parity: <c>SupabaseService.activePromotions</c>.
    /// </summary>
    public async Task<IReadOnlyList<PromoOffer>> GetActivePromotionsAsync(
        string platform,
        string appVersion,
        CancellationToken cancellationToken = default)
    {
        await EnsureFreshSessionAsync(cancellationToken);
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(TimeSpan.FromSeconds(10));

        using var request = new HttpRequestMessage(HttpMethod.Post, $"{ProjectURL}/rest/v1/rpc/active_app_promotions");
        request.Content = new StringContent(
            JsonSerializer.Serialize(new { p_platform = platform, p_app_version = appVersion }),
            Encoding.UTF8,
            "application/json");
        request.Headers.Add("apikey", AnonKey);
        if (_accessToken is not null)
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", _accessToken);

        using var response = await _http.SendAsync(request, timeout.Token);
        var responseBody = await response.Content.ReadAsStringAsync(timeout.Token);
        if (!response.IsSuccessStatusCode)
            throw new SupabaseException($"API error ({(int)response.StatusCode}): {responseBody}", (int)response.StatusCode);

        return PromoOffer.DecodeList(responseBody);
    }

    public Task<List<BasicSyncRecord>> ReadBasicSyncAsync(string userId) =>
        PostAsync<List<BasicSyncRecord>>("/rest/v1/rpc/read_basic_sync", new { }, authenticated: true, expectedUserId: userId);

    public Task<BasicSyncRecord> WriteBasicSyncAsync(string userId, string key, long revision, System.Text.Json.Nodes.JsonObject payload, bool deleted) =>
        PostAsync<BasicSyncRecord>("/rest/v1/rpc/write_basic_sync", new { p_key = key, p_expected_revision = revision, p_payload = payload, p_deleted = deleted }, authenticated: true, expectedUserId: userId);

    /// <summary>
    /// Records a finished meeting for the web dashboard. Keyed on the session id,
    /// so a retry never records it twice. Up to three attempts; never throws.
    /// </summary>
    public async Task RecordUserSessionAsync(MeetingFlow.WinUI.Models.MeetingSessionRecord record)
    {
        if (!IsAuthenticated) return;
        for (var attempt = 0; attempt < 3; attempt++)
        {
            try
            {
                await PostAsync<string>("/rest/v1/rpc/record_user_session", new
                {
                    p_client_session_id = record.SessionId.ToString("D"),
                    p_meeting_type = record.MeetingType,
                    p_question_count = record.QuestionCount,
                    p_duration_minutes = record.DurationMinutes,
                    p_started_at = record.StartedAtUtc.ToString("o"),
                    p_ended_at = record.EndedAtUtc.ToString("o"),
                    p_summary = record.Summary,
                }, authenticated: true);
                return;
            }
            catch (Exception ex)
            {
                AppLogger.Net.Warning($"Session record attempt {attempt + 1} failed: {ex.Message}");
                await Task.Delay(TimeSpan.FromSeconds(10 << attempt));
            }
        }
    }

    private async Task<T> PostAsync<T>(string path, object body, bool authenticated, CancellationToken cancellationToken = default, string? expectedUserId = null)
    {
        if (expectedUserId is not null && CurrentUser?.Id != expectedUserId) throw new SupabaseException("Account changed. Retry sync.");
        if (authenticated) await EnsureFreshSessionAsync(cancellationToken);
        if (expectedUserId is not null && CurrentUser?.Id != expectedUserId) throw new SupabaseException("Account changed. Retry sync.");
        var request = new HttpRequestMessage(HttpMethod.Post, $"{ProjectURL}{path}");
        request.Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json");
        request.Headers.Add("apikey", AnonKey);
        if (authenticated && _accessToken is not null)
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", _accessToken);

        var response = await _http.SendAsync(request, cancellationToken);
        var responseBody = await response.Content.ReadAsStringAsync(cancellationToken);

        if (!response.IsSuccessStatusCode)
        {
            if ((int)response.StatusCode == 401)
                throw new SupabaseException("Not authenticated");
            throw new SupabaseException($"API error ({(int)response.StatusCode}): {responseBody}", (int)response.StatusCode);
        }

        if (string.IsNullOrWhiteSpace(responseBody) || responseBody == "{}")
            return default!;

        return JsonSerializer.Deserialize<T>(responseBody, JsonOpts)!;
    }

    /// <summary>
    /// Permanently deletes the signed-in account on the server (<c>delete_own_account</c>
    /// removes the auth user; every user table cascades). The caller wipes local data
    /// afterwards. Refused while a paid subscription is still renewing.
    /// macOS parity: <c>SupabaseService.deleteAccount()</c>.
    /// </summary>
    public async Task DeleteAccountAsync(CancellationToken cancellationToken = default)
    {
        await EnsureFreshSessionAsync(cancellationToken);
        if (_accessToken is null) throw new AccountDeletionException(AccountDeletionFailure.NotAuthenticated);

        using var request = new HttpRequestMessage(HttpMethod.Post, $"{ProjectURL}/rest/v1/rpc/delete_own_account");
        request.Content = new StringContent("{}", Encoding.UTF8, "application/json");
        request.Headers.Add("apikey", AnonKey);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", _accessToken);

        using var response = await _http.SendAsync(request, cancellationToken);
        if (response.IsSuccessStatusCode) return;
        var body = await response.Content.ReadAsStringAsync(cancellationToken);
        throw AccountDeletionException.FromResponse((int)response.StatusCode, body);
    }

    private async Task<JsonElement> PostJsonAsync(string path, object body, bool authenticated, CancellationToken cancellationToken = default)
    {
        if (authenticated) await EnsureFreshSessionAsync(cancellationToken);
        var request = new HttpRequestMessage(HttpMethod.Post, $"{ProjectURL}{path}");
        request.Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json");
        request.Headers.Add("apikey", AnonKey);
        if (authenticated && _accessToken is not null)
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", _accessToken);

        var response = await _http.SendAsync(request, cancellationToken);
        var responseBody = await response.Content.ReadAsStringAsync(cancellationToken);
        if (!response.IsSuccessStatusCode)
            throw new SupabaseException($"API error ({(int)response.StatusCode}): {responseBody}", (int)response.StatusCode);

        return JsonSerializer.Deserialize<JsonElement>(responseBody, JsonOpts);
    }

    private async Task<JsonElement> GetJsonAsync(string path, bool authenticated, CancellationToken cancellationToken = default)
    {
        if (authenticated) await EnsureFreshSessionAsync(cancellationToken);
        var request = new HttpRequestMessage(HttpMethod.Get, $"{ProjectURL}{path}");
        request.Headers.Add("apikey", AnonKey);
        if (authenticated && _accessToken is not null)
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", _accessToken);

        var response = await _http.SendAsync(request, cancellationToken);
        var responseBody = await response.Content.ReadAsStringAsync(cancellationToken);
        if (!response.IsSuccessStatusCode)
            throw new SupabaseException($"API error ({(int)response.StatusCode}): {responseBody}", (int)response.StatusCode);

        return JsonSerializer.Deserialize<JsonElement>(responseBody, JsonOpts);
    }

    private async Task<JsonElement> GetJsonArrayAsync(string path, bool authenticated)
    {
        return await GetJsonAsync(path, authenticated);
    }

    private static readonly JsonSerializerOptions JsonOpts = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.SnakeCaseLower,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
    };

    // ── INotifyPropertyChanged ────────────────────────────
    public event PropertyChangedEventHandler? PropertyChanged;
    private void OnPropertyChanged([CallerMemberName] string? name = null)
        => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}

// ── Models ─────────────────────────────────────────────

public record SupabaseUser(string Id, string? Email, string? FullName, string? AvatarUrl);

public class AuthResponse
{
    [JsonPropertyName("access_token")]
    public string? AccessToken { get; set; }

    [JsonPropertyName("refresh_token")]
    public string? RefreshToken { get; set; }

    [JsonPropertyName("user")]
    public AuthUserData? User { get; set; }

    public SupabaseUser ToUser()
    {
        return new SupabaseUser(
            User?.Id ?? "",
            User?.Email,
            User?.UserMetadata?.FullName,
            User?.UserMetadata?.AvatarUrl
        );
    }
}

public class AuthUserData
{
    [JsonPropertyName("id")]
    public string Id { get; set; } = "";

    [JsonPropertyName("email")]
    public string? Email { get; set; }

    [JsonPropertyName("user_metadata")]
    public UserMetadata? UserMetadata { get; set; }
}

public class UserMetadata
{
    [JsonPropertyName("full_name")]
    public string? FullName { get; set; }

    [JsonPropertyName("avatar_url")]
    public string? AvatarUrl { get; set; }
}

public record PlanRow(
    string Id, string Name, int PriceUsdCents, int PriceBdtCents,
    int UsageLimitMinutes, int MaxRpm, List<string> AllowedModels,
    int MaxLanguages, int MaxHistorySessions, int SortOrder,
    string? StripePriceIdUsd, string? StripePriceIdBdt,
    string? StripePriceIdUsdAnnual, string? StripePriceIdBdtAnnual,
    Dictionary<string, bool>? Features)
{
    public int CreditLimit { get; init; }
    public int? CreditLimitBdt { get; init; }
    public string VisionTier { get; init; } = "none";
    /// <summary>Screen captures a month on top of the vision tier; -1 means no cap. The server counts them.</summary>
    public int MonthlyCaptureLimit { get; init; } = -1;
    public int MaxProfiles { get; init; } = 1;
    public bool AiInsightsEnabled { get; init; }

    public int? StoredAnnualPriceUsdCents { get; init; }
    public int AnnualPriceUsdCents => StoredAnnualPriceUsdCents ?? (PriceUsdCents switch
    { 999 => 9999, 1499 => 14999, 1999 => 19999, _ => (int)(PriceUsdCents * 12 * 0.84) });

    public static PlanRow FromJson(JsonElement json)
    {
        var models = new List<string>();
        if (json.TryGetProperty("allowed_models", out var modelsArr) && modelsArr.ValueKind == JsonValueKind.Array)
            foreach (var m in modelsArr.EnumerateArray())
                models.Add(m.GetString() ?? "");

        Dictionary<string, bool>? features = null;
        if (json.TryGetProperty("features", out var featObj) && featObj.ValueKind == JsonValueKind.Object)
        {
            features = new Dictionary<string, bool>();
            foreach (var prop in featObj.EnumerateObject())
            {
                if (prop.Value.ValueKind == JsonValueKind.True || prop.Value.ValueKind == JsonValueKind.False)
                    features[prop.Name] = prop.Value.GetBoolean();
            }
        }

        var id = json.GetProperty("id").GetString() ?? "";
        int usageMinutes = json.TryGetProperty("usage_limit_minutes", out var usageValue)
            ? usageValue.GetInt32()
            : 20;
        int creditLimit = json.TryGetProperty("credit_limit", out var creditValue)
            ? creditValue.GetInt32()
            : id switch
            {
                "free" => 120,
                "starter" => 1000,
                "pro" => 2500,
                "premium" => 5000,
                _ => usageMinutes < 0 ? -1 : (int)(usageMinutes * AppConfig.EstimatedMixedCreditsPerMinute),
            };

        return new PlanRow(
            id,
            json.GetProperty("name").GetString() ?? "",
            json.TryGetProperty("price_usd_cents", out var usd) ? usd.GetInt32() : 0,
            json.TryGetProperty("price_bdt_cents", out var bdt) ? bdt.GetInt32() : 0,
            usageMinutes,
            json.TryGetProperty("max_rpm", out var rpm) ? rpm.GetInt32() : 8,
            models,
            json.TryGetProperty("max_languages", out var langs) ? langs.GetInt32() : 1,
            json.TryGetProperty("max_history_sessions", out var hist) ? hist.GetInt32() : 3,
            json.TryGetProperty("sort_order", out var sort) ? sort.GetInt32() : 0,
            json.TryGetProperty("stripe_price_id_usd", out var spusd) ? spusd.GetString() : null,
            json.TryGetProperty("stripe_price_id_bdt", out var spbdt) ? spbdt.GetString() : null,
            json.TryGetProperty("stripe_price_id_usd_annual", out var spusdA) ? spusdA.GetString() : null,
            json.TryGetProperty("stripe_price_id_bdt_annual", out var spbdtA) ? spbdtA.GetString() : null,
            features
        )
        {
            CreditLimit = creditLimit,
            StoredAnnualPriceUsdCents = json.TryGetProperty("price_usd_annual_cents", out var annualPrice) && annualPrice.ValueKind == JsonValueKind.Number ? annualPrice.GetInt32() : null,
            CreditLimitBdt = json.TryGetProperty("credit_limit_bdt", out var creditsBdt) && creditsBdt.ValueKind != JsonValueKind.Null
                ? creditsBdt.GetInt32()
                : null,
            VisionTier = json.TryGetProperty("vision_tier", out var vision) ? vision.GetString() ?? "none" : "none",
            MonthlyCaptureLimit = json.TryGetProperty("monthly_capture_limit", out var captures) && captures.ValueKind == JsonValueKind.Number ? captures.GetInt32() : -1,
            MaxProfiles = json.TryGetProperty("max_profiles", out var profiles) ? profiles.GetInt32() : 1,
            AiInsightsEnabled = json.TryGetProperty("ai_insights_enabled", out var insights) && insights.GetBoolean(),
        };
    }
}

public record CreditPackRow(
    string Id, string Name, int Credits, int CreditsBdt,
    int PriceUsdCents, int PriceBdtCents,
    string? StripePriceIdUsd, string? StripePriceIdBdt, int SortOrder)
{
    public string CreditsDisplay => $"{Credits:N0} credits";
    /// <summary>"~55 min of meetings · valid 30 days" under the credit count (web parity).</summary>
    public string MeetingTimeDisplay => $"{MeetingTimeText.PlanMinutes(Credits)} of meetings · valid 30 days";
    public string PriceUsdText => $"${PriceUsdCents / 100.0:F2}";
    public string EstimatedTimeText =>
        $"≈ {MeetingTimeText.FromCredits(Credits)} estimated meeting time";

    public static CreditPackRow FromJson(JsonElement json) => new(
        json.GetProperty("id").GetString() ?? "",
        json.GetProperty("name").GetString() ?? "",
        json.TryGetProperty("credits", out var credits) ? credits.GetInt32() : 0,
        json.TryGetProperty("credits_bdt", out var creditsBdt) ? creditsBdt.GetInt32() : 0,
        json.TryGetProperty("price_usd_cents", out var usd) ? usd.GetInt32() : 0,
        json.TryGetProperty("price_bdt_cents", out var bdt) ? bdt.GetInt32() : 0,
        json.TryGetProperty("stripe_price_id_usd", out var stripeUsd) ? stripeUsd.GetString() : null,
        json.TryGetProperty("stripe_price_id_bdt", out var stripeBdt) ? stripeBdt.GetString() : null,
        json.TryGetProperty("sort_order", out var sort) ? sort.GetInt32() : 0);
}

public record UserSubscriptionRow(string PlanId, string Status, string? CurrentPeriodEnd, string? CurrentPeriodStart, bool CancelAtPeriodEnd)
{
    public static UserSubscriptionRow FromJson(JsonElement json)
    {
        return new UserSubscriptionRow(
            json.GetProperty("plan_id").GetString() ?? "free",
            json.GetProperty("status").GetString() ?? "active",
            json.TryGetProperty("current_period_end", out var pe) ? pe.GetString() : null,
            json.TryGetProperty("current_period_start", out var ps) ? ps.GetString() : null,
            json.TryGetProperty("cancel_at_period_end", out var cap) && cap.GetBoolean()
        );
    }
}

/// <summary>Row returned by <c>get_my_credit_status()</c>. Null numbers mean "unmetered".</summary>
/// <summary><c>get_my_auto_top_up</c> / <c>set_my_auto_top_up</c>. macOS parity: <c>AutoTopUpStatus</c>.</summary>
public sealed record AutoTopUpStatus(
    bool Enabled,
    string PackId,
    // card_declined, authentication_required, no_saved_card or plan_ended.
    string? PausedReason,
    int UsedThisMonth,
    int MonthlyLimit,
    double ThresholdCredits)
{
    public bool IsActive => Enabled && PausedReason is null && UsedThisMonth < MonthlyLimit;
    public bool IsPaused => Enabled && PausedReason is not null;
    public bool HasReachedMonthlyLimit => Enabled && UsedThisMonth >= MonthlyLimit;

    /// <summary>What the person needs to know when it stopped on its own.</summary>
    public string? PauseExplanation => PausedReason switch
    {
        "card_declined" => "Paused: your card was declined. Update it, then turn auto top-up on again.",
        "authentication_required" => "Paused: your bank asked to confirm a payment. Turn it on again to retry next time.",
        "no_saved_card" => "Paused: there's no card on file. Add one in Manage billing, then turn it on again.",
        "plan_ended" => "Paused: auto top-up needs a paid plan.",
        _ => HasReachedMonthlyLimit ? $"Used {MonthlyLimit} of {MonthlyLimit} this month. It resumes next month." : null,
    };

    public static AutoTopUpStatus FromJson(JsonElement json)
    {
        if (json.ValueKind != JsonValueKind.Object) throw new SupabaseException("Auto top-up status unavailable");
        static string? Text(JsonElement o, string name) =>
            o.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;
        static double Number(JsonElement o, string name, double fallback) =>
            o.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Number ? v.GetDouble() : fallback;
        return new AutoTopUpStatus(
            json.TryGetProperty("enabled", out var e) && e.ValueKind == JsonValueKind.True,
            Text(json, "pack_id") ?? "boost",
            Text(json, "paused_reason"),
            (int)Number(json, "used_this_month", 0),
            (int)Number(json, "monthly_limit", 3),
            Number(json, "threshold_credits", 45));
    }
}

public record CreditStatusRow(
    string PlanId,
    string? SubscriptionStatus,
    bool InPaymentGrace,
    DateTimeOffset? GraceEndsAt,
    string PeriodStart,
    DateTimeOffset? ResetsAt,
    int CreditLimit,
    double CreditsUsed,
    double PackCredits,
    double OverdraftCredits,
    double OverdraftLimit,
    bool IsExhausted)
{
    public double MeetingOverdraftRemaining => Math.Max(0, OverdraftLimit - OverdraftCredits);

    public static CreditStatusRow FromJson(JsonElement json)
    {
        static string? Str(JsonElement j, string name) =>
            j.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;
        static double Num(JsonElement j, string name) =>
            j.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Number ? v.GetDouble() : 0;
        static DateTimeOffset? Date(JsonElement j, string name) =>
            DateTimeOffset.TryParse(Str(j, name), CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var d) ? d : null;

        return new CreditStatusRow(
            Str(json, "plan_id") ?? "free",
            Str(json, "subscription_status"),
            json.TryGetProperty("in_payment_grace", out var g) && g.ValueKind == JsonValueKind.True,
            Date(json, "grace_ends_at"),
            Str(json, "period_start") ?? "",
            Date(json, "resets_at"),
            (int)Num(json, "credit_limit"),
            Num(json, "credits_used"),
            Num(json, "pack_credits"),
            Num(json, "overdraft_credits"),
            Num(json, "overdraft_limit"),
            json.TryGetProperty("is_exhausted", out var e) && e.ValueKind == JsonValueKind.True);
    }
}

public record UsageSummaryRow(double TotalMinutes, int TotalRequests, long TotalTokensIn, long TotalTokensOut, string PeriodStart)
{
    public double TotalCredits { get; init; }

    public static UsageSummaryRow FromJson(JsonElement json)
    {
        return new UsageSummaryRow(
            json.TryGetProperty("total_minutes", out var tm) ? tm.GetDouble() : 0,
            json.TryGetProperty("total_requests", out var tr) ? tr.GetInt32() : 0,
            json.TryGetProperty("total_tokens_in", out var ti) ? ti.GetInt64() : 0,
            json.TryGetProperty("total_tokens_out", out var to) ? to.GetInt64() : 0,
            json.TryGetProperty("period_start", out var ps) ? ps.GetString() ?? "" : ""
        )
        {
            TotalCredits = json.TryGetProperty("total_credits", out var credits) ? credits.GetDouble() : 0,
        };
    }
}

public sealed class SavedProfileSlotException : SupabaseException
{
    public override string UserMessage => Message;
    public SavedProfileSlotException()
        : base("Your current plan has no saved profile slots left. Delete a profile or upgrade your plan.") { }
}
