using System;
using System.Collections.Generic;
using System.Linq;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;

namespace MeetingFlow.WinUI.Services;

internal enum EchoReclaimKind { Keep, Remove, Trim }

/// <summary>
/// Who said a microphone turn, and whether the microphone is transcribed at all.
/// Mirrors macOS <c>STTService.shouldResolveCandidateAsInterviewerAfterDeferral</c>
/// and <c>candidateTextMatchesSpeakerText</c>.
/// </summary>
internal static class SpeakerAttributionPolicy
{
    internal readonly record struct SpeechBurstSpan(
        DateTime SpeakerStart, DateTime SpeakerEnd, DateTime MicStart, DateTime MicEnd);

    internal static bool SpeakerBurstOverlapsMicrophone(SpeechBurstSpan span) =>
        span.SpeakerStart != DateTime.MinValue &&
        (span.MicStart == DateTime.MinValue ||
         span.SpeakerEnd >= span.MicStart.AddSeconds(-AppConfig.AudioChunkDuration)) &&
        span.SpeakerStart <= span.MicEnd;

    /// <summary>A streaming recognizer needs continuous audio, including quiet overlap.</summary>
    internal static bool ShouldSuppressMicrophoneAudio(
        bool usesStreaming, bool echoProcessed, bool energySuggestsEcho) =>
        !usesStreaming && !echoProcessed && energySuggestsEcho;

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
        // macOS early exit: the speaker's words have arrived and the mic's are not
        // among them (or the mic carried the user's own voice), so waiting longer
        // cannot change who spoke.
        if (context.TextDistinctFromSpeaker && context.HasCurrentSpeakerText) return false;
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
    ///
    /// A turn stops qualifying once it holds words from audio clear of the speaker
    /// (<paramref name="holdsSpeechClearOfSpeaker"/>): it is the candidate's whatever
    /// words it shares with them.
    public static bool CandidateTurnCouldBeSpeakerBleed(
        bool startedDuringSystemAudio,
        bool systemAudioRecentlyActive,
        bool overlappedSpeaker = false,
        bool holdsSpeechClearOfSpeaker = false)
        => !holdsSpeechClearOfSpeaker &&
           (startedDuringSystemAudio || systemAudioRecentlyActive || overlappedSpeaker);

    /// <summary>Consecutive mic chunks that must coincide with speaker sound.</summary>
    public const int MicSpeakerOverlapChunks = 2;

    /// <summary>The overlap happened inside the candidate's current turn.</summary>
    public static bool OverlapIsInTurn(DateTime? turnStartedAt, DateTime overlapAt)
        => turnStartedAt is { } start && overlapAt != DateTime.MinValue
            && overlapAt >= start.AddSeconds(-AppConfig.AudioChunkDuration);

    /// <summary>
    /// The mic overlapped the speaker and their lane has no words for it yet:
    /// nothing exists to compare the mic's words with (macOS echoAwaitsSpeakerText).
    /// A final delivered after the speaker's last sound means their lane has
    /// transcribed everything it heard, so waiting cannot change the outcome.
    /// </summary>
    public static bool EchoAwaitsSpeakerText(
        DateTime? turnStartedAt, DateTime micSpeakerOverlapAt,
        DateTime lastSpeakerTextAt, DateTime lastSpeakerFinalAt, DateTime lastSpeakerSoundAt)
        => OverlapIsInTurn(turnStartedAt, micSpeakerOverlapAt)
            && lastSpeakerTextAt < micSpeakerOverlapAt
            && !SpeakerFinalCoversTheirSound(lastSpeakerFinalAt, lastSpeakerSoundAt);

    private static bool SpeakerFinalCoversTheirSound(DateTime lastSpeakerFinalAt, DateTime lastSpeakerSoundAt)
        => lastSpeakerFinalAt != DateTime.MinValue && lastSpeakerSoundAt != DateTime.MinValue
            && lastSpeakerFinalAt >= lastSpeakerSoundAt;

    /// <summary>
    /// Every sentence of a multi-sentence microphone line is the speaker's
    /// (macOS isWhollySpeakerBleed). Live lanes file "What's your name? And where
    /// are you from?" as two turns, so the mic's one copy matched neither.
    /// </summary>
    public static bool IsWhollySpeakerBleed(string text, IEnumerable<string> speakerTexts) =>
        SpeakerBleedSplit(text, speakerTexts) is { DroppedAny: true } split &&
        ComparisonTokens.Tokens(split.Residual).Count < 2;

    /// <summary>
    /// A microphone line with the speaker's sentences taken out, when any were and
    /// the candidate's own words are left (macOS textWithoutSpeakerBleed). Null when
    /// nothing was removed, or when nothing of theirs remains.
    /// </summary>
    public static string? TextWithoutSpeakerBleed(string text, IEnumerable<string> speakerTexts) =>
        SpeakerBleedSplit(text, speakerTexts) is { DroppedAny: true } split &&
        ComparisonTokens.Tokens(split.Residual).Count >= 2
            ? split.Residual
            : null;

    /// <summary>
    /// The speaker's echo is the first thing in the line, so whatever is left of it was
    /// said after the echo (macOS speakerBleedOpensLine).
    /// </summary>
    public static bool SpeakerBleedOpensLine(string text, IEnumerable<string> speakerTexts) =>
        SpeakerBleedSplit(text, speakerTexts) is { OpensWithBleed: true };

    private static (string Residual, bool DroppedAny, bool OpensWithBleed)? SpeakerBleedSplit(
        string text, IEnumerable<string> speakerTexts)
    {
        var speakers = speakerTexts.Select(t => (Text: t, Sequence: ComparisonTokens.Tokens(t).ToList()))
            .Where(speaker => speaker.Sequence.Count > 0)
            .Select(speaker => (speaker.Text, speaker.Sequence, Tokens: speaker.Sequence.ToHashSet())).ToList();
        if (speakers.Count == 0) return null;
        var sentences = System.Text.RegularExpressions.Regex.Matches(text, @"[^.?!。？！—]+[.?!。？！—]?")
            .Select(m => m.Value).Where(s => s.Trim().Length > 0).ToList();
        if (sentences.Count < 2) return null;
        var kept = new List<string>();
        bool droppedAny = false;
        bool opensWithBleed = false;
        for (int index = 0; index < sentences.Count; index++)
        {
            string sentence = sentences[index];
            var tokens = ComparisonTokens.Tokens(sentence);
            bool isBleed = tokens.Count >= 3 && speakers.Any(speaker =>
                ((double)tokens.Count(speaker.Tokens.Contains) / tokens.Count >= 0.8 ||
                 IsGarbledEcho(tokens, speaker.Sequence)) &&
                !IsDistinctReply(sentence, speaker.Text));
            if (isBleed)
            {
                droppedAny = true;
                if (index == 0) opensWithBleed = true;
            }
            else kept.Add(sentence.Trim());
        }
        return (string.Join(" ", kept), droppedAny, opensWithBleed);
    }

    /// <summary>
    /// A short sentence that is, word for word and in order, most of a stretch of the
    /// speaker's line: a recognizer's mishearing of the echo ("Do you need to." for
    /// "You need to think before you answer.") shares too few distinct words to pass
    /// the containment test (macOS isGarbledEcho).
    /// </summary>
    private static bool IsGarbledEcho(IReadOnlyList<string> tokens, IReadOnlyList<string> speaker)
    {
        if (tokens.Count is < 3 or > 12 || speaker.Count == 0) return false;
        var previous = new int[speaker.Count + 1];
        var current = new int[speaker.Count + 1];
        foreach (string token in tokens)
        {
            for (int column = 1; column <= speaker.Count; column++)
            {
                current[column] = token == speaker[column - 1]
                    ? previous[column - 1] + 1
                    : Math.Max(previous[column], current[column - 1]);
            }
            (previous, current) = (current, previous);
        }
        return (double)previous[speaker.Count] / tokens.Count >= 0.75;
    }

    internal readonly record struct EchoReclaimDecision(EchoReclaimKind Kind, string? Residual = null);

    /// <summary>
    /// What a line already committed as the user's should become once the speaker's
    /// lane has delivered its words (macOS echoReclaim). Wholly echo goes, a sentence
    /// of it is cut, a line the user spoke in is never removed. The trim comes before
    /// the whole-line match, which also reads a line that merely contains a speaker
    /// sentence as a copy and would take the user's own words with it.
    /// </summary>
    internal static EchoReclaimDecision EchoReclaim(
        string text, IReadOnlyList<string> speakerTexts, bool userSpokeInIt, bool isEnglish = true)
    {
        if (speakerTexts.Count == 0) return new(EchoReclaimKind.Keep);
        if (IsWhollySpeakerBleed(text, speakerTexts))
            return new(userSpokeInIt ? EchoReclaimKind.Keep : EchoReclaimKind.Remove);
        if (TextWithoutSpeakerBleed(text, speakerTexts) is { } residual)
            return new(EchoReclaimKind.Trim, residual);
        bool matches = CandidateTextMatchesSpeaker(text, speakerTexts, isEnglish);
        return new(matches && !userSpokeInIt ? EchoReclaimKind.Remove : EchoReclaimKind.Keep);
    }

    /// <summary>
    /// Words of their own: a negation, a figure, agreement, or an opening reply word
    /// the speaker never used. Rust owns the rule (<c>adds_own_meaning</c>). It is
    /// what protects the live lanes, which have no segment times.
    /// </summary>
    public static bool IsDistinctReply(string micText, string speakerText) =>
        CoreMethods.AddsOwnMeaning(speakerText, micText);

    /// <summary>Close enough to be the same line (macOS AttributionArbiter.isCopy).</summary>
    public static bool IsCopy(string micText, string speakerText) =>
        TextSimilarity(micText, speakerText) >= AttributionArbiter.DuplicateSimilarity &&
        !IsDistinctReply(micText, speakerText);

    /// <summary>Share of words two lines have in common.</summary>
    internal static double WordSimilarity(string left, string right) => TextSimilarity(left, right);

    private static double TextSimilarity(string left, string right)
    {
        var a = ComparisonTokens.Tokens(left).ToHashSet();
        var b = ComparisonTokens.Tokens(right).ToHashSet();
        int union = a.Union(b).Count();
        return union == 0 ? 0 : (double)a.Intersect(b).Count() / union;
    }

    internal readonly record struct MicFinalJudgement(string Text, bool IsEcho, bool IsBleedResidual);

    /// <summary>
    /// What one microphone final leaves in its turn. <paramref name="couldBeBleed"/>
    /// is about this segment's audio where that is known, so a reply said in the
    /// speaker's pause keeps the words it shares with them. Mirrors the first half of
    /// macOS applyFinalTranscription.
    /// </summary>
    public static MicFinalJudgement JudgeMicFinal(
        string text, bool couldBeBleed, bool systemAudioEnabled, IReadOnlyList<string> speakerTexts)
    {
        if (!systemAudioEnabled || !couldBeBleed) return new(text, false, false);
        if (IsWhollySpeakerBleed(text, speakerTexts) || IsSpeakerEchoFragment(text, speakerTexts))
            return new(string.Empty, true, false);
        return TextWithoutSpeakerBleed(text, speakerTexts) is { } ownWords
            ? new(ownWords, false, true)
            : new(text, false, false);
    }

    /// <summary>
    /// A gap this long between two segments' audio ends the turn, even if the
    /// finals behind them landed while speech was active (macOS closeMicTurnAcrossPause).
    /// </summary>
    public static bool PauseEndsTurn(DateTime? previousAudioEnd, DateTime nextAudioStart) =>
        previousAudioEnd is { } end &&
        (nextAudioStart - end).TotalSeconds > AppConfig.PostTranscriptionCommitDelay;

    /// <summary>
    /// The live line has no final behind it and nobody is still saying it, so it is
    /// a hypothesis the recognizer took back (macOS shouldClearStaleLiveText).
    /// </summary>
    public static bool ShouldClearStaleLiveText(string liveText, string hypothesis, bool isSpeechActive, int pendingFinals)
    {
        if (string.IsNullOrWhiteSpace(liveText) || pendingFinals > 0) return false;
        return !(isSpeechActive && !string.IsNullOrWhiteSpace(hypothesis));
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
            if (speakerWords.Count == 0 || IsDistinctReply(candidateText, speakerText)) continue;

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
