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

    internal readonly record struct HoldContext(
        bool SystemAudioEnabled,
        bool UnresolvedSystemFinal,
        bool StartedDuringSystemAudio,
        bool MicClearlyDominant,
        bool RecentSystemActivity,
        bool TextDistinctFromSpeaker,
        bool SystemSpeechOverlapsTurn,
        bool HasCurrentSpeakerText,
        double ElapsedSeconds,
        bool EchoAwaitsSpeakerText = false);

    /// <summary>
    /// Whether a finished microphone turn waits for the speaker lane before it is
    /// published. Mirrors macOS <c>STTService.shouldDeferCandidateAttribution</c>.
    ///
    /// Words the speaker never said are the candidate's, so there is nothing to wait
    /// for unless the speaker was talking over them and their turn is still open: a
    /// speaker partial is not yet their final words, so it cannot prove the mic heard
    /// something else. Holding in every other case blanked the candidate's live line,
    /// and a reply like "Yes." waited out the speaker's *next* question and was merged
    /// into the candidate's following answer, out of order. A clearly louder local
    /// voice is the candidate either way.
    /// </summary>
    public static bool ShouldHoldCandidateAttribution(HoldContext context)
    {
        if (!context.SystemAudioEnabled) return false;
        // macOS echoAwaitsSpeakerText: the mic heard speech while the speaker
        // talked and their lane has no words for it yet. Loudness does not
        // exempt it: room echo can read louder on the mic than on the tap.
        if (context.EchoAwaitsSpeakerText)
            return context.ElapsedSeconds < AppConfig.SpeakerAttributionOverlapWindow;
        if (context.TextDistinctFromSpeaker)
        {
            bool speakerTurnOpen = context.UnresolvedSystemFinal || context.HasCurrentSpeakerText;
            if (!context.SystemSpeechOverlapsTurn || !speakerTurnOpen || context.MicClearlyDominant) return false;
            return context.ElapsedSeconds < AppConfig.SpeakerAttributionOverlapWindow;
        }
        return (context.UnresolvedSystemFinal && context.ElapsedSeconds < AppConfig.SpeakerAttributionPendingFinalWindow) ||
            (context.StartedDuringSystemAudio && context.ElapsedSeconds < AppConfig.SpeakerAttributionResolutionWindow) ||
            (!context.MicClearlyDominant && context.RecentSystemActivity &&
             context.ElapsedSeconds < AppConfig.SpeakerAttributionResolutionWindow);
    }

    /// <summary>
    /// Echo of the speaker can only begin while the speaker is audible: the
    /// candidate's turn started inside the speaker's sound, or the speaker is
    /// sounding now. Word overlap alone deleted real answers that reuse the
    /// question's words — "Yes, I can hear you." matched "Can you hear me okay?"
    /// on three of four words. Every echo rule requires this first. Mirrors macOS
    /// <c>STTService.micTurnCouldBeSpeakerBleed</c>.
    /// </summary>
    ///
    /// A live lane ends its turn about a second after the words, and its turn can
    /// open on room noise long before them, so neither moment saw the speaker when
    /// a loudspeaker played the question into the mic. Mic speech heard *during*
    /// the speaker's sound, for more than one chunk, is echo too
    /// (<paramref name="overlappedSpeaker"/>; macOS micTurnOverlappedSpeaker).
    public static bool CandidateTurnCouldBeSpeakerBleed(
        bool startedDuringSystemAudio, bool systemAudioRecentlyActive, bool overlappedSpeaker = false)
        => startedDuringSystemAudio || systemAudioRecentlyActive || overlappedSpeaker;

    /// <summary>Consecutive mic chunks that must coincide with speaker sound.</summary>
    public const int MicSpeakerOverlapChunks = 2;

    /// <summary>The overlap happened inside the candidate's current turn.</summary>
    public static bool OverlapIsInTurn(DateTime? turnStartedAt, DateTime overlapAt)
        => turnStartedAt is { } start && overlapAt != DateTime.MinValue
            && overlapAt >= start.AddSeconds(-AppConfig.AudioChunkDuration);

    /// <summary>
    /// Every sentence of a multi-sentence microphone line is the speaker's
    /// (macOS isWhollySpeakerBleed). Live lanes file "What's your name? And where
    /// are you from?" as two turns, so the mic's one copy matched neither.
    /// </summary>
    public static bool IsWhollySpeakerBleed(string text, IEnumerable<string> speakerTexts)
    {
        var speakerTokens = speakerTexts.Select(t => ComparisonTokens.Tokens(t).ToHashSet())
            .Where(set => set.Count > 0).ToList();
        if (speakerTokens.Count == 0) return false;
        var sentences = System.Text.RegularExpressions.Regex.Matches(text, @"[^.?!。？！]+[.?!。？！]?")
            .Select(m => m.Value).Where(s => s.Trim().Length > 0).ToList();
        if (sentences.Count < 2) return false;
        var kept = new List<string>();
        bool droppedAny = false;
        foreach (var sentence in sentences)
        {
            var tokens = ComparisonTokens.Tokens(sentence);
            bool isBleed = tokens.Count >= 3 && speakerTokens.Any(speaker =>
                (double)tokens.Count(speaker.Contains) / tokens.Count >= 0.8);
            if (isBleed) droppedAny = true; else kept.Add(sentence);
        }
        return droppedAny && ComparisonTokens.Tokens(string.Join(" ", kept)).Count < 2;
    }

    /// <summary>
    /// A word or three the speaker just said, in order (macOS isSpeakerEchoFragment).
    /// A noise-cut mic segment left "from." of the echo, too short for the sentence rules.
    /// </summary>
    public static bool IsSpeakerEchoFragment(string text, IEnumerable<string> speakerTexts)
    {
        var fragment = string.Join(" ", ComparisonTokens.Tokens(text));
        int count = fragment.Length == 0 ? 0 : fragment.Split(' ').Length;
        if (count is < 1 or > 3) return false;
        return speakerTexts.Any(speaker =>
            (" " + string.Join(" ", ComparisonTokens.Tokens(speaker)) + " ").Contains(" " + fragment + " "));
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
