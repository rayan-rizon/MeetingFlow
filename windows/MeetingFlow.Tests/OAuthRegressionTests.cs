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
    public void BuildGoogleOAuthUrl_BindsAppCallbackToLocalAttempt()
    {
        const string nonce = "local-attempt-nonce";
        const string challenge = "pkce-challenge";
        var url = new Uri(SupabaseService.BuildGoogleOAuthUrl(nonce, challenge));
        var query = ParseQuery(url.Query);
        var callback = new Uri(query["redirect_to"]);
        var callbackQuery = ParseQuery(callback.Query);

        Assert.Equal("https", url.Scheme);
        Assert.Equal("rapewbvtyyscdjrmpqxc.supabase.co", url.Host);
        Assert.Equal("/auth/v1/authorize", url.AbsolutePath);
        Assert.Equal("google", query["provider"]);
        Assert.Equal("meetingflow", callback.Scheme);
        Assert.Equal("auth", callback.Host);
        Assert.Equal("/callback", callback.AbsolutePath);
        Assert.Equal(nonce, callbackQuery["flow"]);
        Assert.Equal(challenge, query["code_challenge"]);
        Assert.Equal("s256", query["code_challenge_method"]);
        Assert.False(query.ContainsKey("state"));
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
