using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// Mirrors macOS STTHardeningTests: the words decide who spoke, not loudness.
public sealed class SpeakerAttributionPolicyTests
{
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
}
