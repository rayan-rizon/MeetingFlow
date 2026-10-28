using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>macOS parity: <c>LiveFailureTimingTests</c> (live lane give-up).</summary>
public sealed class FluxReconnectPolicyTests
{
    [Fact]
    public void Burst_RetriesAfterTheMacDelays_ThenSlowlyOnAProviderOutage()
    {
        var policy = new FluxReconnectPolicy();
        foreach (var expected in new[] { 1.5, 4, 10 })
        {
            Assert.Equal(TimeSpan.FromSeconds(expected), policy.Next(isOnline: true, outOfCredits: false));
            policy.Release();
        }
        Assert.Equal(FluxReconnectPolicy.SlowRetryDelay, policy.Next(isOnline: true, outOfCredits: false));
        Assert.Equal(FluxGiveUp.ProviderUnavailable, policy.GaveUpFor);
        policy.Release();
        // A failed slow retry waits again rather than giving up for good.
        Assert.Equal(FluxReconnectPolicy.SlowRetryDelay, policy.Next(isOnline: true, outOfCredits: false));
    }

    [Fact]
    public void OneRetryServesBothLanes()
    {
        var policy = new FluxReconnectPolicy();
        Assert.NotNull(policy.Next(true, false));
        // The second lane dropping in the same moment must not spend another attempt.
        Assert.Null(policy.Next(true, false));
        policy.Release();
        Assert.Equal(TimeSpan.FromSeconds(4), policy.Next(true, false));
    }

    [Theory]
    [InlineData(false, false, (int)FluxGiveUp.Offline)]
    [InlineData(true, true, (int)FluxGiveUp.OutOfCredits)]
    [InlineData(false, true, (int)FluxGiveUp.Offline)]
    public void OfflineAndOutOfCredits_WaitForTheirOwnSignal(bool online, bool outOfCredits, int expected)
    {
        var reason = (FluxGiveUp)expected;
        var policy = SpentBurst();
        Assert.Null(policy.Next(online, outOfCredits));
        Assert.Equal(reason, policy.GaveUpFor);

        // Only the matching signal restarts the burst.
        var other = reason == FluxGiveUp.Offline ? FluxGiveUp.OutOfCredits : FluxGiveUp.Offline;
        Assert.False(policy.Restart(other));
        Assert.True(policy.Restart(reason));
        Assert.Equal(TimeSpan.FromSeconds(1.5), policy.Next(true, false));
    }

    [Fact]
    public void ALaneThatStreamsAgainStartsAFreshBurst()
    {
        var policy = SpentBurst();
        policy.Succeeded();
        Assert.Null(policy.GaveUpFor);
        Assert.Equal(TimeSpan.FromSeconds(1.5), policy.Next(true, false));
    }

    [Fact]
    public void FallbackBanners_AreRecognised_OtherWarningsAreNot()
    {
        Assert.True(FluxReconnectPolicy.IsLaneFallbackWarning(
            "Live transcription is unavailable for meeting audio. Choose another transcription model in Settings → Audio & Models."));
        Assert.True(FluxReconnectPolicy.IsLaneFallbackWarning(
            "Live transcription was interrupted for your microphone. Choose another transcription model in Settings → Audio & Models."));
        Assert.False(FluxReconnectPolicy.IsLaneFallbackWarning(
            "You're out of credits, so live captions stopped. Add credits to resume."));
        Assert.False(FluxReconnectPolicy.IsLaneFallbackWarning(null));
    }

    [Fact]
    public void Rejoin_BringsOnlyAFallenBackLaneBack_AndLeavesItOnBatchUntilConnected()
    {
        var tracker = new FluxLaneTracker();
        tracker.Begin([SpeakerLabel.Candidate, SpeakerLabel.Interviewer]);
        Assert.True(tracker.MarkConnected(SpeakerLabel.Candidate));
        Assert.True(tracker.MarkConnected(SpeakerLabel.Interviewer));

        Assert.False(tracker.Rejoin(SpeakerLabel.Interviewer)); // still streaming
        Assert.True(tracker.Drop(SpeakerLabel.Interviewer));
        Assert.True(tracker.AnyFallenBack);

        Assert.True(tracker.Rejoin(SpeakerLabel.Interviewer));
        Assert.False(tracker.AnyFallenBack);
        Assert.True(tracker.IsRequired(SpeakerLabel.Interviewer));
        Assert.False(tracker.IsLive(SpeakerLabel.Interviewer)); // batch keeps the audio while it connects
        Assert.True(tracker.IsLive(SpeakerLabel.Candidate));    // the other lane was never touched

        Assert.True(tracker.MarkConnected(SpeakerLabel.Interviewer));
        Assert.True(tracker.IsLive(SpeakerLabel.Interviewer));
        // A failed rejoin falls back again, ready for the next retry.
        Assert.True(tracker.Drop(SpeakerLabel.Interviewer));
        Assert.True(tracker.HasFallenBack(SpeakerLabel.Interviewer));
    }

    [Fact]
    public void Rejoin_IsRefusedWhileTheSocketsAreTornDown()
    {
        var tracker = new FluxLaneTracker();
        tracker.Begin([SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Interviewer);
        tracker.Drop(SpeakerLabel.Interviewer);
        tracker.BeginShutdown();
        Assert.False(tracker.Rejoin(SpeakerLabel.Interviewer));
        tracker.EndShutdown();
        Assert.True(tracker.Rejoin(SpeakerLabel.Interviewer));
    }

    private static FluxReconnectPolicy SpentBurst()
    {
        var policy = new FluxReconnectPolicy();
        for (int i = 0; i < FluxReconnectPolicy.BurstDelays.Length; i++)
        {
            policy.Next(true, false);
            policy.Release();
        }
        return policy;
    }
}
