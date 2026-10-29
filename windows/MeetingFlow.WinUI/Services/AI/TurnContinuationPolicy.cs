using System;
using System.Linq;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// macOS <c>ConversationContextManager.continuedTurn</c>: whether a turn from a
/// live lane continues the previous one rather than starting its own. A cloud
/// lane ends a turn at its own pause rule, and Soniox punctuates fragments as
/// finished sentences: "Recently?" / "The Jamuna River?" arrived as two turns,
/// each answered on its own.
/// </summary>
internal static class TurnContinuationPolicy
{
    // The pause comes from the provider's clock when the lane reports it. Local
    // onsets are clamped to the previous commit, so on a lane running ten
    // seconds behind every turn looked like it resumed at once. Soniox word
    // times are coarse: a 0.6s gap measured 1.32s there and 0.51s on Nova.
    internal const double MaxProviderPause = 1.5;
    // Without a provider clock: the onset must fall this close to the previous
    // commit, and the commits themselves this close together.
    internal const double MaxOnsetAfterCommit = 1.5;
    internal const double MaxCommitGap = 4;
    // Keeps one long monologue from becoming a single unreadable bubble.
    internal const int MaxWords = 120;

    // macOS voiceChangeJoinPause: Google Translate reading "What's your name? And
    // where are you from?" came back as two Soniox voices about half the time.
    internal const double MaxVoiceChangePause = 1.0;

    /// <summary>
    /// A turn labelled with another voice still continues the previous one when
    /// both are questions and the provider measured a short pause. A reply
    /// ("Yes.") from another voice stands alone.
    /// </summary>
    internal static bool JoinsAcrossVoices(double? providerPause, bool previousIsQuestion, bool incomingIsQuestion)
        => providerPause is { } pause && pause <= MaxVoiceChangePause && previousIsQuestion && incomingIsQuestion;

    internal enum Hold { Wait, Answer }

    // macOS continuationGrace / continuationWordsDeadline / continuationHoldLimit.
    internal const double HoldGrace = 0.6;
    internal const double HoldWordsDeadline = 1.2;
    internal const double HoldLimit = 4;

    /// <summary>
    /// Whether an answer waits for the speaker to finish (macOS
    /// continuationHoldDecision). Answering the first half at once paid for an
    /// answer that the second half replaced a second later.
    /// </summary>
    internal static Hold HoldDecision(bool newWords, bool soundSinceCommit, double elapsed)
    {
        if (elapsed >= HoldLimit) return Hold.Answer;
        if (newWords) return Hold.Wait;
        if (soundSinceCommit) return elapsed < HoldWordsDeadline ? Hold.Wait : Hold.Answer;
        return elapsed < HoldGrace ? Hold.Wait : Hold.Answer;
    }

    /// <summary>
    /// The earlier answer this delivery replaces: the answer to the first half of
    /// a turn that was since continued. Not a regenerate of the unchanged line.
    /// </summary>
    internal static Guid? SupersededAnswer((Guid TurnId, string TurnText, Guid AnswerId)? lastDelivered, Guid turnId, string turnText)
        => lastDelivered is { } last && last.TurnId == turnId && last.TurnText != turnText ? last.AnswerId : null;

    /// <param name="providerPause">Silence before the turn on the provider's clock, when known.</param>
    /// <param name="onsetAfterPreviousCommit">Local onset minus the previous turn's commit time, in seconds.</param>
    /// <param name="commitGap">This commit minus the previous one, in seconds.</param>
    internal static bool Continues(double? providerPause, double onsetAfterPreviousCommit, double commitGap, int totalWords)
    {
        if (totalWords > MaxWords) return false;
        return providerPause is { } pause
            ? pause <= MaxProviderPause
            : onsetAfterPreviousCommit <= MaxOnsetAfterCommit && commitGap <= MaxCommitGap;
    }

    /// <summary>
    /// macOS <c>joinedContinuation</c>: <paramref name="earlier"/> + <paramref name="addition"/>
    /// without words repeated across the seam. Soniox's voice tracking heard "Hi,
    /// thanks for joining." as "Hi. Thanks." then "Thanks for joining."; the
    /// earlier copy goes, so the sentence reads as said.
    /// </summary>
    internal static string JoinedText(string earlier, string addition)
    {
        var head = earlier.Split((char[]?)null, System.StringSplitOptions.RemoveEmptyEntries).ToList();
        var tail = addition.Split((char[]?)null, System.StringSplitOptions.RemoveEmptyEntries);
        static string Key(string word) => new(word.ToLowerInvariant().Where(char.IsLetterOrDigit).ToArray());
        for (int count = System.Math.Min(3, System.Math.Min(head.Count, tail.Length)); count >= 1; count--)
        {
            var repeated = head.Skip(head.Count - count).Select(Key).ToList();
            if (repeated.All(k => k.Length > 0) && repeated.SequenceEqual(tail.Take(count).Select(Key)))
            {
                head.RemoveRange(head.Count - count, count);
                break;
            }
        }
        return string.Join(" ", head.Concat(tail));
    }
}
