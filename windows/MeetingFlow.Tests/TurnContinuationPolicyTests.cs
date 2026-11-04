using MeetingFlow.WinUI.Services;
using uniffi.meeting_flow_core;
using Xunit;
using CoreSpeakerLabel = uniffi.meeting_flow_core.SpeakerLabel;

namespace MeetingFlow.Tests;

/// <summary>macOS parity: <c>TurnContinuationTests</c> (cloud fragments joining one turn).</summary>
public sealed class TurnContinuationPolicyTests
{
    // Turns as the shared core reads them. The previous turn was added at 0;
    // the incoming turn's onset is its time, and "now" is when it commits.
    private static AdmissionTurn Turn(string text, double at = 0, double? pause = null, string? voice = null) => new(
        @id: System.Guid.NewGuid().ToString(), @speaker: CoreSpeakerLabel.Interviewer, @text: text, @timeS: at,
        @confidence: 1f, @source: AdmissionSource.SystemAudio, @speakerIdentityId: voice, @pauseBeforeS: pause,
        @latestFragment: null, @latestFragmentS: null);

    private static bool Continues(double? providerPause, double onsetAfterPreviousCommit, double commitGap,
        string previous = "What's your name?", string incoming = "And where are you from?")
        => TurnContinuationPolicy.Continue(
            Turn(previous), Turn(incoming, onsetAfterPreviousCommit, providerPause), 0, commitGap) is not null;

    [Fact]
    public void FragmentResumedRightAfterTheCommitJoins() =>
        Assert.True(Continues(null, onsetAfterPreviousCommit: 0.8, commitGap: 2));

    [Fact]
    public void LaterSpeechIsATurnOfItsOwn() =>
        Assert.False(Continues(null, onsetAfterPreviousCommit: 2, commitGap: 3));

    [Fact]
    public void ProviderPauseDecidesOnALaggingLane()
    {
        // Ten seconds behind: the onset is clamped to the previous commit, but
        // the provider clock still sees the pause.
        Assert.False(Continues(5.4, onsetAfterPreviousCommit: 0, commitGap: 12));
        Assert.True(Continues(0.6, onsetAfterPreviousCommit: 0, commitGap: 12));
        // "Recently?" → "The Jamuna River?" measured 1.32s on Soniox.
        Assert.True(Continues(1.32, onsetAfterPreviousCommit: 0, commitGap: 2, "Recently?", "The Jamuna River?"));
    }

    [Fact]
    public void WithoutProviderClockLateCommitsStayApart() =>
        Assert.False(Continues(null, onsetAfterPreviousCommit: 0, commitGap: 12));

    [Fact]
    public void WordLimitStopsAMonologueBecomingOneTurn()
    {
        string monologue = string.Join(" ", Enumerable.Repeat("word", TurnContinuationPolicy.MaxWords)) + ".";
        Assert.Equal(120, TurnContinuationPolicy.MaxWords);
        Assert.False(Continues(0.2, 0, 1, monologue, "And one more."));
    }

    [Fact]
    public void JoinedTurnKeepsTheSeamWordOnceAndTheLowerConfidence()
    {
        var previous = Turn("Hi. Thanks.") with { @confidence = 0.9f };
        var joined = TurnContinuationPolicy.Continue(previous, Turn("Thanks for joining.", 0.4, 0.4) with { @confidence = 0.7f }, 0, 1);
        Assert.Equal("Hi. Thanks for joining.", joined!.text);
        Assert.Equal(0.7f, joined.confidence);
    }

    [Fact]
    public void OnlyAStreamedLaneOfTheSameSpeakerJoins()
    {
        var mic = Turn("And where are you from?", 0.4, 0.4) with { @source = AdmissionSource.Microphone };
        Assert.Null(TurnContinuationPolicy.Continue(Turn("What's your name?") with { @source = AdmissionSource.Microphone }, mic, 0, 1));
        var candidate = Turn("And where are you from?", 0.4, 0.4) with { @speaker = CoreSpeakerLabel.Candidate };
        Assert.Null(TurnContinuationPolicy.Continue(Turn("What's your name?"), candidate, 0, 1));
        Assert.Null(TurnContinuationPolicy.Continue(Turn("What's your name?"), Turn("And where?", 0.4, 0.4), null, 1));
    }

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
        bool Joins(double? pause, string incoming) => TurnContinuationPolicy.Continue(
            Turn("What's your name? What's your plan for tomorrow?", voice: "s:1"),
            Turn(incoming, 0.3, pause, voice: "s:2"), 0, 1) is not null;
        // "I think you should quit this as soon as possible." after the questions, 0.48s later.
        Assert.True(Joins(0.48, "I think you should quit this as soon as possible."));
        Assert.True(Joins(0.66, "And where are you from?"));
        Assert.False(Joins(1.3, "I think you should quit this as soon as possible."));
        Assert.False(Joins(null, "I think you should quit this as soon as possible."));
        Assert.False(Joins(0.3, "Yes, sure."));
    }

    [Fact]
    public void TheSameSpeechCapturedTwiceIsARepeat()
    {
        var full = "What's your name? What's your plan for tomorrow? I think you should quit this as soon as possible.";
        Assert.True(TurnContinuationPolicy.IsRepeatedCapture(full,
            "What's your plan for tomorrow? I think you quit this as soon as possible."));
        // Repeating an earlier line and going on adds words: it stands.
        Assert.False(TurnContinuationPolicy.IsRepeatedCapture("What's your plan for tomorrow?", full));
        Assert.False(TurnContinuationPolicy.IsRepeatedCapture(
            "What's your plan for tomorrow?", "What's your plan for next week?"));
        Assert.False(TurnContinuationPolicy.IsRepeatedCapture("Why?", "Why?"));
        // Polarity and a new figure were C#-side guards before; the core owns them now.
        Assert.False(TurnContinuationPolicy.IsRepeatedCapture(
            "I think we should delay the launch this quarter", "I don't think we should delay the launch this quarter"));
        Assert.False(TurnContinuationPolicy.IsRepeatedCapture(
            "How would you scale it to more users quickly", "How would you scale it to 10 more users quickly"));
    }

    [Theory]
    [InlineData("What tools did you use for the backend?", "What tools did you use for the frontend?")]
    [InlineData("How would you scale it to ten thousand users?", "How would you scale it to ten million users?")]
    [InlineData("Why did you leave your last job?", "Why did you join your last job?")]
    [InlineData("Which database did you pick for the orders service?", "Which database did you pick for the billing service?")]
    public void AQuestionWithOneWordSwappedIsNotARepeat(string earlier, string incoming) =>
        Assert.False(TurnContinuationPolicy.IsRepeatedCapture(earlier, incoming));

    [Theory]
    [InlineData("What is your plan for the thread pool today?", "What is your plan for the threat pool today?")]
    [InlineData("How do you keep the cache warm between requests?", "How do you keep the cash warm between requests?")]
    [InlineData("How do you deploy Kubernetes workloads across several regions at once without any downtime for users?", "How do you deploy kuber netes workloads across several regions at once without any downtime for users?")]
    [InlineData("Tell me about a time you led a project", "Tell me about the time you led a project")]
    [InlineData("Okay, so what tools did you use for the backend?", "What tools did you use for the backend?")]
    [InlineData("What tools did you use for the backend?", "What tools did you use for the backend please?")]
    public void ARecognitionVariantOfTheSameWordsIsStillARepeat(string earlier, string incoming) =>
        Assert.True(TurnContinuationPolicy.IsRepeatedCapture(earlier, incoming));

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
        const string unfinished = "Tell me about your experience with";
        const string rest = "distributed systems at scale.";
        Assert.True(Continues(2.6, 0, 6, unfinished, rest));
        Assert.True(Continues(null, 2.2, 4.4, unfinished, rest));
        Assert.False(Continues(3.4, 0, 6, unfinished, rest));
        Assert.False(Continues(2.0, 0, 6, "Tell me about your experience.", rest));
        string longUnfinished = string.Join(" ", Enumerable.Repeat("word", 125)) + " with";
        Assert.False(Continues(1.0, 0, 1, longUnfinished, rest));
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
