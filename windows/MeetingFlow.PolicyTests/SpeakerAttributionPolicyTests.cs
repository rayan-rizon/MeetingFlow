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
        double elapsed = 1.0) =>
        SpeakerAttributionPolicy.ShouldHoldCandidateAttribution(new(
            SystemAudioEnabled: true,
            UnresolvedSystemFinal: unresolved,
            StartedDuringSystemAudio: true,
            MicClearlyDominant: dominant,
            RecentSystemActivity: true,
            TextDistinctFromSpeaker: distinct,
            SystemSpeechOverlapsTurn: overlaps,
            HasCurrentSpeakerText: speakerText,
            ElapsedSeconds: elapsed));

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
        Assert.True(Holds(distinct: true, speakerText: true, elapsed: 5.9));
        Assert.False(Holds(distinct: true, speakerText: true, elapsed: 6.0));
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
}
