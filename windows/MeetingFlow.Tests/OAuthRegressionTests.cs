using System;
using System.Collections.Generic;
using MeetingFlow.WinUI;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Xunit;

namespace MeetingFlow.Tests;

public sealed class OAuthRegressionTests
{
    [Fact]
    public void BuildOAuthUrl_BindsAppleToTheRetainedPkceVerifier()
    {
        var verifier = SupabaseService.CreateOAuthVerifier();
        var challenge = SupabaseService.CreateOAuthChallenge(verifier);
        var url = new Uri(SupabaseService.BuildOAuthUrl("apple", challenge));
        var query = ParseQuery(url.Query);
        Assert.Equal("apple", query["provider"]);
        Assert.Equal("meetingflow://auth/callback", query["redirect_to"]);
        Assert.Equal(challenge, query["code_challenge"]);
        Assert.Equal("s256", query["code_challenge_method"]);
        Assert.DoesNotContain(verifier, url.AbsoluteUri);
        Assert.False(query.ContainsKey("state"));
        Assert.Throws<ArgumentException>(() => SupabaseService.BuildOAuthUrl("apple", ""));
    }

    [Fact]
    public void BuildOAuthUrl_RejectsUnrecognisedProviders()
    {
        Assert.Throws<ArgumentException>(() => SupabaseService.BuildOAuthUrl("apple&redirect_to=https://attacker.example", "challenge"));
    }

    [Fact]
    public void BuildGoogleOAuthUrl_RequiresPkceWithExactAllowlistedRedirect()
    {
        using var callback = new GoogleOAuthLoopback(SupabaseService.CreateOAuthNonce());
        var url = new Uri(SupabaseService.BuildOAuthUrl("google", "pkce-challenge", callback.RedirectUri));
        var query = ParseQuery(url.Query);
        Assert.Equal(callback.RedirectUri.AbsoluteUri, query["redirect_to"]);
        Assert.Equal("google", query["provider"]);
        Assert.Equal("pkce-challenge", query["code_challenge"]);
        Assert.Equal("s256", query["code_challenge_method"]);
        Assert.False(query.ContainsKey("state"));
        Assert.Throws<ArgumentException>(() => SupabaseService.BuildOAuthUrl("google", "", callback.RedirectUri));
        Assert.Throws<ArgumentException>(() => SupabaseService.BuildOAuthUrl("google", "pkce-challenge"));
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task GoogleLoopbackCallback_ReturnsBrowserResultAfterTheAppProcessesTheCode(
        bool success)
    {
        var nonce = SupabaseService.CreateOAuthNonce();
        using var callback = new GoogleOAuthLoopback(nonce);
        using var browser = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false });
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        Assert.Equal("127.0.0.1", callback.RedirectUri.Host);
        Assert.Equal($"/auth/callback/{nonce}/", callback.RedirectUri.AbsolutePath);

        var receive = callback.ReceiveAsync();
        var navigation = browser.GetAsync(new Uri(callback.RedirectUri + "?code=one-use-code"), timeout.Token);
        var request = await receive.WaitAsync(timeout.Token);

        Assert.NotNull(request);
        Assert.Equal("?code=one-use-code", request.Request.Url!.Query);
        Assert.False(navigation.IsCompleted);
        await GoogleOAuthLoopback.RespondAsync(request.Response, success);
        using var response = await navigation;
        var page = await response.Content.ReadAsStringAsync(timeout.Token);
        Assert.True(response.Headers.CacheControl!.NoStore);
        Assert.DoesNotContain("one-use-code", page);
        if (success)
        {
            Assert.Equal(System.Net.HttpStatusCode.OK, response.StatusCode);
            Assert.Contains("history.replaceState", page);
            Assert.Contains("meetingflow://open/", page);
            Assert.Contains("about:blank", page);
            Assert.DoesNotContain("meetingflowapp.com", page);
        }
        else
        {
            Assert.Equal(System.Net.HttpStatusCode.OK, response.StatusCode);
            Assert.Equal("text/html", response.Content.Headers.ContentType!.MediaType);
            Assert.Null(response.Headers.Location);
            Assert.Contains("Sign-in could not be completed", page);
            Assert.Contains("try signing in again", page);
            Assert.DoesNotContain("<script", page);
        }
    }

    [Fact]
    public async Task GoogleBrowserCleanup_WaitsForTheWindowsAppToHandleTheLink()
    {
        using var callback = new GoogleOAuthLoopback(SupabaseService.CreateOAuthNonce());
        using var browser = new HttpClient();
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        var handoff = callback.WaitForBrowserCleanupAsync();
        var cleanup = browser.GetAsync(new Uri(callback.RedirectUri, "opened"), timeout.Token);
        Assert.False(cleanup.IsCompleted);
        callback.AcknowledgeAppOpened();

        using var response = await cleanup;
        Assert.Equal(System.Net.HttpStatusCode.NoContent, response.StatusCode);
        Assert.True(response.Headers.CacheControl!.NoStore);
        await handoff.WaitAsync(timeout.Token);
    }

    [Theory]
    [InlineData("meetingflow://open/", true)]
    [InlineData("meetingflow://open/?code=unexpected", false)]
    [InlineData("meetingflow://open/settings", false)]
    [InlineData("https://open/", false)]
    public void OpenAppActivation_AcceptsOnlyTheCredentialFreeAppLink(string address, bool expected)
    {
        Assert.Equal(expected, UrlSchemeRegistrar.IsOpenAppActivation(new Uri(address)));
    }

    [Theory]
    [InlineData("meetingflow://auth/callback?code=a&code=b")]
    [InlineData("meetingflow://auth/callback?code=a#code=b")]
    [InlineData("meetingflow://auth/callback?code=a&%63ode=b")]
    public void ParseOAuthCallbackParameters_RejectsAmbiguity(string callback)
    {
        Assert.Throws<SupabaseException>(() => SupabaseService.ParseOAuthCallbackParameters(callback));
    }

    [Theory]
    [InlineData("meetingflow://auth/callback?code=valid", false)]
    [InlineData("meetingflow://auth/callback?flow=whatever&code=valid", true)]
    public void OAuthCallbackCarriesNonce_DetectsWhenVerificationIsRequired(
        string callback, bool expected)
    {
        Assert.Equal(expected, SupabaseService.OAuthCallbackCarriesNonce(callback));
    }

    [Theory]
    [InlineData("meetingflow://auth/callback?code=valid", true)]
    [InlineData("meetingflow://auth/callback", true)]
    [InlineData("meetingflow://evil/callback?code=valid", false)]
    [InlineData("meetingflow://user@auth/callback?code=valid", false)]
    [InlineData("meetingflow://auth:8443/callback?code=valid", false)]
    [InlineData("meetingflow://auth/callback/extra?code=valid", false)]
    [InlineData("https://auth/callback?code=valid", false)]
    public void IsValidOAuthCallbackShape_RejectsAnythingButTheExactRoute(
        string callback, bool expected)
    {
        Assert.Equal(expected, SupabaseService.IsValidOAuthCallbackShape(callback));
    }

    /// <summary>
    /// Parsing legacy fragment fields does not authorize installing a session.
    /// </summary>
    /// <remarks>
    /// The authentication boundary rejects bearer callbacks even though the
    /// shared query/fragment parser can read their fields for error handling.
    /// </remarks>
    [Fact]
    public void ParseOAuthCallbackParameters_ReadsImplicitFlowSessionFromFragment()
    {
        const string callback =
            "meetingflow://auth/callback#access_token=ACCESS123&expires_at=1787136010" +
            "&expires_in=3600&provider_token=PROVIDER123&refresh_token=REFRESH123" +
            "&sb=&token_type=bearer";

        var parameters = SupabaseService.ParseOAuthCallbackParameters(callback);

        Assert.Equal("ACCESS123", parameters["access_token"]);
        Assert.Equal("REFRESH123", parameters["refresh_token"]);
        Assert.Equal("bearer", parameters["token_type"]);
        Assert.False(parameters.ContainsKey("code"));
        Assert.True(SupabaseService.IsValidOAuthCallbackShape(callback));
    }

    [Fact]
    public void CreateOAuthChallenge_MatchesRfc7636Vector()
    {
        const string verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk";

        Assert.Equal(
            "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM",
            SupabaseService.CreateOAuthChallenge(verifier));
    }

    [Theory]
    [InlineData("meetingflow://auth/callback?flow=expected&code=valid", "expected", true)]
    [InlineData("meetingflow://auth/callback?flow=attacker&code=valid", "expected", false)]
    [InlineData("meetingflow://auth/callback?code=valid", "expected", false)]
    [InlineData("meetingflow://evil/callback?flow=expected&code=valid", "expected", false)]
    [InlineData("meetingflow://user@auth/callback?flow=expected&code=valid", "expected", false)]
    [InlineData("meetingflow://auth:8443/callback?flow=expected&code=valid", "expected", false)]
    [InlineData("meetingflow://auth/callback/extra?flow=expected&code=valid", "expected", false)]
    public void IsExpectedOAuthCallback_RequiresExactRouteAndAttemptNonce(
        string callback,
        string expectedNonce,
        bool expected)
    {
        Assert.Equal(expected,
            SupabaseService.IsExpectedOAuthCallback(callback, expectedNonce));
    }

    [Fact]
    public void CreateOAuthNonce_IsUrlSafeAndUnpredictablePerAttempt()
    {
        var first = SupabaseService.CreateOAuthNonce();
        var second = SupabaseService.CreateOAuthNonce();

        Assert.NotEqual(first, second);
        Assert.Matches("^[A-Za-z0-9_-]{43}$", first);
        Assert.Matches("^[A-Za-z0-9_-]{43}$", second);
    }

    [Fact]
    public void ParseOAuthCallbackParameters_MergesQueryAndFragment()
    {
        var parameters = SupabaseService.ParseOAuthCallbackParameters(
            "meetingflow://auth/callback?flow=attempt#code=code%2Bvalue&error_description=none%2Fhere");

        Assert.Equal("attempt", parameters["flow"]);
        Assert.Equal("code+value", parameters["code"]);
        Assert.Equal("none/here", parameters["error_description"]);
    }

    [Fact]
    public void ExtractSchemeUri_FindsCallbackInQuotedCommandLine()
    {
        var uri = App.ExtractSchemeUri("\"C:\\Program Files\\Meeting Flow\\MeetingFlow.WinUI.exe\" \"meetingflow://auth/callback?flow=f&code=c\"");

        Assert.NotNull(uri);
        Assert.Equal("meetingflow", uri!.Scheme);
        Assert.Equal("auth", uri.Host);
        Assert.Equal("/callback", uri.AbsolutePath);
        Assert.Equal("flow=f&code=c", uri.Query.TrimStart('?'));
    }

    [Theory]
    [InlineData(true, false, true, false, false)]
    [InlineData(true, true, true, false, false)]
    [InlineData(false, false, false, true, false)]
    [InlineData(false, true, false, false, true)]
    public void ResolveAuthControlVisibility_ShowsExactlyOneControl(
        bool isLoading,
        bool isAuthenticated,
        bool expectedLoading,
        bool expectedSignedOut,
        bool expectedSignedIn)
    {
        var state = OverlayViewModel.ResolveAuthControlVisibility(isLoading, isAuthenticated);

        Assert.Equal(expectedLoading, state.Loading);
        Assert.Equal(expectedSignedOut, state.SignedOut);
        Assert.Equal(expectedSignedIn, state.SignedIn);
        Assert.Equal(1, new[] { state.Loading, state.SignedOut, state.SignedIn }.Count(value => value));
    }

    private static Dictionary<string, string> ParseQuery(string query)
    {
        var values = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var pair in query.TrimStart('?').Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            var parts = pair.Split('=', 2);
            if (parts.Length == 2)
                values[Uri.UnescapeDataString(parts[0])] = Uri.UnescapeDataString(parts[1]);
        }
        return values;
    }
}
