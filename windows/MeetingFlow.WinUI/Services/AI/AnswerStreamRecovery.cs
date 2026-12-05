using System;
using System.Threading.Tasks;
using uniffi.meeting_flow_core;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// macOS StreamRecovery's ordered ladder, exercised by shared fixtures.
/// Text the user has been shown is committed (<c>PreviewShown</c>): where a rung
/// would ask again, a shown answer cut at its last complete sentence is kept when
/// that is still an answer for the band (<see cref="KeptShownText"/>), and only
/// too little shown text, or text nobody saw, is replaced.
/// </summary>
internal sealed class AnswerStreamRecovery(
    int cutOffThreshold, Func<Task<string?>> regenerate, Func<Task<string?>> qualityRetry, uint minWords = 0)
{
    /// <summary>
    /// <c>PreviewShown</c> is true when words of <c>Text</c> really reached the screen.
    /// A replacement written by a request was never shown, so it clears it.
    /// </summary>
    internal sealed record State(string Text, bool FinishedCleanly, bool TimedOut, bool Degenerate,
        bool PreviewShown = false, string? FinishReason = null);

    internal async Task<State?> RecoverAsync(State initial, bool requiresCode = false)
    {
        if (requiresCode && MeetingFlowCoreMethods.NeedsCodeStreamRecovery(initial.Text,
                initial.TimedOut || initial.Degenerate || !initial.FinishedCleanly, initial.FinishReason))
            return await RecoverCodeAsync(initial);

        var timedOut = await RecoverTimeoutAsync(initial);
        if (timedOut is null) return null;
        var degenerate = await RecoverDegenerateAsync(timedOut);
        if (degenerate is null) return null;
        var completed = await RecoverUnmarkedAsync(degenerate);
        return completed is null ? null : await RecoverCutOffAsync(completed);
    }

    private async Task<State?> RecoverCodeAsync(State state)
    {
        string? text = await regenerate();
        if (string.IsNullOrWhiteSpace(text) || IsCutOff(text, 8)) return null;
        return state with
        {
            Text = text, FinishedCleanly = true, TimedOut = false, Degenerate = false,
            PreviewShown = false, FinishReason = null
        };
    }

    private async Task<State?> RecoverTimeoutAsync(State state)
    {
        if (!state.TimedOut) return state;
        string text = MeetingFlowCoreMethods.TruncateToLastCompleteSentence(state.Text);
        if (!HasTerminalEnding(text) || IsCutOff(text, cutOffThreshold))
        {
            if (KeptShownText(state) is { } kept)
                return state with { Text = kept, FinishedCleanly = true };
            string? recovered = await RecoverWholeTextAsync();
            if (recovered is null) return null;
            return state with { Text = recovered, TimedOut = false, FinishedCleanly = true, PreviewShown = false };
        }
        return state with { Text = text, FinishedCleanly = true };
    }

    private async Task<State?> RecoverDegenerateAsync(State state)
    {
        if (!state.Degenerate) return state;
        string text = MeetingFlowCoreMethods.TruncateToLastCompleteSentence(state.Text);
        // Shown text is judged by what the band needs of an answer; text nobody saw
        // keeps the fixed 40-word bar it has always had.
        if (KeptShownText(state) is { } kept)
            return state with { Text = kept, FinishedCleanly = true, TimedOut = true };
        if (!state.PreviewShown && SpokenText.WordCount(text) >= 40)
            return state with { Text = text, FinishedCleanly = true, TimedOut = true };
        string? retried = await qualityRetry();
        return retried is null ? null : state with { Text = retried, FinishedCleanly = true, PreviewShown = false };
    }

    private async Task<State?> RecoverUnmarkedAsync(State state)
    {
        if (state.TimedOut || state.Degenerate) return state;
        if (AcceptsCompleted(state)) return state;
        if (KeptShownText(state) is { } kept) return state with { Text = kept };
        string? recovered = await regenerate();
        return string.IsNullOrWhiteSpace(recovered) ? null : state with { Text = recovered, PreviewShown = false };
    }

    private async Task<State?> RecoverCutOffAsync(State state)
    {
        if (!IsCutOff(state.Text, cutOffThreshold)) return state;
        if (KeptShownText(state) is { } kept) return state with { Text = kept };
        string? recovered = await RecoverWholeTextAsync();
        return recovered is null ? null : state with { Text = recovered, TimedOut = false, PreviewShown = false };
    }

    /// <summary>
    /// What of a shown answer stays, cut at its last complete sentence: null when
    /// nothing was shown, or when that is not an answer for the band. The measure is
    /// the shared core's (<c>TrimShownAnswer</c>): at least half the band's minimum
    /// words, a finished sentence, and no cut-off signal at this band's threshold.
    /// </summary>
    private string? KeptShownText(State state) => state.PreviewShown
        ? MeetingFlowCoreMethods.TrimShownAnswer(state.Text, minWords, (uint)Math.Max(cutOffThreshold, 0))
        : null;

    private async Task<string?> RecoverWholeTextAsync()
    {
        string? recovered = await regenerate();
        if (recovered is not null && !IsCutOff(recovered, 8)) return recovered;
        string? retried = await qualityRetry();
        return retried is not null && !IsCutOff(retried, 8) ? retried : null;
    }

    private static bool IsCutOff(string text, int threshold) =>
        MeetingFlowCoreMethods.QualityIsLikelyCutOff(text, threshold, false, false, false);

    // Every script's full stop ends a sentence (the macOS list): the danda "।" "॥",
    // "。" "！" "？", and the Arabic "؟" "۔".
    private static bool HasTerminalEnding(string text) =>
        text.TrimEnd() is { Length: > 0 } trimmed && ".!?)]}\"'»”’।॥。！？．؟۔".Contains(trimmed[^1]);

    private static bool AcceptsCompleted(State state)
    {
        string text = state.Text.Trim();
        return text.Length > 0 && (state.FinishedCleanly ||
            (text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Length >= 12 && HasTerminalEnding(text)));
    }
}
