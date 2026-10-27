using System.Text.Json;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// The setting reads <c>get_my_auto_top_up</c> as the server returns it, and a pause
/// names its cause instead of looking like the setting is broken. macOS parity:
/// <c>AutoTopUpStatus</c>.
/// </summary>
public sealed class AutoTopUpStatusTests
{
    private static AutoTopUpStatus Parse(string json)
    {
        using var document = JsonDocument.Parse(json);
        return AutoTopUpStatus.FromJson(document.RootElement);
    }

    [Fact]
    public void ReadsTheServerShape()
    {
        var status = Parse("""{"enabled":true,"pack_id":"plus","paused_reason":null,"used_this_month":1,"monthly_limit":3,"threshold_credits":45}""");
        Assert.True(status.IsActive);
        Assert.Equal("plus", status.PackId);
        Assert.Equal(1, status.UsedThisMonth);
        Assert.Null(status.PauseExplanation);
    }

    [Fact]
    public void OffByDefaultForAnAccountThatNeverTurnedItOn()
    {
        var status = Parse("""{"enabled":false,"pack_id":"boost","paused_reason":null,"used_this_month":0,"monthly_limit":3,"threshold_credits":45}""");
        Assert.False(status.IsActive);
        Assert.False(status.IsPaused);
    }

    [Theory]
    [InlineData("card_declined", "declined")]
    [InlineData("authentication_required", "bank")]
    [InlineData("no_saved_card", "no card")]
    [InlineData("plan_ended", "paid plan")]
    public void APauseNamesItsCause(string reason, string expected)
    {
        var status = Parse($$"""{"enabled":true,"pack_id":"boost","paused_reason":"{{reason}}","used_this_month":0,"monthly_limit":3,"threshold_credits":45}""");
        Assert.True(status.IsPaused);
        Assert.False(status.IsActive);
        Assert.Contains(expected, status.PauseExplanation!, StringComparison.OrdinalIgnoreCase);
    }

    [Fact]
    public void TheMonthlyCapStopsItUntilNextMonth()
    {
        var status = Parse("""{"enabled":true,"pack_id":"boost","paused_reason":null,"used_this_month":3,"monthly_limit":3,"threshold_credits":45}""");
        Assert.False(status.IsActive);
        Assert.True(status.HasReachedMonthlyLimit);
        Assert.Contains("next month", status.PauseExplanation!);
    }

    [Fact]
    public void AnUnexpectedReplyIsAnErrorNotASilentOff()
    {
        Assert.Throws<SupabaseException>(() => Parse("[]"));
    }
}
