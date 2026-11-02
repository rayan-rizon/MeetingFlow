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

    [Fact]
    public void NextSentenceJoinsAcrossAVoiceFlipButAReplyDoesNot()
    {
        // "I think you should quit this as soon as possible." after the questions, 0.48s later.
        Assert.True(TurnContinuationPolicy.JoinsAcrossVoices(0.48, TurnContinuationPolicy.IsShortReply(10, false)));
        Assert.True(TurnContinuationPolicy.JoinsAcrossVoices(0.66, TurnContinuationPolicy.IsShortReply(5, true)));
        Assert.False(TurnContinuationPolicy.JoinsAcrossVoices(1.3, false));
        Assert.False(TurnContinuationPolicy.JoinsAcrossVoices(null, false));
        Assert.False(TurnContinuationPolicy.JoinsAcrossVoices(0.3, TurnContinuationPolicy.IsShortReply(3, false)));
    }

    private static string[] Words(string text) =>
        text.ToLowerInvariant().Split(text.Where(c => !char.IsLetterOrDigit(c)).Distinct().ToArray(),
            StringSplitOptions.RemoveEmptyEntries);

    [Fact]
    public void TheSameSpeechCapturedTwiceIsARepeat()
    {
        var full = Words("What's your name? What's your plan for tomorrow? I think you should quit this as soon as possible.");
        Assert.True(TurnContinuationPolicy.IsRepeatedCapture(full,
            Words("What's your plan for tomorrow? I think you quit this as soon as possible.")));
        // Repeating an earlier line and going on adds words: it stands.
        Assert.False(TurnContinuationPolicy.IsRepeatedCapture(Words("What's your plan for tomorrow?"), full));
        Assert.False(TurnContinuationPolicy.IsRepeatedCapture(
            Words("What's your plan for tomorrow?"), Words("What's your plan for next week?")));
        Assert.False(TurnContinuationPolicy.IsRepeatedCapture(Words("Why?"), Words("Why?")));
    }

    [Theory]
    [InlineData("What tools did you use for the backend?", "What tools did you use for the frontend?")]
    [InlineData("How would you scale it to ten thousand users?", "How would you scale it to ten million users?")]
    [InlineData("Why did you leave your last job?", "Why did you join your last job?")]
    [InlineData("Which database did you pick for the orders service?", "Which database did you pick for the billing service?")]
    public void AQuestionWithOneWordSwappedIsNotARepeat(string earlier, string incoming) =>
        Assert.False(TurnContinuationPolicy.IsRepeatedCapture(Words(earlier), Words(incoming)));

    [Theory]
    [InlineData("What is your plan for the thread pool today?", "What is your plan for the threat pool today?")]
    [InlineData("How do you keep the cache warm between requests?", "How do you keep the cash warm between requests?")]
    [InlineData("How do you deploy Kubernetes workloads across several regions at once without any downtime for users?", "How do you deploy kuber netes workloads across several regions at once without any downtime for users?")]
    [InlineData("Tell me about a time you led a project", "Tell me about the time you led a project")]
    [InlineData("Okay, so what tools did you use for the backend?", "What tools did you use for the backend?")]
    [InlineData("What tools did you use for the backend?", "What tools did you use for the backend please?")]
    public void ARecognitionVariantOfTheSameWordsIsStillARepeat(string earlier, string incoming) =>
        Assert.True(TurnContinuationPolicy.IsRepeatedCapture(Words(earlier), Words(incoming)));

    [Fact]
    public void AnswerWaitsOnlyWhileTheSpeakerIsStillTalking()
    {
        Assert.Equal(TurnContinuationPolicy.Hold.Wait, TurnContinuationPolicy.HoldDecision(false, false, 0.2));
        Assert.Equal(TurnContinuationPolicy.Hold.Answer, TurnContinuationPolicy.HoldDecision(false, false, TurnContinuationPolicy.HoldGrace));
        Assert.Equal(TurnContinuationPolicy.Hold.Wait, TurnContinuationPolicy.HoldDecision(true, true, 2.5));
        Assert.Equal(TurnContinuationPolicy.Hold.Answer, TurnContinuationPolicy.HoldDecision(false, true, TurnContinuationPolicy.HoldWordsDeadline));
        Assert.Equal(TurnContinuationPolicy.Hold.Answer, TurnContinuationPolicy.HoldDecision(true, false, TurnContinuationPolicy.HoldLimit));
        // Sound still going: the next sentence's words come back late.
        Assert.Equal(TurnContinuationPolicy.Hold.Wait, TurnContinuationPolicy.HoldDecision(false, true, 1.5, soundingNow: true));
        Assert.Equal(TurnContinuationPolicy.Hold.Answer, TurnContinuationPolicy.HoldDecision(false, true, TurnContinuationPolicy.HoldSoundDeadline, soundingNow: true));
    }

    [Fact]
    public void ContinuedTurnsAnswerReplacesTheHalfAnswerOnly()
    {
        var turn = System.Guid.NewGuid();
        var half = System.Guid.NewGuid();
        var last = (turn, "What's your name?", half);
        Assert.Equal(half, TurnContinuationPolicy.SupersededAnswer(last, turn, "What's your name? And where are you from?"));
        Assert.Null(TurnContinuationPolicy.SupersededAnswer(last, turn, "What's your name?"));
        Assert.Null(TurnContinuationPolicy.SupersededAnswer(last, System.Guid.NewGuid(), "Why us?"));
    }

    [Fact]
    public void MicCopyOfASplitQuestionIsSpeakerEcho()
    {
        var speaker = new[] { "What's your name?", "And where are you from?" };
        Assert.True(SpeakerAttributionPolicy.IsWhollySpeakerBleed("What's your name? And where are you from?", speaker));
        Assert.False(SpeakerAttributionPolicy.IsWhollySpeakerBleed("What's your name? I'm Rayan from Dhaka.", speaker));
        Assert.True(SpeakerAttributionPolicy.IsSpeakerEchoFragment("from.", speaker));
        Assert.False(SpeakerAttributionPolicy.IsSpeakerEchoFragment("Dhaka.", speaker));
        Assert.False(SpeakerAttributionPolicy.IsSpeakerEchoFragment("Yes, I can hear you.", new[] { "Can you hear me okay?" }));
    }

    [Fact]
    public void EchoWaitsForTheLaggingSpeakerLaneEvenWhenLoud()
    {
        SpeakerAttributionPolicy.HoldContext Context(double elapsed, bool echo) => new(
            true, false, false, MicClearlyDominant: true, false, TextDistinctFromSpeaker: true, true, false, elapsed, echo);
        Assert.True(SpeakerAttributionPolicy.ShouldHoldCandidateAttribution(Context(0.5, true)));
        Assert.False(SpeakerAttributionPolicy.ShouldHoldCandidateAttribution(Context(6, true)));
        Assert.False(SpeakerAttributionPolicy.ShouldHoldCandidateAttribution(Context(0.5, false)));
    }

    [Fact]
    public void LiveLaneRetiresOnAContinuationAndOnARewrittenFinal()
    {
        var now = System.DateTimeOffset.UtcNow;
        var lane = new LiveTranscriptLane();
        lane.Update("And where are you from", true, now);
        lane.Commit("What's your name? And where are you from?");
        Assert.False(lane.IsVisible);

        lane.Update("So basically I led the migration", true, now);
        // Words rewritten; the turn's audio began before the line showed.
        lane.Commit("Basically, I led a migration of our payments service.", now.AddSeconds(-0.8));
        Assert.False(lane.IsVisible);

        lane.Update("And then we moved to Kafka", true, now);
        lane.Commit("Yes, I can hear you.", now.AddSeconds(-40));
        Assert.True(lane.IsVisible);
    }

    [Theory]
    [InlineData("Tell me about your experience with", true)]
    [InlineData("If you had to choose between speed and correctness,", true)]
    [InlineData("And then we\u2026", true)]
    [InlineData("What would you do if...", true)]
    [InlineData("What's your name?", false)]
    [InlineData("Go ahead.", false)]
    [InlineData("He said \"yes.\"", false)]
    [InlineData("\u4F60\u597D\u3002", false)]
    [InlineData("  ", false)]
    [InlineData("Tell me about your experience with.", true)]
    [InlineData("I'd love to.", false)]
    [InlineData("I like that.", false)]
    [InlineData("What are you talking about?", false)]
    public void UnfinishedSentenceMatchesTheRustRule(string text, bool unfinished)
        => Assert.Equal(unfinished, TurnContinuationPolicy.IsUnfinished(text));

    [Fact]
    public void UnfinishedTurnJoinsAcrossAThinkingPause()
    {
        Assert.True(TurnContinuationPolicy.Continues(2.6, 0, 6, 10, previousUnfinished: true));
        Assert.True(TurnContinuationPolicy.Continues(null, 2.2, 4.4, 10, previousUnfinished: true));
        Assert.False(TurnContinuationPolicy.Continues(3.4, 0, 6, 10, previousUnfinished: true));
        Assert.False(TurnContinuationPolicy.Continues(2.0, 0, 6, 10, previousUnfinished: false));
        Assert.False(TurnContinuationPolicy.Continues(1.0, 0, 1, 130, previousUnfinished: true));
    }

    [Fact]
    public void UnfinishedQuestionWaitsForQuietBeforeItIsAnswered()
    {
        var wait = TurnContinuationPolicy.Hold.Wait;
        var answer = TurnContinuationPolicy.Hold.Answer;
        // Past the 0.6s grace a finished question is answered; an unfinished one waits for 3s of quiet.
        Assert.Equal(answer, TurnContinuationPolicy.HoldDecision(false, false, 1.0));
        Assert.Equal(wait, TurnContinuationPolicy.HoldDecision(false, false, 1.0, unfinished: true, quietFor: 2.6));
        Assert.Equal(answer, TurnContinuationPolicy.HoldDecision(false, false, 1.0, unfinished: true, quietFor: 3.0));
        // Its rest arriving keeps it waiting past the usual limit, up to its own.
        Assert.Equal(wait, TurnContinuationPolicy.HoldDecision(true, true, 6, unfinished: true, quietFor: 0));
        Assert.Equal(answer, TurnContinuationPolicy.HoldDecision(true, true, 10, unfinished: true, quietFor: 0));
        // Sound that never becomes words releases it at the usual limit.
        Assert.Equal(answer, TurnContinuationPolicy.HoldDecision(false, true, 4, true, unfinished: true, quietFor: 0));
    }
}
