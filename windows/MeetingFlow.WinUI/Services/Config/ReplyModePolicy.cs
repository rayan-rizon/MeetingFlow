using System;

namespace MeetingFlow.WinUI.Services;

/// <summary>When the assistant answers on its own during a meeting (macOS ReplyMode).</summary>
public enum ReplyMode
{
    /// <summary>Answer what the other person asks; skip greetings and small talk.</summary>
    Questions,
    /// <summary>Answer every time the other person finishes speaking.</summary>
    Everything,
    /// <summary>Never answer on its own; the user asks with Answer now or Ctrl+Alt+Enter.</summary>
    OnRequest,
}

/// <summary>
/// Pure decisions behind <see cref="ReplyMode"/> (macOS ReplyModePolicy.swift), free of
/// UI and services so the policy suite can test them directly.
/// </summary>
public static class ReplyModePolicy
{
    public const int MinimumWordsForEverything = 3;
    public const int MinimumWordsForPauseAnswer = 4;
    public static readonly double[] PauseChoices = [2, 3, 5];
    public static readonly ReplyMode[] Modes = [ReplyMode.Questions, ReplyMode.Everything, ReplyMode.OnRequest];

    public static ReplyMode Parse(string? value) => value switch
    {
        "everything" => ReplyMode.Everything,
        "onRequest" => ReplyMode.OnRequest,
        _ => ReplyMode.Questions,
    };

    /// <summary>Same stored values as macOS.</summary>
    public static string Key(ReplyMode mode) => mode switch
    {
        ReplyMode.Everything => "everything",
        ReplyMode.OnRequest => "onRequest",
        _ => "questions",
    };

    public static string Title(ReplyMode mode) => mode switch
    {
        ReplyMode.Everything => "Everything they say",
        ReplyMode.OnRequest => "Only when I ask",
        _ => "Questions only",
    };

    public static string Detail(ReplyMode mode) => mode switch
    {
        ReplyMode.Everything => "Answers every time the other person finishes speaking, question or not.",
        ReplyMode.OnRequest => "Nothing is answered on its own. Press Answer now or Ctrl+Alt+Enter when you want one.",
        _ => "Answers when the other person asks something. Greetings and small talk are skipped.",
    };

    public static string MenuTitle(ReplyMode mode) => $"Answers: {Title(mode)}";

    public static double ValidPauseSeconds(double seconds) => Array.IndexOf(PauseChoices, seconds) >= 0 ? seconds : 3;

    public static int WordCount(string? text) =>
        string.IsNullOrWhiteSpace(text) ? 0 : text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Length;

    public static bool AnswersAutomatically(ReplyMode mode) => mode != ReplyMode.OnRequest;

    public static bool AllowsSpeculation(ReplyMode mode) => mode != ReplyMode.OnRequest;

    /// <summary>"Everything they say" answers the other person's finished turn without the question router.</summary>
    public static bool BypassesRouting(ReplyMode mode, bool isOtherSpeaker, bool isMicrophoneOnly, int words) =>
        mode == ReplyMode.Everything && isOtherSpeaker && !isMicrophoneOnly && words >= MinimumWordsForEverything;

    /// <summary>A turn the router skipped can still be answered once the other person goes quiet.</summary>
    public static bool WaitsForPause(ReplyMode mode, bool enabled, bool isOtherSpeaker, int words) =>
        mode == ReplyMode.Questions && enabled && isOtherSpeaker && words >= MinimumWordsForPauseAnswer;

    /// <summary>
    /// At the end of the pause: answer only if the skipped speech is still the latest thing anyone
    /// said (a merged follow-on sentence contains it), nobody is speaking and no answer is running.
    /// </summary>
    public static bool PauseAnswerStillValid(string skippedText, string? latestText, bool latestIsOtherSpeaker, bool someoneSpeaking, bool isGenerating) =>
        latestText is not null && latestIsOtherSpeaker && !someoneSpeaking && !isGenerating &&
        latestText.Contains(skippedText, StringComparison.Ordinal);

    public static string SkippedNotice(bool isWaitingForMore, double? pauseSeconds)
    {
        if (isWaitingForMore) return "Waiting for them to finish the question…";
        if (pauseSeconds is { } seconds) return $"Not a question. Answering in {(int)seconds}s if they stay quiet.";
        return "Not a question, so no answer. Press Answer now if you want one.";
    }
}
