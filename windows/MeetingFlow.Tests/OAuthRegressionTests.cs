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
    public void BuildGoogleOAuthUrl_UsesAppCallback_AndDoesNotSendCustomState()
    {
        var url = new Uri(SupabaseService.BuildGoogleOAuthUrl());
        var query = ParseQuery(url.Query);

        Assert.Equal("https", url.Scheme);
        Assert.Equal("rapewbvtyyscdjrmpqxc.supabase.co", url.Host);
        Assert.Equal("/auth/v1/authorize", url.AbsolutePath);
        Assert.Equal("google", query["provider"]);
        Assert.Equal("meetingflow://auth/callback", query["redirect_to"]);
        Assert.False(query.ContainsKey("state"));
    }

    [Fact]
    public void ParseOAuthCallbackParameters_MergesQueryAndFragment()
    {
        var parameters = SupabaseService.ParseOAuthCallbackParameters(
            "meetingflow://auth/callback?next=%2Fdashboard#access_token=access%2Btoken&refresh_token=refresh%2Ftoken");

        Assert.Equal("/dashboard", parameters["next"]);
        Assert.Equal("access+token", parameters["access_token"]);
        Assert.Equal("refresh/token", parameters["refresh_token"]);
    }

    [Fact]
    public void ExtractSchemeUri_FindsCallbackInQuotedCommandLine()
    {
        var uri = App.ExtractSchemeUri("\"C:\\Program Files\\Meeting Flow\\MeetingFlow.WinUI.exe\" \"meetingflow://auth/callback#access_token=a&refresh_token=b\"");

        Assert.NotNull(uri);
        Assert.Equal("meetingflow", uri!.Scheme);
        Assert.Equal("auth", uri.Host);
        Assert.Equal("/callback", uri.AbsolutePath);
        Assert.Equal("access_token=a&refresh_token=b", uri.Fragment.TrimStart('#'));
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
