using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public class LiveTranscriptLaneTests
{
    [Fact]
    public void ActivityAloneDoesNotCreateAnEmptyBubble()
    {
        var lane = new LiveTranscriptLane();
        lane.Update("", true, DateTimeOffset.UnixEpoch);
        Assert.False(lane.IsVisible);
    }

    [Fact]
    public void EmptyFramesHoldWordsUntilActivityEndsAndLingerExpires()
    {
        var lane = new LiveTranscriptLane();
        var now = DateTimeOffset.UnixEpoch;
        lane.Update("I built the service", true, now);
        lane.Update("", true, now);
        lane.Tick(now.AddSeconds(10));
        Assert.Equal("I built the service", lane.Text);
        lane.Update("", false, now);
        lane.Update("", false, now.AddMilliseconds(600)); // must not extend the deadline
        lane.Tick(now.AddMilliseconds(649));
        Assert.True(lane.IsVisible);
        lane.Tick(now.AddMilliseconds(650));
        Assert.False(lane.IsVisible);
    }

    [Fact]
    public void NewWordsCancelPendingRetirement()
    {
        var lane = new LiveTranscriptLane();
        var now = DateTimeOffset.UnixEpoch;
        lane.Update("I built the", true, now);
        lane.Update("", false, now);
        lane.Update("I built the service", true, now.AddMilliseconds(500));
        lane.Tick(now.AddSeconds(1));
        Assert.Equal("I built the service", lane.Text);
    }

    [Theory]
    [InlineData("We shipped the service", "We shipped the service yesterday.", true)]
    [InlineData("We shipped the service quickly", "We shipped the service safely", true)]
    [InlineData("We shipped the service", "How did you measure that?", false)]
    [InlineData("Yes", "Yes, that is right", true)]
    public void OnlyMatchingFinalsRetireDrafts(string draft, string final, bool shouldRetire)
    {
        var lane = new LiveTranscriptLane();
        lane.Update(draft, true, DateTimeOffset.UnixEpoch);
        lane.Commit(final);
        Assert.Equal(!shouldRetire, lane.IsVisible);
    }

    [Fact]
    public void CandidateAndInterviewerLanesAreIndependentAndResettable()
    {
        var candidate = new LiveTranscriptLane();
        var interviewer = new LiveTranscriptLane();
        candidate.Update("I built the service", true, DateTimeOffset.UnixEpoch);
        interviewer.Update("Tell me about that", true, DateTimeOffset.UnixEpoch);
        interviewer.Commit("Tell me about that service");
        Assert.True(candidate.IsVisible);
        candidate.Reset();
        Assert.False(candidate.IsVisible);
        Assert.False(candidate.IsPendingHide);
    }
}
