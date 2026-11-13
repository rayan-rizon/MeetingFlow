using System;
using System.Linq;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// Mirrors the macOS own-voice, stream-clock, stale-draft and echo-reclaim tests
/// (AttributionArbiterTests, StreamClockTests, StaleDraftTests, EchoReclaimTests).
/// The speaker's echo is told from the user by the audio, not the words: their
/// lane may never deliver a sentence the mic transcribed.
public sealed class EchoOwnVoiceTests
{
    private static readonly DateTime T0 = new(2026, 10, 31, 12, 0, 0, DateTimeKind.Utc);
    private static DateTime At(double seconds) => T0.AddSeconds(seconds);
    private const double Chunk = 0.3;
    /// <summary>Speech rises and falls; the echo follows it, a mic behind headphones does not.</summary>
    private static float Level(double t) => (float)(0.06 + 0.06 * Math.Abs(Math.Sin(t * 2.3)));

    private static AttributionArbiter EchoOnly(double from, double duration, float speaker = 0.1f, float echo = 0.02f)
    {
        var arbiter = new AttributionArbiter();
        for (double t = from; t < from + duration; t += Chunk)
        {
            arbiter.HearSpeakerSound(At(t), speaker);
            arbiter.HearMicChunk(echo, isSpeech: true, At(t + 0.05));
        }
        return arbiter;
    }

    // Own voice versus echo

    [Fact]
    public void AMicThatOnlyHeardTheSpeakersEchoHadNoVoiceOfItsOwn()
    {
        var arbiter = EchoOnly(0, 9);
        Assert.False(arbiter.MicHadOwnVoice(At(0)));
    }

    /// macOS LocalSegmentEchoTests (2026-11-02 live replay): with headphones the
    /// first reply talked over the speaker was learned as "the echo level", after
    /// which the user's own voice no longer counted as theirs.
    [Fact]
    public void WithHeadphonesAReplyTalkedOverTheSpeakerIsTheUsers()
    {
        var arbiter = new AttributionArbiter();
        for (double t = 0; t < 6; t += Chunk)
        {
            arbiter.HearSpeakerSound(At(t), Level(t));
            bool talking = t >= 3.5;
            arbiter.HearMicChunk(talking ? 0.12f : 0.003f, isSpeech: talking, At(t + 0.05));
        }
        Assert.True(arbiter.MicHadOwnVoice(At(3.4), At(6)));
        Assert.False(arbiter.MicHadOwnVoice(At(0), At(3.4)));
    }

    [Fact]
    public void ASoftEchoTheVoiceDetectorMissesStillMeansTheRoomEchoes()
    {
        var arbiter = new AttributionArbiter();
        for (double t = 0; t < 7; t += Chunk)
        {
            arbiter.HearSpeakerSound(At(t), Level(t));
            // Real laptop speakers: a fiftieth of the tap's level, too soft for the detector at first.
            arbiter.HearMicChunk(Level(t) / 50, isSpeech: t >= 3.4, At(t + 0.05));
        }
        Assert.False(arbiter.MicHadOwnVoice(At(0)));
    }

    [Fact]
    public void AnEchoHeardFromTheFirstWordStillCountsAsEcho()
    {
        // Laptop speakers: the mic hears the speaker from the start, so the room
        // is learned as echoing and the echo is not mistaken for the user.
        var arbiter = EchoOnly(0, 9);
        arbiter.HearSpeakerSound(At(9), 0.1f);
        arbiter.HearMicChunk(0.025f, true, At(9.05));
        Assert.False(arbiter.MicHadOwnVoice(At(0)));
    }

    [Fact]
    public void SpeechOnTheMicAfterTheSpeakerStoppedIsTheUsers()
    {
        var arbiter = EchoOnly(0, 9);
        arbiter.HearMicChunk(0.08f, true, At(11));
        Assert.True(arbiter.MicHadOwnVoice(At(0)));
        Assert.False(arbiter.MicHadOwnVoice(At(12)));
    }

    [Fact]
    public void AVoiceLouderThanTheEchoOverTheSpeakerIsTheUsersToo()
    {
        var arbiter = EchoOnly(0, 4);
        arbiter.HearSpeakerSound(At(4), 0.1f);
        arbiter.HearMicChunk(0.09f, true, At(4.05));
        Assert.True(arbiter.MicHadOwnVoice(At(3)));
        Assert.False(arbiter.MicHadOwnVoice(At(5)));
    }

    [Fact]
    public void AnEchoThatSwellsALittleIsStillEcho()
    {
        var arbiter = EchoOnly(0, 4);
        arbiter.HearSpeakerSound(At(4), 0.1f);
        arbiter.HearMicChunk(0.035f, true, At(4.05));
        Assert.False(arbiter.MicHadOwnVoice(At(0)));
    }

    [Fact]
    public void RoomNoiseTheVoiceDetectorIgnoredIsNotAVoice()
    {
        var arbiter = new AttributionArbiter();
        arbiter.HearMicChunk(0.05f, false, At(20));
        Assert.False(arbiter.MicHadOwnVoice(At(0)));
    }

    [Fact]
    public void TheUsersVoiceBeginsWhereTheMicFirstRodeAboveTheEcho()
    {
        var arbiter = EchoOnly(0, 4);
        arbiter.HearSpeakerSound(At(4), 0.1f);
        arbiter.HearMicChunk(0.09f, true, At(4.05));
        arbiter.HearSpeakerSound(At(4.3), 0.1f);
        arbiter.HearMicChunk(0.09f, true, At(4.35));
        Assert.Equal(At(4.05), arbiter.FirstOwnVoice(At(0)));
        Assert.Null(arbiter.FirstOwnVoice(At(5)));
        Assert.Null(arbiter.FirstOwnVoice(At(5), At(9)));
    }

    // Where a turn began

    [Fact]
    public void AStreamedTurnCannotHaveBegunBeforeItsOwnWordsDid()
    {
        var ended = At(120);
        var earliest = AttributionArbiter.EarliestStreamedOnset(ended, 3);
        Assert.Equal(ended.AddSeconds(-(3 + AttributionArbiter.StreamedOnsetLagAllowance)), earliest);
        Assert.True(earliest > At(0));
        Assert.True(AttributionArbiter.EarliestStreamedOnset(ended, 40) < At(80));
    }

    [Fact]
    public void RepliesAfterAnEchoStartWhenTheEchoEnded()
    {
        var arbiter = new AttributionArbiter();
        for (double t = 10; t < 16; t += Chunk) arbiter.HearSpeakerSound(At(t), 0.05f);
        Assert.InRange((arbiter.OnsetAfterEcho(At(11)) - At(16)).TotalSeconds, -Chunk, Chunk);
        Assert.Equal(At(20), arbiter.OnsetAfterEcho(At(20)));
        Assert.Equal(At(5), new AttributionArbiter().OnsetAfterEcho(At(5)));
    }

    // The lane's clock

    private static StreamClock ClockAfterTurns(params double[] lags)
    {
        var clock = new StreamClock();
        double end = 10;
        foreach (double lag in lags)
        {
            clock.Observe(At(end + lag), end);
            end += 12;
        }
        return clock;
    }

    [Fact]
    public void NothingIsKnownBeforeAnyTurnHasEnded() => Assert.Null(new StreamClock().WallTime(5));

    [Fact]
    public void AFirstTurnIsOnlyKnownToWithinTheLagAllowance()
    {
        var wall = ClockAfterTurns(1.5).WallTime(20)!.Value;
        Assert.True(wall <= At(20));
        Assert.True(wall >= At(20 - AttributionArbiter.StreamedOnsetLagAllowance - 0.01));
    }

    [Fact]
    public void TheClockSettlesOnTheQuickestAnswerSeen()
    {
        var wall = ClockAfterTurns(3.0, 2.0, 0.6, 1.8).WallTime(100)!.Value;
        Assert.InRange((wall - At(100)).TotalSeconds, -1.1, 0.0);
    }

    [Fact]
    public void AStartIsPlacedAtTheLikeliestMomentNotTheEarliest()
    {
        var clock = ClockAfterTurns(1.5);
        Assert.InRange((clock.BestGuess(20)!.Value - At(20)).TotalSeconds, -0.6, 0.6);
        Assert.True(clock.WallTime(20)!.Value < clock.BestGuess(20)!.Value);
    }

    [Fact]
    public void TheSpanOfAWindowAlwaysContainsTheWordsWhateverTheLag()
    {
        foreach (var lags in new[] { new[] { 0.4 }, new[] { 1.5 }, new[] { 4.0 }, new[] { 0.4, 3.0, 5.0, 1.0 } })
        {
            double ends = 10 + 12 * (lags.Length - 1);
            var span = ClockAfterTurns(lags).WallSpan(ends - 3, ends)!.Value;
            Assert.True(span.Start <= At(ends - 3));
            Assert.True(span.End >= At(ends));
        }
    }

    [Fact]
    public void AnOutageThatRestartsTheStreamForgetsTheOldClock()
    {
        var clock = ClockAfterTurns(1, 1, 1);
        clock.Reset();
        Assert.Null(clock.WallTime(5));
    }

    // A hypothesis that stops changing

    [Fact]
    public void ADraftThatStopsChangingGoesStale()
    {
        var watchdog = new StreamedDraftWatchdog();
        watchdog.Hear("Weekend?", At(0));
        Assert.Null(watchdog.StaleDraft(At(StreamedDraftWatchdog.StaleAfter - 0.1)));
        Assert.Equal("Weekend?", watchdog.StaleDraft(At(StreamedDraftWatchdog.StaleAfter + 0.1)));
    }

    [Fact]
    public void ADraftThatKeepsGrowingOrIsRepeatedBehavesAccordingly()
    {
        var growing = new StreamedDraftWatchdog();
        growing.Hear("Can you", At(0));
        growing.Hear("Can you hear", At(3));
        Assert.Null(growing.StaleDraft(At(3 + StreamedDraftWatchdog.StaleAfter - 0.1)));

        var repeated = new StreamedDraftWatchdog();
        repeated.Hear("Weekend?", At(0));
        repeated.Hear("Weekend?", At(3));
        Assert.Equal("Weekend?", repeated.StaleDraft(At(StreamedDraftWatchdog.StaleAfter + 0.1)));
    }

    [Fact]
    public void AnIdenticalRepeatedDraftDoesNotMoveTheDeadline()
    {
        var watchdog = new StreamedDraftWatchdog();
        Assert.True(watchdog.Hear("no", At(0)));
        Assert.False(watchdog.Hear("no", At(2.5)), "an unchanged repeat is not news");
        Assert.Equal(At(StreamedDraftWatchdog.StaleAfter), watchdog.Deadline);
        Assert.Equal(At(0), watchdog.HeardAt);
    }

    [Fact]
    public void ASecondIdenticalReplyIsNotTheForcedDraftWhenItsWordsComeLater()
    {
        var forced = new ForcedStreamEnd("no", At(5), (30.5, 30.8), At(0));
        Assert.False(forced.CoversSameAudio((36.0, 36.32), null), "later words are a new reply");
        Assert.True(forced.CoversSameAudio((30.5, 30.9), null), "the same words commit once");
    }

    [Fact]
    public void WithoutDraftWordTimesTheLaneClockDecidesAndTextIsTheLastResort()
    {
        var forced = new ForcedStreamEnd("no", At(5), null, At(0));
        Assert.False(forced.CoversSameAudio((37.0, 37.3), At(4)), "began after the draft was shown");
        Assert.True(forced.CoversSameAudio((29.7, 30.0), At(-2.3)));
        Assert.True(forced.CoversSameAudio(null, null));
    }

    [Fact]
    public void AClearedOrEmptyDraftHasNothingToCommit()
    {
        var watchdog = new StreamedDraftWatchdog();
        watchdog.Hear("Weekend?", At(0));
        watchdog.Clear();
        Assert.Null(watchdog.StaleDraft(At(60)));
        watchdog.Hear("   ", At(0));
        Assert.Null(watchdog.StaleDraft(At(60)));
    }

    // Echo already committed as the user's

    private static readonly string[] SpeakerLines =
    [
        "Hi, what's your name?",
        "What are you doing right now?",
        "I think you should quit now.",
        "You need to think before answer.",
    ];

    [Fact]
    public void APartOfTheSpeakersTurnIsDropped()
    {
        Assert.Equal(EchoReclaimKind.Remove,
            SpeakerAttributionPolicy.EchoReclaim("Hi, what's your name?", new[] { string.Join(" ", SpeakerLines) }, false).Kind);
        Assert.Equal(EchoReclaimKind.Remove,
            SpeakerAttributionPolicy.EchoReclaim(string.Join(" ", SpeakerLines), SpeakerLines, false).Kind);
    }

    [Fact]
    public void TheUsersOwnWordsSurviveTheEchoSplicedIntoTheirLine()
    {
        const string line = "Can you hear me? What are Hi, what's your name? What are you doing right now? I think you should quit now. You need to think before answer.";
        var decision = SpeakerAttributionPolicy.EchoReclaim(line, SpeakerLines, false);
        Assert.Equal(EchoReclaimKind.Trim, decision.Kind);
        Assert.Equal("Can you hear me?", decision.Residual);
    }

    [Fact]
    public void AReplyWithWordsOfItsOwnIsKept()
    {
        Assert.Equal(EchoReclaimKind.Keep, SpeakerAttributionPolicy.EchoReclaim("Okay, I will do that.", SpeakerLines, false).Kind);
        Assert.Equal(EchoReclaimKind.Keep,
            SpeakerAttributionPolicy.EchoReclaim("Yes, I can hear you.", new[] { "Can you hear me okay?" }, false).Kind);
    }

    [Fact]
    public void EchoIsNeverTakenOutOfALineTheUserSpokeIn()
    {
        Assert.Equal(EchoReclaimKind.Keep,
            SpeakerAttributionPolicy.EchoReclaim("Hi, what's your name?", SpeakerLines, userSpokeInIt: true).Kind);
    }

    [Fact]
    public void AnEchoSentenceGarbledByAWordIsStillCutFromTheUsersReply()
    {
        const string line = "Okay, thank you very much. I will do that. Do you need to.";
        Assert.Equal("Okay, thank you very much. I will do that.",
            SpeakerAttributionPolicy.TextWithoutSpeakerBleed(line, new[] { "You need to think before you answer." }));
        Assert.Null(SpeakerAttributionPolicy.TextWithoutSpeakerBleed(
            "Okay, thank you very much. I will think about that.", new[] { "You need to think before you answer." }));
    }

    [Fact]
    public void TheEchoOpeningALineIsWhatMakesTheRestFollowIt()
    {
        string[] speaker = ["Got it, General, and then Software Update. If you're still not seeing it, pull down to refresh; you'll see it."];
        Assert.True(SpeakerAttributionPolicy.SpeakerBleedOpensLine($"{speaker[0]} Okay, I will do that.", speaker));
        Assert.False(SpeakerAttributionPolicy.SpeakerBleedOpensLine($"Okay, I will do that. {speaker[0]}", speaker));
    }

    [Fact]
    public void TheEchoCutOffByTheUsersVoiceIsNotKeptInTheirLine()
    {
        var speaker = new[] { "I think you should quit now." };
        Assert.Equal("Okay, thank you very much.",
            SpeakerAttributionPolicy.TextWithoutSpeakerBleed("I think you should— Okay, thank you very much.", speaker));
        Assert.Null(SpeakerAttributionPolicy.TextWithoutSpeakerBleed("Okay— thank you very much.", speaker));
    }
}
