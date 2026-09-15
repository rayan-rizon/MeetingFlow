using System;
using System.Collections.Generic;
using MeetingFlow.WinUI;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Xunit;

namespace MeetingFlow.Tests;

public sealed class OAuthRegressionTests
{
    /// <summary>
    /// redirect_to must be the bare allow-listed callback, with PKCE carrying the binding.
    /// </summary>
    /// <remarks>
    /// This test previously asserted that redirect_to carried a "?flow=&lt;nonce&gt;" query, and
    /// that assertion was locking in a bug: Supabase matches redirect_to against the project's
    /// Redirect URL allow-list, so the extra query stopped the redirect from ever happening and
    /// Google sign-in hung on Windows until it timed out. The nonce was never the real control —
    /// the authorization code is useless without the code_verifier held in this process — so the
    /// binding assertion moved to code_challenge, and redirect_to is now asserted to be exactly
    /// the allow-listed value. The PKCE parameters then turned out to break the handshake in
    /// their own right, so this now asserts the URL is exactly the one macOS sends.
    /// </remarks>
    [Fact]
    public void BuildGoogleOAuthUrl_MatchesTheMacOsRequestExactly()
    {
        const string nonce = "local-attempt-nonce";
        const string challenge = "pkce-challenge";
        var url = new Uri(SupabaseService.BuildGoogleOAuthUrl(nonce, challenge));
        var query = ParseQuery(url.Query);
        var callback = new Uri(query["redirect_to"]);

        Assert.Equal("https", url.Scheme);
        Assert.Equal("rapewbvtyyscdjrmpqxc.supabase.co", url.Host);
        Assert.Equal("/auth/v1/authorize", url.AbsolutePath);
        Assert.Equal("google", query["provider"]);
        Assert.Equal("meetingflow", callback.Scheme);
        Assert.Equal("auth", callback.Host);
        Assert.Equal("/callback", callback.AbsolutePath);

        // The whole point: nothing may be appended to the allow-listed redirect.
        Assert.Equal("meetingflow://auth/callback", query["redirect_to"]);
        Assert.True(string.IsNullOrEmpty(callback.Query));

        // No PKCE parameters. Requesting PKCE switches this Supabase project into the
        // single-use-flow-state path, which is what produced flow_state_already_used and sent
        // the browser to the Site URL instead of back to the app. macOS sends neither.
        Assert.False(query.ContainsKey("code_challenge"));
        Assert.False(query.ContainsKey("code_challenge_method"));
        Assert.False(query.ContainsKey("state"));

        // The whole URL is exactly what macOS sends — provider and redirect_to, nothing else.
        Assert.Equal(2, query.Count);
    }

    /// <summary>
    /// A callback with no nonce is accepted (that is now the normal shape), but one carrying a
    /// nonce is still verified, so a stale callback cannot consume a newer attempt.
    /// </summary>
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
    /// The implicit-flow callback this Supabase project actually returns must be recognised.
    /// </summary>
    /// <remarks>
    /// Taken verbatim (tokens redacted) from a real successful sign-in captured in app.log:
    /// the session arrives in the URL <em>fragment</em> as access_token/refresh_token, not as
    /// "?code=". The Windows client used to require a code and explicitly refuse bearer
    /// callbacks, so it threw "Missing authorization code" and threw away a valid session while
    /// the user sat on a spinner. macOS has always read this shape.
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
