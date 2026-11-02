using System;
using System.Collections.Generic;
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
    // Rust UNFINISHED_CONTINUATION_PAUSE_S: a turn left mid-sentence ("Tell me
    // about your experience with") is joined across a thinking pause this long.
    internal const double MaxUnfinishedPause = 3.0;
    // Without a provider clock: the onset must fall this close to the previous
    // commit, and the commits themselves this close together.
    internal const double MaxOnsetAfterCommit = 1.5;
    internal const double MaxCommitGap = 4;
    // Keeps one long monologue from becoming a single unreadable bubble.
    internal const int MaxWords = 120;

    // macOS voiceChangeJoinPause: Google Translate reading "What's your name?
    // What's your plan for tomorrow? I think you should quit this as soon as
    // possible." came back as two Soniox voices, and the statement was answered
    // on its own.
    internal const double MaxVoiceChangePause = 1.0;
    internal const int VoiceChangeReplyWords = 3;

    /// <summary>
    /// A turn labelled with another voice still continues the previous one when
    /// the provider measured a short pause: the same breath, whatever its shape.
    /// A short reply ("Yes, sure.") from another voice stands alone.
    /// </summary>
    internal static bool JoinsAcrossVoices(double? providerPause, bool incomingIsShortReply)
        => providerPause is { } pause && pause <= MaxVoiceChangePause && !incomingIsShortReply;

    internal static bool IsShortReply(int words, bool isQuestion) => words <= VoiceChangeReplyWords && !isQuestion;

    // macOS repeatedCaptureWindow.
    internal const double RepeatedCaptureWindow = 15;

    /// <summary>
    /// macOS <c>isRepeatedCapture</c>: a new line that is, in order, almost wholly
    /// inside an earlier one is the same audio transcribed twice (a lane replaying
    /// audio, the room's echo filed as the speaker), not a new sentence. A line
    /// that repeats an earlier one and goes on stands. A word swapped for a
    /// different one is a different question, however much of the rest matches.
    /// Token sequences, lowercased.
    /// </summary>
    internal static bool IsRepeatedCapture(IReadOnlyList<string> earlier, IReadOnlyList<string> repeated)
        => repeated.Count >= 4
            && (double)LongestCommonSubsequence(earlier, repeated) / repeated.Count >= 0.85
            && !SwapsAWord(earlier, repeated);

    // A word replaced by another still counts as the same audio recognised twice
    // when the two share at least this much of their letters ("thread"/"threat").
    // Below it the speaker asked something else ("backend"/"frontend").
    internal const double RepeatedWordVariantSimilarity = 0.5;

    // Words that only decorate a question: recognition adds or drops them freely,
    // so replacing one of them never makes a different question.
    private static readonly HashSet<string> RepeatGapFillers = new(StringComparer.Ordinal)
    {
        "a", "an", "the", "um", "uh", "er", "hmm", "so", "okay", "ok", "well", "and", "but", "now",
        "then", "yeah", "right", "like", "just", "please",
    };

    /// <summary>
    /// Walks the best alignment of the two lines and reports whether any stretch
    /// between matching words was replaced by different words on both sides. Words
    /// only added or only dropped (a trailing "please", a leading "okay, so") are
    /// recognition noise and do not count.
    /// </summary>
    private static bool SwapsAWord(IReadOnlyList<string> earlier, IReadOnlyList<string> repeated)
    {
        int n = earlier.Count, m = repeated.Count;
        var suffix = new int[n + 1, m + 1];
        for (int i = n - 1; i >= 0; i--)
            for (int j = m - 1; j >= 0; j--)
                suffix[i, j] = earlier[i] == repeated[j]
                    ? suffix[i + 1, j + 1] + 1
                    : Math.Max(suffix[i + 1, j], suffix[i, j + 1]);

        int a = 0, b = 0;
        var dropped = new List<string>();
        var added = new List<string>();
        while (a < n && b < m)
        {
            if (earlier[a] == repeated[b])
            {
                if (ReplacesAWord(dropped, added)) return true;
                dropped.Clear();
                added.Clear();
                a++;
                b++;
            }
            else if (suffix[a + 1, b] >= suffix[a, b + 1]) dropped.Add(earlier[a++]);
            else added.Add(repeated[b++]);
        }
        for (; a < n; a++) dropped.Add(earlier[a]);
        for (; b < m; b++) added.Add(repeated[b]);
        return ReplacesAWord(dropped, added);
    }

    // The words between two matches differ on both sides, and not merely in
    // spelling: "thread"/"threat" and "kubernetes"/"kuber netes" are one word
    // recognised two ways, "backend"/"frontend" are two.
    private static bool ReplacesAWord(List<string> dropped, List<string> added)
    {
        string droppedWords = string.Concat(dropped.Where(word => !RepeatGapFillers.Contains(word)));
        string addedWords = string.Concat(added.Where(word => !RepeatGapFillers.Contains(word)));
        return droppedWords.Length > 0 && addedWords.Length > 0
            && LetterSimilarity(droppedWords, addedWords) < RepeatedWordVariantSimilarity;
    }

    // One minus the edit distance over the longer length: 1 for equal text.
    private static double LetterSimilarity(string left, string right)
    {
        int longest = Math.Max(left.Length, right.Length);
        if (longest == 0) return 1;
        var previous = Enumerable.Range(0, right.Length + 1).ToArray();
        for (int i = 0; i < left.Length; i++)
        {
            var current = new int[right.Length + 1];
            current[0] = i + 1;
            for (int j = 0; j < right.Length; j++)
                current[j + 1] = Math.Min(Math.Min(previous[j] + (left[i] == right[j] ? 0 : 1), previous[j + 1] + 1), current[j] + 1);
            previous = current;
        }
        return 1.0 - (double)previous[right.Length] / longest;
    }

    internal static int LongestCommonSubsequence(IReadOnlyList<string> left, IReadOnlyList<string> right)
    {
        if (left.Count == 0 || right.Count == 0) return 0;
        var previous = new int[right.Count + 1];
        var current = new int[right.Count + 1];
        for (int i = 1; i <= left.Count; i++)
        {
            for (int j = 1; j <= right.Count; j++)
                current[j] = left[i - 1] == right[j - 1] ? previous[j - 1] + 1 : Math.Max(previous[j], current[j - 1]);
            (previous, current) = (current, previous);
        }
        return previous[right.Count];
    }

    internal enum Hold { Wait, Answer }

    // macOS continuationGrace / continuationWordsDeadline / continuationHoldLimit.
    internal const double HoldGrace = 0.6;
    internal const double HoldWordsDeadline = 1.2;
    // macOS continuationSoundDeadline: Soniox returned the next sentence's first
    // words 1.5s after the commit while the sound was still going.
    internal const double HoldSoundDeadline = 2.5;
    internal const double HoldLimit = 4;
    // macOS ContinuationHold.unfinishedPause / unfinishedLimit: a question left
    // mid-sentence waits for this much quiet, and for its rest while it arrives.
    internal const double HoldUnfinishedPause = 3.0;
    internal const double HoldUnfinishedLimit = 10;

    /// <summary>
    /// Whether an answer waits for the speaker to finish (macOS
    /// continuationHoldDecision). Answering the first half at once paid for an
    /// answer that the second half replaced a second later.
    /// </summary>
    internal static Hold HoldDecision(bool newWords, bool soundSinceCommit, double elapsed, bool soundingNow = false,
        bool unfinished = false, double quietFor = double.PositiveInfinity)
    {
        if (unfinished)
        {
            if (elapsed >= HoldUnfinishedLimit) return Hold.Answer;
            if (newWords) return Hold.Wait;
            // Sound that never turns into words (a noisy line) still releases it at the limit.
            return elapsed < HoldLimit && quietFor < HoldUnfinishedPause ? Hold.Wait : Hold.Answer;
        }
        if (elapsed >= HoldLimit) return Hold.Answer;
        if (newWords) return Hold.Wait;
        if (soundingNow && elapsed < HoldSoundDeadline) return Hold.Wait;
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
    /// <param name="previousUnfinished">The previous turn stops mid-sentence (<see cref="IsUnfinished"/>).</param>
    internal static bool Continues(double? providerPause, double onsetAfterPreviousCommit, double commitGap, int totalWords,
        bool previousUnfinished = false)
    {
        if (totalWords > MaxWords) return false;
        if (previousUnfinished)
            // An unfinished sentence is not judged by when the rest commits: a long rest commits late.
            return (providerPause ?? onsetAfterPreviousCommit) <= MaxUnfinishedPause;
        return providerPause is { } pause
            ? pause <= MaxProviderPause
            : onsetAfterPreviousCommit <= MaxOnsetAfterCommit && commitGap <= MaxCommitGap;
    }

    /// <summary>
    /// Rust <c>turn_text_is_unfinished</c>: the text ends without a full stop,
    /// question mark or exclamation, or trails off ("…", ",", "—"). Text with no
    /// words is not unfinished.
    /// </summary>
    internal static bool IsUnfinished(string text)
    {
        string trimmed = text.Trim().TrimEnd('"', '\'', '\u201D', '\u2019', ')', ']');
        if (!trimmed.Any(char.IsLetterOrDigit)) return false;
        if (trimmed.EndsWith("...", StringComparison.Ordinal) || trimmed.EndsWith('\u2026')) return true;
        // A full stop after a word a sentence cannot end on: Soniox punctuated
        // "Tell me about your experience with." at a long pause.
        if (trimmed.EndsWith('.'))
        {
            string last = trimmed.TrimEnd('.').Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).LastOrDefault() ?? "";
            return DanglingLastWords.Contains(last.ToLowerInvariant());
        }
        return !"?!\u3002\uFF1F\uFF01\u061F".Contains(trimmed[^1]);
    }

    /// <summary>Rust DANGLING_LAST_WORDS: English words a finished sentence does not end on.</summary>
    private static readonly HashSet<string> DanglingLastWords =
    [
        "a", "an", "the", "and", "or", "but", "because", "if", "than", "with", "about", "from",
        "between", "into", "through", "my", "your", "our", "their", "his", "its",
    ];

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
