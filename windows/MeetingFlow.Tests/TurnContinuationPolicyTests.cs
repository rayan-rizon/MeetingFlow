using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>macOS parity: <c>TurnContinuationTests</c> (cloud fragments joining one turn).</summary>
public sealed class TurnContinuationPolicyTests
{
    [Fact]
    public void FragmentResumedRightAfterTheCommitJoins() =>
        Assert.True(TurnContinuationPolicy.Continues(null, onsetAfterPreviousCommit: 0.8, commitGap: 2, totalWords: 4));

    [Fact]
    public void LaterSpeechIsATurnOfItsOwn() =>
        Assert.False(TurnContinuationPolicy.Continues(null, onsetAfterPreviousCommit: 2, commitGap: 3, totalWords: 4));

    [Fact]
    public void ProviderPauseDecidesOnALaggingLane()
    {
        // Ten seconds behind: the onset is clamped to the previous commit, but
        // the provider clock still sees the pause.
        Assert.False(TurnContinuationPolicy.Continues(5.4, onsetAfterPreviousCommit: 0, commitGap: 12, totalWords: 9));
        Assert.True(TurnContinuationPolicy.Continues(0.6, onsetAfterPreviousCommit: 0, commitGap: 12, totalWords: 9));
        // "Recently?" → "The Jamuna River?" measured 1.32s on Soniox.
        Assert.True(TurnContinuationPolicy.Continues(1.32, onsetAfterPreviousCommit: 0, commitGap: 2, totalWords: 4));
    }

    [Fact]
    public void WithoutProviderClockLateCommitsStayApart() =>
        Assert.False(TurnContinuationPolicy.Continues(null, onsetAfterPreviousCommit: 0, commitGap: 12, totalWords: 3));

    [Fact]
    public void WordLimitStopsAMonologueBecomingOneTurn() =>
        Assert.False(TurnContinuationPolicy.Continues(0.2, 0, 1, TurnContinuationPolicy.MaxWords + 1));

    [Fact]
    public void SonioxRelayFrameCarriesItsSpeechTiming()
    {
        var ended = DeepgramFluxProtocol.Parse(
            """{"type":"TurnInfo","event":"EndOfTurn","transcript":"Recently?","speech_start":4.0,"speech_end":4.6}""");
        Assert.Equal((4.0, 4.6), (ended!.SpeechStart, ended.SpeechEnd));
    }

    [Fact]
    public void FluxAudioWindowIsNotSpeechTiming()
    {
        // Flux windows include the silence: every turn starts where the last ended.
        var ended = DeepgramFluxProtocol.Parse(
            """{"type":"TurnInfo","event":"EndOfTurn","transcript":"Why?","audio_window_start":8.2,"audio_window_end":9.9}""");
        Assert.Null(ended!.SpeechStart);
    }

    [Fact]
    public void NovaTurnEndCarriesItsWordsSpanAcrossSegments()
    {
        var parser = new NovaTranscriptAssembler();
        parser.Parse("""{"type":"Results","is_final":true,"speech_final":false,"channel":{"alternatives":[{"transcript":"So tell me,","words":[{"word":"so","start":4.1,"end":4.3},{"word":"me","start":4.6,"end":4.9}]}]}}""");
        var ended = parser.Parse("""{"type":"Results","is_final":true,"speech_final":true,"channel":{"alternatives":[{"transcript":"how?","words":[{"word":"how","start":5.4,"end":5.7}]}]}}""");
        Assert.Equal((4.1, 5.7), (ended!.SpeechStart, ended.SpeechEnd));
        // The next turn measures from its own words, not the last turn's.
        var next = parser.Parse("""{"type":"Results","is_final":true,"speech_final":true,"channel":{"alternatives":[{"transcript":"Why?","words":[{"word":"why","start":12.0,"end":12.3}]}]}}""");
        Assert.Equal(12.0, next!.SpeechStart);
    }

    [Theory]
    [InlineData("Hi. Thanks.", "Thanks for joining.", "Hi. Thanks for joining.")]
    [InlineData("Thanks.", "Thanks for joining.", "Thanks for joining.")]
    [InlineData("Recently?", "The Jamuna River?", "Recently? The Jamuna River?")]
    [InlineData("Tell me about", "me about yourself.", "Tell me about yourself.")]
    [InlineData("I said no.", "Really, no.", "I said no. Really, no.")]
    public void WordRepeatedAcrossTheSeamIsKeptOnce(string earlier, string addition, string expected) =>
        Assert.Equal(expected, TurnContinuationPolicy.JoinedText(earlier, addition));
}
