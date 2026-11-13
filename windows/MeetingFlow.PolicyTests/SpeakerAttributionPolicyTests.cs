using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// Mirrors macOS STTHardeningTests: the words decide who spoke, not loudness.
public sealed class SpeakerAttributionPolicyTests
{
    [Fact]
    public void StreamingDoubleTalkCannotBeDiscardedByRelativeEnergy()
    {
        Assert.False(SpeakerAttributionPolicy.ShouldSuppressMicrophoneAudio(true, false, true));
        Assert.False(SpeakerAttributionPolicy.ShouldSuppressMicrophoneAudio(true, true, true));
    }

    [Fact]
    public void BatchSuppressionStillRequiresUnprocessedEchoEvidence()
    {
        Assert.True(SpeakerAttributionPolicy.ShouldSuppressMicrophoneAudio(false, false, true));
        Assert.False(SpeakerAttributionPolicy.ShouldSuppressMicrophoneAudio(false, true, true));
        Assert.False(SpeakerAttributionPolicy.ShouldSuppressMicrophoneAudio(false, false, false));
    }

    private const string SpeakerSentence =
        "In your interview, here's a great answer: my strengths include my ability to learn things very quickly, the fact that.";

    private static bool Resolves(bool dominant, bool distinct, bool startedDuring = true, bool unresolved = false) =>
        SpeakerAttributionPolicy.ShouldResolveCandidateAsInterviewer(new(
            SystemAudioEnabled: true,
            StartedDuringSystemAudio: startedDuring,
            UnresolvedSystemFinal: unresolved,
            MicClearlyDominant: dominant,
            RecentSystemActivity: true,
            TextDistinctFromSpeaker: distinct));

    [Fact]
    public void CandidateReplyOverTheSpeakerStaysCandidate()
    {
        Assert.False(SpeakerAttributionPolicy.CandidateTextMatchesSpeaker("Okay, thank you.", new[] { SpeakerSentence }, isEnglish: true));
        Assert.False(Resolves(dominant: false, distinct: true, unresolved: true));
    }

    [Fact]
    public void WordsThatRepeatTheSpeakerAreStillBleed()
    {
        Assert.True(SpeakerAttributionPolicy.CandidateTextMatchesSpeaker(
            "my strengths include my ability to learn things very quickly",
            new[] { SpeakerSentence },
            isEnglish: true));
        Assert.True(Resolves(dominant: false, distinct: false));
        Assert.True(Resolves(dominant: true, distinct: false));
    }

    [Fact]
    public void NothingIsRelabelledWithoutSpeakerCapture()
    {
        Assert.False(SpeakerAttributionPolicy.ShouldResolveCandidateAsInterviewer(new(
            SystemAudioEnabled: false,
            StartedDuringSystemAudio: true,
            UnresolvedSystemFinal: true,
            MicClearlyDominant: false,
            RecentSystemActivity: true,
            TextDistinctFromSpeaker: false)));
    }

    [Fact]
    public void SpeakerOnlyTranscriptDropsTheMicrophoneOnlyWhenThereIsASpeakerLane()
    {
        Assert.True(SpeakerAttributionPolicy.ShouldTranscribeMicrophone(userEnabled: true, systemAudioRunning: true));
        Assert.False(SpeakerAttributionPolicy.ShouldTranscribeMicrophone(userEnabled: false, systemAudioRunning: true));
        Assert.True(SpeakerAttributionPolicy.ShouldTranscribeMicrophone(userEnabled: false, systemAudioRunning: false));
    }

    private static bool Holds(
        bool distinct,
        bool overlaps = true,
        bool unresolved = false,
        bool speakerText = false,
        bool dominant = false,
        double elapsed = 1.0,
        bool echoAwaits = false) =>
        SpeakerAttributionPolicy.ShouldHoldCandidateAttribution(new(
            SystemAudioEnabled: true,
            UnresolvedSystemFinal: unresolved,
            StartedDuringSystemAudio: true,
            MicClearlyDominant: dominant,
            RecentSystemActivity: true,
            TextDistinctFromSpeaker: distinct,
            SystemSpeechOverlapsTurn: overlaps,
            HasCurrentSpeakerText: speakerText,
            ElapsedSeconds: elapsed,
            EchoAwaitsSpeakerText: echoAwaits));

    [Fact]
    public void ReplyAfterTheSpeakerStoppedIsNotHeldForTheirNextQuestion()
    {
        // "Yes." then the speaker's next question: their new burst began after
        // the candidate finished, so it cannot be bleed and must not hold "Yes.".
        Assert.False(Holds(distinct: true, overlaps: false, unresolved: true, speakerText: true));
    }

    [Fact]
    public void DistinctWordsOverAnOpenSpeakerTurnWaitForItsFinal_Bounded()
    {
        Assert.True(Holds(distinct: true, unresolved: true));
        Assert.True(Holds(distinct: true, unresolved: true, elapsed: 5.9));
        Assert.False(Holds(distinct: true, unresolved: true, elapsed: 6.0));
        // Nothing open on the speaker side: nothing to wait for.
        Assert.False(Holds(distinct: true));
        // A clearly louder local voice is the candidate either way.
        Assert.False(Holds(distinct: true, unresolved: true, dominant: true));
    }

    [Fact]
    public void PossibleBleedKeepsTheExistingReconciliationWindows()
    {
        Assert.True(Holds(distinct: false, unresolved: true, elapsed: 3.9));
        Assert.False(Holds(distinct: false, unresolved: true, elapsed: 4.0, dominant: true));
        Assert.True(Holds(distinct: false, elapsed: 1.4));
        Assert.False(Holds(distinct: false, elapsed: 1.5));
    }

    [Fact]
    public void ARealAnswerThatReusesTheQuestionsWordsIsNotEcho()
    {
        // "Yes, I can hear you." shares most words with "Can you hear me okay?",
        // but it opens with a reply word they never used, and it began after they
        // stopped, so no echo rule may touch it.
        Assert.False(SpeakerAttributionPolicy.CandidateTextMatchesSpeaker(
            "Yes, I can hear you.", new[] { "Can you hear me okay?" }, isEnglish: true));
        Assert.False(SpeakerAttributionPolicy.CandidateTurnCouldBeSpeakerBleed(
            startedDuringSystemAudio: false, systemAudioRecentlyActive: false));
        Assert.True(SpeakerAttributionPolicy.CandidateTurnCouldBeSpeakerBleed(
            startedDuringSystemAudio: true, systemAudioRecentlyActive: false));
    }

    [Fact]
    public void DistinctWordsAreReleasedOnceTheSpeakersTextHasArrived()
    {
        // macOS shouldDeferCandidateAttribution: the speaker's words are there and
        // the mic's are not among them, so waiting cannot change who spoke.
        Assert.False(Holds(distinct: true, speakerText: true, elapsed: 0.2));
        Assert.False(Holds(distinct: true, unresolved: true, speakerText: true, elapsed: 0.2));
        // The mic heard the speaker and their lane has no words for it yet: wait.
        Assert.True(Holds(distinct: true, speakerText: true, echoAwaits: true, elapsed: 0.2));
    }

    private static readonly DateTime T0 = new(2026, 11, 13, 0, 0, 0, DateTimeKind.Utc);
    private static DateTime At(double seconds) => T0.AddSeconds(seconds);

    [Fact]
    public void ASpeakerFinalAfterTheirLastSoundEndsTheWaitForTheirWords()
    {
        // Mic overlap last stamped at 2.1s; the speaker's sound ended at 1.8s.
        Assert.True(SpeakerAttributionPolicy.EchoAwaitsSpeakerText(
            At(0.1), At(2.1), lastSpeakerTextAt: At(1.5), lastSpeakerFinalAt: DateTime.MinValue, lastSpeakerSoundAt: At(1.8)));
        // Their final landed after their last sound: everything they said is transcribed.
        Assert.False(SpeakerAttributionPolicy.EchoAwaitsSpeakerText(
            At(0.1), At(2.1), lastSpeakerTextAt: At(2.0), lastSpeakerFinalAt: At(2.0), lastSpeakerSoundAt: At(1.8)));
        // They talked on after that final: audio their lane has not transcribed yet.
        Assert.True(SpeakerAttributionPolicy.EchoAwaitsSpeakerText(
            At(0.1), At(2.1), lastSpeakerTextAt: At(2.0), lastSpeakerFinalAt: At(2.0), lastSpeakerSoundAt: At(2.4)));
    }

    [Fact]
    public void EchoOfTheSpeakersFinalWordsIsStillTheirsAfterTheWaitEnds()
    {
        const string echo = "Can you walk me through the design";
        Assert.True(SpeakerAttributionPolicy.CandidateTextMatchesSpeaker(
            echo, new[] { "Can you walk me through the design?" }, isEnglish: true));
        // Not distinct, so the reconciliation window still holds it, then it goes to the speaker.
        Assert.True(Holds(distinct: false, elapsed: 0.2));
        Assert.True(SpeakerAttributionPolicy.ShouldResolveCandidateAsInterviewer(new(
            SystemAudioEnabled: true,
            StartedDuringSystemAudio: true,
            UnresolvedSystemFinal: false,
            MicClearlyDominant: false,
            RecentSystemActivity: false,
            TextDistinctFromSpeaker: false)));
    }

    [Fact]
    public void SpeakerTextMatchesByWholeWordsOnly()
    {
        // The speaker's next question opened as the draft "A,": a letter inside
        // "start" is not their words (macOS AssemblyAI replay, 2026-11-13).
        Assert.False(SpeakerAttributionPolicy.CandidateTextMatchesSpeaker(
            "I would start with the slow query log.", new[] { "A," }, isEnglish: true));
        Assert.False(SpeakerAttributionPolicy.CandidateTextMatchesSpeaker(
            "This item is fine.", new[] { "Is it" }, isEnglish: true));
        Assert.True(SpeakerAttributionPolicy.CandidateTextMatchesSpeaker(
            "on the orders table", new[] { "The database shows high lock contention on the orders table." }, isEnglish: true));
    }
}
