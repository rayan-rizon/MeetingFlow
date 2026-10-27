using System;
using System.Collections.Generic;
using System.Linq;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Who said a microphone turn, and whether the microphone is transcribed at all.
/// Mirrors macOS <c>STTService.shouldResolveCandidateAsInterviewerAfterDeferral</c>
/// and <c>candidateTextMatchesSpeakerText</c>.
/// </summary>
internal static class SpeakerAttributionPolicy
{
    internal readonly record struct DeferralOutcome(
        bool SystemAudioEnabled,
        bool StartedDuringSystemAudio,
        bool UnresolvedSystemFinal,
        bool MicClearlyDominant,
        bool RecentSystemActivity,
        bool TextDistinctFromSpeaker);

    /// <summary>
    /// Bleed is the microphone hearing the speaker, and speaker capture hears the
    /// same words. Words the speaker never said are the candidate's, however loud
    /// the other side was: deciding on loudness alone moved a candidate who
    /// talked over the speaker ("Okay, thank you.") into the Speaker column.
    /// Matching speaker text that lands later is still reclaimed by the
    /// cross-speaker dedup in ConversationContextManager.
    /// </summary>
    public static bool ShouldResolveCandidateAsInterviewer(DeferralOutcome context)
    {
        if (!context.SystemAudioEnabled) return false;
        if (context.TextDistinctFromSpeaker) return false;
        return context.StartedDuringSystemAudio ||
            context.UnresolvedSystemFinal ||
            (!context.MicClearlyDominant && context.RecentSystemActivity);
    }

    /// <summary>Whether the microphone transcript repeats anything the speaker said.</summary>
    public static bool CandidateTextMatchesSpeaker(string candidateText, IEnumerable<string> speakerTexts, bool isEnglish)
    {
        var candidateWords = ComparisonTokens.Tokens(candidateText).ToHashSet();
        if (candidateWords.Count == 0) return false;
        double threshold = isEnglish ? 0.65 : 0.92;

        foreach (string speakerText in speakerTexts)
        {
            var speakerWords = ComparisonTokens.Tokens(speakerText).ToHashSet();
            if (speakerWords.Count == 0) continue;

            int intersection = candidateWords.Count(speakerWords.Contains);
            int union = candidateWords.Union(speakerWords).Count();
            if ((double)intersection / union >= threshold) return true;

            // A fragment of the speaker's sentence heard through the speakers.
            if (isEnglish && candidateWords.Count >= 3 &&
                (double)intersection / candidateWords.Count >= 0.60)
            {
                return true;
            }
        }
        return false;
    }

    /// <summary>
    /// "Transcribe my voice" off means speaker-only only while there is a speaker
    /// lane. Without speaker capture the microphone is all the app hears, and
    /// dropping it would leave the meeting silent.
    /// </summary>
    public static bool ShouldTranscribeMicrophone(bool userEnabled, bool systemAudioRunning)
        => userEnabled || !systemAudioRunning;
}
