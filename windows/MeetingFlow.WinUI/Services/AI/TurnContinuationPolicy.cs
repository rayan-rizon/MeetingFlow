using System;
using uniffi.meeting_flow_core;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Whether a turn from a live lane continues the previous one rather than
/// starting its own, and whether its answer waits for the rest. A cloud lane
/// ends a turn at its own pause rule, and Soniox punctuates fragments as
/// finished sentences: "Recently?" / "The Jamuna River?" arrived as two turns,
/// each answered on its own.
///
/// The joining, repeat and unfinished-sentence rules are the shared Rust core's
/// (<c>turn_admission.rs</c>), the same functions macOS calls; this class only
/// adapts them. The answer hold stays here, as it does in macOS
/// <c>ContinuationHold</c>.
/// </summary>
internal static class TurnContinuationPolicy
{
    /// <summary>
    /// Without a provider clock: how soon after the previous commit new speech
    /// still draws inside that turn's bubble (Rust <c>CONTINUATION_WINDOW_S</c>).
    /// </summary>
    internal static double MaxOnsetAfterCommit => MeetingFlowCoreMethods.TurnContinuationWindowS();

    /// <summary>The most words one continued turn may hold (Rust <c>CONTINUATION_WORD_LIMIT</c>).</summary>
    internal static int MaxWords => (int)MeetingFlowCoreMethods.TurnContinuationWordLimit();

    // macOS repeatedCaptureWindow.
    internal const double RepeatedCaptureWindow = 15;

    /// <summary>
    /// Rust <c>continue_turn</c>: the joined text and confidence when
    /// <paramref name="incoming"/> continues <paramref name="previous"/>, or null
    /// when it is a turn of its own. Times are seconds on one clock.
    /// </summary>
    internal static TurnContinuation? Continue(
        AdmissionTurn previous, AdmissionTurn incoming, double? previousAddedAtS, double nowS)
        => MeetingFlowCoreMethods.ContinueTurn(previous, incoming, previousAddedAtS, nowS);

    /// <summary>
    /// Rust <c>is_repeated_capture</c>: a new line that is, in order, almost
    /// wholly inside an earlier one is the same audio transcribed twice. A line
    /// that repeats an earlier one and goes on stands, and so does one that
    /// swaps a word, flips polarity or adds a figure.
    /// </summary>
    internal static bool IsRepeatedCapture(string existing, string incoming)
        => MeetingFlowCoreMethods.IsRepeatedCapture(existing, incoming);

    /// <summary>
    /// Rust <c>turn_text_is_unfinished</c>: the text stops mid-sentence. Text
    /// with no words is not unfinished.
    /// </summary>
    internal static bool IsUnfinished(string text) => MeetingFlowCoreMethods.TurnTextIsUnfinished(text);

    /// <summary>
    /// Rust <c>joined_continuation</c>: <paramref name="earlier"/> + <paramref name="addition"/>
    /// without words repeated across the seam.
    /// </summary>
    internal static string JoinedText(string earlier, string addition)
        => MeetingFlowCoreMethods.JoinedContinuation(earlier, addition);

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
}
