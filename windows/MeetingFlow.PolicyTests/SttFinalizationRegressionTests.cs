using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class SttFinalizationRegressionTests
{
    [Fact]
    public void DetectorNoiseCannotHoldACompletedReplyButAnotherFinalCan()
    {
        var turn = new TranscriptTurnCoordinator();
        turn.Confirm(new("I am working.", 0.9f, "en"));
        turn.SetSpeechActive(true);
        long next = turn.BeginFinal();
        Assert.True(turn.RequestCommit(detectorOnlySpeech: true).WasDeferred);
        turn.CompleteFinal(next, new("", 0.9f, "en"));
        var committed = turn.RequestCommit(detectorOnlySpeech: true);
        Assert.Equal("I am working.", committed.Text);
        Assert.False(turn.RequestCommit(detectorOnlySpeech: true).HasText);
    }

    [Fact]
    public void RecognizedContinuationStillDefersTheReply()
    {
        var turn = new TranscriptTurnCoordinator();
        turn.Confirm(new("I am working.", 0.9f, "en"));
        turn.SetSpeechActive(true);
        Assert.True(turn.RequestCommit().WasDeferred);
        Assert.Equal("I am working.", turn.ConfirmedText);
    }

    [Fact]
    public void AttributionHoldKeepsTheVisibleAnswerUntilCommit()
    {
        var now = DateTimeOffset.UnixEpoch;
        var lane = new LiveTranscriptLane();
        var turn = new TranscriptTurnCoordinator();
        lane.Update("I am working.", true, now);
        turn.Confirm(new("I am working.", 0.9f, "en"));
        var attempt = turn.RequestCommit();
        turn.Restore(attempt); // attribution needs the other lane's final
        lane.Update(turn.ConfirmedText, false, now);
        lane.Tick(now.AddSeconds(3));
        Assert.Equal("I am working.", lane.Text);
        var final = turn.RequestCommit();
        lane.Commit(final.Text);
        Assert.False(lane.IsVisible);
    }

    [Theory]
    [InlineData(2, 3, 8, false)]
    [InlineData(2, 8, 8, true)]
    [InlineData(8, 9, 8, true)]
    [InlineData(10, 11, 8, false)]
    public void AFinishedSpeakerBurstDoesNotOverlapEveryLaterReply(
        int speakerStart, int speakerEnd, int micStart, bool expected)
    {
        var t = DateTime.UnixEpoch;
        Assert.Equal(expected, SpeakerAttributionPolicy.SpeakerBurstOverlapsMicrophone(new(
            t.AddSeconds(speakerStart), t.AddSeconds(speakerEnd),
            t.AddSeconds(micStart), t.AddSeconds(micStart + 1))));
    }
}
