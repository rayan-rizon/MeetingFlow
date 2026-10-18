using System;
using System.Collections.Generic;
using MeetingFlow.WinUI;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Xunit;

namespace MeetingFlow.Tests;

public sealed class OAuthRegressionTests
{
    [Theory]
    [InlineData("google")]
    [InlineData("apple")]
    public void BuildOAuthUrl_BindsBothProvidersToTheRetainedPkceVerifier(string provider)
    {
        var verifier = SupabaseService.CreateOAuthVerifier();
        var challenge = SupabaseService.CreateOAuthChallenge(verifier);
        var url = new Uri(SupabaseService.BuildOAuthUrl(provider, "nonce", challenge));
        var query = ParseQuery(url.Query);
        Assert.Equal(provider, query["provider"]);
        Assert.Equal("meetingflow://auth/callback", query["redirect_to"]);
        Assert.Equal(challenge, query["code_challenge"]);
        Assert.Equal("s256", query["code_challenge_method"]);
        Assert.DoesNotContain(verifier, url.AbsoluteUri);
        Assert.False(query.ContainsKey("state"));
        Assert.Throws<ArgumentException>(() => SupabaseService.BuildOAuthUrl(provider, "nonce", ""));
    }

    [Fact]
    public void BuildOAuthUrl_RejectsUnrecognisedProviders()
    {
        Assert.Throws<ArgumentException>(() => SupabaseService.BuildOAuthUrl("apple&redirect_to=https://attacker.example", "nonce", "challenge"));
    }

    [Fact]
    public void BuildGoogleOAuthUrl_RequiresPkceWithExactAllowlistedRedirect()
    {
        var url = new Uri(SupabaseService.BuildGoogleOAuthUrl("nonce", "pkce-challenge"));
        var query = ParseQuery(url.Query);
        Assert.Equal("meetingflow://auth/callback", query["redirect_to"]);
        Assert.Equal("google", query["provider"]);
        Assert.Equal("pkce-challenge", query["code_challenge"]);
        Assert.Equal("s256", query["code_challenge_method"]);
        Assert.False(query.ContainsKey("state"));
        Assert.Throws<ArgumentException>(() => SupabaseService.BuildGoogleOAuthUrl("nonce", ""));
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
