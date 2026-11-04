using System;
using System.Threading.Tasks;
using uniffi.meeting_flow_core;

namespace MeetingFlow.WinUI.Services;

/// <summary>macOS StreamRecovery's ordered ladder, exercised by shared fixtures.</summary>
internal sealed class AnswerStreamRecovery(
    int cutOffThreshold, Func<Task<string?>> regenerate, Func<Task<string?>> qualityRetry)
{
    internal sealed record State(string Text, bool FinishedCleanly, bool TimedOut, bool Degenerate);

    internal async Task<State?> RecoverAsync(State initial)
    {
        var timedOut = await RecoverTimeoutAsync(initial);
        if (timedOut is null) return null;
        var degenerate = await RecoverDegenerateAsync(timedOut);
        if (degenerate is null) return null;
        var completed = await RecoverUnmarkedAsync(degenerate);
        return completed is null ? null : await RecoverCutOffAsync(completed);
    }

    private async Task<State?> RecoverTimeoutAsync(State state)
    {
        if (!state.TimedOut) return state;
        string text = MeetingFlowCoreMethods.TruncateToLastCompleteSentence(state.Text);
        if (!HasTerminalEnding(text) || IsCutOff(text, cutOffThreshold))
        {
            string? recovered = await RecoverWholeTextAsync();
            if (recovered is null) return null;
            return state with { Text = recovered, TimedOut = false, FinishedCleanly = true };
        }
        return state with { Text = text, FinishedCleanly = true };
    }

    private async Task<State?> RecoverDegenerateAsync(State state)
    {
        if (!state.Degenerate) return state;
        string text = MeetingFlowCoreMethods.TruncateToLastCompleteSentence(state.Text);
        if (SpokenText.WordCount(text) >= 40)
            return state with { Text = text, FinishedCleanly = true, TimedOut = true };
        string? retried = await qualityRetry();
        return retried is null ? null : state with { Text = retried, FinishedCleanly = true };
    }

    private async Task<State?> RecoverUnmarkedAsync(State state)
    {
        if (state.TimedOut || state.Degenerate) return state;
        if (AcceptsCompleted(state)) return state;
        string? recovered = await regenerate();
        return string.IsNullOrWhiteSpace(recovered) ? null : state with { Text = recovered };
    }

    private async Task<State?> RecoverCutOffAsync(State state)
    {
        if (!IsCutOff(state.Text, cutOffThreshold)) return state;
        string? recovered = await RecoverWholeTextAsync();
        return recovered is null ? null : state with { Text = recovered, TimedOut = false };
    }

    private async Task<string?> RecoverWholeTextAsync()
    {
        string? recovered = await regenerate();
        if (recovered is not null && !IsCutOff(recovered, 8)) return recovered;
        string? retried = await qualityRetry();
        return retried is not null && !IsCutOff(retried, 8) ? retried : null;
    }

    private static bool IsCutOff(string text, int threshold) =>
        MeetingFlowCoreMethods.QualityIsLikelyCutOff(text, threshold, false, false, false);

    private static bool HasTerminalEnding(string text) =>
        text.TrimEnd() is { Length: > 0 } trimmed && ".!?)]}\"'".Contains(trimmed[^1]);

    private static bool AcceptsCompleted(State state)
    {
        string text = state.Text.Trim();
        return text.Length > 0 && (state.FinishedCleanly ||
            (text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Length >= 12 && HasTerminalEnding(text)));
    }
}
