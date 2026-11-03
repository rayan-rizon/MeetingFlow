using System;
using System.Linq;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// Mirrors macOS AttributionArbiterTests: each mic segment is judged by when its
/// audio ran. The rules that call Rust need the native core next to the tests.
public sealed class SpeakerEchoAttributionTests
{
    private static readonly DateTime Start = new(2026, 10, 31, 12, 0, 0, DateTimeKind.Utc);
    private static DateTime At(double seconds) => Start.AddSeconds(seconds);

    private static AttributionArbiter SpeakerSoundedFrom(params (double From, double To)[] stretches)
    {
        var arbiter = new AttributionArbiter();
        foreach (var (from, to) in stretches)
            for (double t = from; t <= to; t += 0.3) arbiter.HearSpeakerSound(At(t));
        return arbiter;
    }

    // Per-segment bleed, by audio time

    [Fact]
    public void MicAudioInTheSpeakersPauseIsNotTheirEcho()
    {
        var arbiter = SpeakerSoundedFrom((0.8, 2.3), (6.2, 10.1));

        Assert.True(arbiter.MicAudioOverlapsSpeaker(At(0.6), At(2.4)));   // the echo of the first line
        Assert.False(arbiter.MicAudioOverlapsSpeaker(At(2.0), At(5.2)));  // a reply that clips the last word
        Assert.True(arbiter.MicAudioOverlapsSpeaker(At(8), At(8.5)));     // a short echo fragment
        Assert.False(arbiter.MicAudioOverlapsSpeaker(At(11), At(13.5)));  // a reply after they stopped
    }

    [Fact]
    public void ResettingForgetsTheSpeakersSound()
    {
        var arbiter = SpeakerSoundedFrom((1, 1));
        arbiter.Reset();
        Assert.False(arbiter.MicAudioOverlapsSpeaker(At(0), At(2)));
    }

    [Fact]
    public void AReplyInSilenceKeepsTheWordsItSharesWithTheSpeaker()
    {
        const string line = "Can you hear me okay?";
        var judgement = SpeakerAttributionPolicy.JudgeMicFinal(line, couldBeBleed: false, systemAudioEnabled: true, new[] { line });
        Assert.False(judgement.IsEcho);
        Assert.Equal(line, judgement.Text);
    }

    [Fact]
    public void WordsFromAudioClearOfTheSpeakerEndTheTurnsClaimToBeBleed()
    {
        Assert.True(SpeakerAttributionPolicy.CandidateTurnCouldBeSpeakerBleed(true, true, true));
        Assert.False(SpeakerAttributionPolicy.CandidateTurnCouldBeSpeakerBleed(
            true, true, true, holdsSpeechClearOfSpeaker: true));
    }

    /// Whisper can deliver a mic segment 15s after its audio ran. The speaker's
    /// sentence from that moment must still be there to compare it with.
    [Fact]
    public void LateMicFinalStillFindsTheSpeakerLineOfItsOwnTime()
    {
        var arbiter = new AttributionArbiter();
        arbiter.RecordSpeakerFinal("Can you hear me okay?", At(2.7));
        arbiter.RecordSpeakerFinal("I think we should delay the launch by a week.", At(9.4));
        arbiter.RecordSpeakerFinal("What do you think?", At(11));

        Assert.Contains("Can you hear me okay?", arbiter.SpeakerTexts("", "", At(2.5)));
        Assert.Equal(
            AttributionArbiter.MicFinalVerdict.RepeatsSpeakerFinal,
            arbiter.RecordMicFinal("Can you hear me okay?", At(2.5), couldBeBleed: true));
    }

    [Fact]
    public void SpeakerFinalsLast30SecondsAndTheNewest12()
    {
        var arbiter = new AttributionArbiter();
        arbiter.RecordSpeakerFinal("old line", At(0));
        arbiter.RecordSpeakerFinal("newer line", At(29));
        Assert.Contains("old line", arbiter.SpeakerFinalsAround(At(1)));

        arbiter.RecordSpeakerFinal("newest line", At(31));
        Assert.DoesNotContain("old line", arbiter.SpeakerFinalsAround(At(1)));

        for (int i = 0; i < 14; i++) arbiter.RecordSpeakerFinal($"line {i}", At(40 + i * 0.5));
        var texts = arbiter.SpeakerTexts("still talking", " ", At(44));
        Assert.Equal("still talking", texts[0]);
        Assert.Equal(
            new[] { "line 13" }.Concat(Enumerable.Range(2, 12).Select(i => $"line {i}")),
            texts.Where(text => text.StartsWith("line")));
        Assert.Equal(new[] { "line 13" }, arbiter.SpeakerTexts("", "", At(60)));
        Assert.Equal(new[] { "open turn", "line 13" }, arbiter.ProvenSpeakerTexts("open turn"));
    }

    // Closing the turn at an echo segment and across a pause

    [Theory]
    [InlineData("What's your name? And where are you from?")]
    [InlineData("from.")]
    public void AnEchoSegmentIsDroppedWhole(string echo)
    {
        var judgement = SpeakerAttributionPolicy.JudgeMicFinal(
            echo, couldBeBleed: true, systemAudioEnabled: true, new[] { "What's your name?", "And where are you from?" });
        Assert.True(judgement.IsEcho);
    }

    [Fact]
    public void AnEarlyCloseCommitsPastSpeechAndFinalsThatBelongToTheNextTurn()
    {
        var turn = new TurnFinalization();
        turn.CompleteFinal(turn.BeginFinal(), new FinalTranscriptResult("My first reply.", 0.9f, "en"));
        turn.SetSpeechActive(true);
        long running = turn.BeginFinal();

        Assert.True(turn.RequestCommit().WasDeferred);
        Assert.Equal("My first reply.", turn.RequestCommit(new() { ClosedEarly = true }).Text);

        turn.CompleteFinal(running, new FinalTranscriptResult("My second reply.", 0.9f, "en"));
        turn.SetSpeechActive(false);
        Assert.Equal("My second reply.", turn.RequestCommit().Text);
    }

    [Fact]
    public void FinalsAreReleasedInCaptureOrderForJudging()
    {
        var turn = new TurnFinalization();
        long first = turn.BeginFinal();
        long second = turn.BeginFinal();

        var applied = new List<string>();
        string Apply(FinalTranscriptResult final) { applied.Add(final.Text); turn.Confirm(final); return final.Text; }
        Assert.Equal("", turn.ApplyFinal(second, new FinalTranscriptResult("two", 0.9f, "en"), Apply).NewlyConfirmedText);
        Assert.Equal("one two", turn.ApplyFinal(first, new FinalTranscriptResult("one", 0.9f, "en"), Apply).NewlyConfirmedText);
        Assert.Equal(new[] { "one", "two" }, applied);
        Assert.Equal("one two", turn.ConfirmedText);
    }

    [Fact]
    public void AudioSpanComesFromTheSegmentsEnd()
    {
        var final = new FinalTranscriptResult("text", 0.9f, "en", DurationSeconds: 3) { AudioEnd = At(10) };
        Assert.Equal(At(7), final.AudioStart);
        Assert.Null(new FinalTranscriptResult("live lane", 0.9f, "en", 3).AudioStart);
    }

    [Theory]
    [InlineData(1.21, true)]
    [InlineData(1.2, false)]
    [InlineData(0.4, false)]
    public void APauseOver1Point2SecondsEndsTheTurn(double gap, bool ends)
    {
        Assert.Equal(ends, SpeakerAttributionPolicy.PauseEndsTurn(At(10), At(10 + gap)));
    }

    [Fact]
    public void TheFirstSegmentHasNoPauseBeforeIt()
    {
        Assert.False(SpeakerAttributionPolicy.PauseEndsTurn(null, At(10)));
    }

    // Rollbacks that keep the user's own words

    [Fact]
    public void TheSpeakersSentencesGoAndTheUsersStay()
    {
        string? own = SpeakerAttributionPolicy.TextWithoutSpeakerBleed(
            "Can you hear me okay? Okay, thank you very much.", new[] { "Can you hear me okay?" });
        Assert.Equal("Okay, thank you very much.", own);
    }

    [Fact]
    public void NothingLeftOrNothingRemovedIsNotAResidual()
    {
        var speaker = new[] { "What's your name?", "And where are you from?" };
        Assert.Null(SpeakerAttributionPolicy.TextWithoutSpeakerBleed("What's your name? And where are you from?", speaker));
        Assert.Null(SpeakerAttributionPolicy.TextWithoutSpeakerBleed("I enjoy building things. I like teams.", speaker));
    }

    [Fact]
    public void ACutLineComesBackAsTheUsersWordsOnly()
    {
        var judgement = SpeakerAttributionPolicy.JudgeMicFinal(
            "Can you hear me okay? Okay, thank you very much.",
            couldBeBleed: true,
            systemAudioEnabled: true,
            new[] { "Can you hear me okay?" });
        Assert.False(judgement.IsEcho);
        Assert.True(judgement.IsBleedResidual);
        Assert.Equal("Okay, thank you very much.", judgement.Text);
    }

    [Fact]
    public void ARollbackTakesOnlyTheTrailingLine()
    {
        var turn = new TurnFinalization();
        turn.Confirm(new FinalTranscriptResult("My own answer.", 0.9f, "en", 2));
        turn.Confirm(new FinalTranscriptResult("Can you hear me okay?", 0.8f, "en", 1));

        Assert.True(turn.RemoveTrailing("Can you hear me okay?"));
        Assert.Equal("My own answer.", turn.ConfirmedText);
    }

    [Fact]
    public void ARollbackOfALineAlreadyCommittedIsANoOp()
    {
        var turn = new TurnFinalization();
        turn.Confirm(new FinalTranscriptResult("Can you hear me okay?", 0.8f, "en"));
        turn.RequestCommit();
        turn.Confirm(new FinalTranscriptResult("My next answer.", 0.9f, "en"));

        Assert.False(turn.RemoveTrailing("Can you hear me okay?"));
        Assert.Equal("My next answer.", turn.ConfirmedText);
    }

    /// The mic's line was split on the speaker's first sentence while their second
    /// was still on its way; the tail is theirs once it lands.
    [Fact]
    public void AResidualIsRolledBackOnlyByACloseSpeakerFinal()
    {
        var arbiter = new AttributionArbiter();
        Assert.Equal(
            AttributionArbiter.MicFinalVerdict.Kept,
            arbiter.RecordMicFinal("What do you think?", At(10), couldBeBleed: true, isBleedResidual: true));
        Assert.Null(arbiter.RecordSpeakerFinal("Do you think about it much?", At(10.5)));
        Assert.Equal("What do you think?", arbiter.RecordSpeakerFinal("What do you think?", At(11)));
    }

    // An unsure live guess over an empty final

    [Theory]
    [InlineData("You're being okay.", "", false, 0, true)]   // the final found nothing: the guess goes
    [InlineData("You're being okay.", "", true, 0, true)]    // voice detector held open with no words
    [InlineData("You're being", "You're being", true, 0, false)] // still being said
    [InlineData("You're being okay.", "", false, 1, false)]  // another final is on its way
    [InlineData(" ", "", false, 0, false)]
    public void AGuessTheFinalTookBackLeavesTheLiveRow(string live, string hypothesis, bool speaking, int pending, bool clears)
    {
        Assert.Equal(clears, SpeakerAttributionPolicy.ShouldClearStaleLiveText(live, hypothesis, speaking, pending));
    }

    // Speaker burst stamping

    /// A relay that opens 7s late delivers the first question after the reply to
    /// it was spoken. It keeps its own burst, not the newest one.
    [Fact]
    public void ALaneThatIsBehindStampsItsTurnsInOrder()
    {
        var arbiter = new AttributionArbiter();
        arbiter.HearSpeakerBurst(At(0.5));
        arbiter.HearSpeakerBurst(At(6));

        var first = arbiter.OldestUnclaimedBurst(At(8), At(6));
        Assert.Equal(At(0.5), first);
        arbiter.ClaimSpeakerBursts(first!.Value);

        Assert.Null(arbiter.OldestUnclaimedBurst(At(10), At(6)));
    }

    [Fact]
    public void ABurstNoTurnCameFromIsForgotten()
    {
        var arbiter = new AttributionArbiter();
        arbiter.HearSpeakerBurst(At(0));
        arbiter.HearSpeakerBurst(At(30));
        Assert.Null(arbiter.OldestUnclaimedBurst(At(31), At(30)));
    }

    // REPLY_OPENERS, from the regenerated bindings

    [Theory]
    [InlineData("Yes, I can hear you.", "Can you hear me okay?", true)]
    [InlineData("Yes. I can hear you.", "Can you hear me okay?", true)]
    [InlineData("Yes, can you hear me?", "Yes, can you hear me okay?", false)]
    [InlineData("Can you hear me yes?", "Can you hear me okay?", false)]
    public void ALineOpeningWithAReplyWordTheSpeakerNeverUsedIsNotEcho(string mic, string speaker, bool distinct)
    {
        Assert.Equal(distinct, SpeakerAttributionPolicy.IsDistinctReply(mic, speaker));
    }

    [Fact]
    public void AReplyThatReusesTheQuestionsWordsDoesNotMatchIt()
    {
        var speaker = new[] { "Can you hear me okay?" };
        Assert.False(SpeakerAttributionPolicy.CandidateTextMatchesSpeaker("Yes, I can hear you.", speaker, isEnglish: true));
        Assert.True(SpeakerAttributionPolicy.CandidateTextMatchesSpeaker("Can you hear me okay", speaker, isEnglish: true));
        Assert.False(SpeakerAttributionPolicy.IsCopy("Yes, I can hear you.", "Can you hear me okay?"));
    }

    [Fact]
    public void AReplySentenceSurvivesTheSentenceSplit()
    {
        const string line = "Can you hear me okay? Yes, I can hear you.";
        var speaker = new[] { "Can you hear me okay?" };
        Assert.False(SpeakerAttributionPolicy.IsWhollySpeakerBleed(line, speaker));
        Assert.Equal("Yes, I can hear you.", SpeakerAttributionPolicy.TextWithoutSpeakerBleed(line, speaker));
    }
}
