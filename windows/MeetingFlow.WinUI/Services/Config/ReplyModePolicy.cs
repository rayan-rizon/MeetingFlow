using System;
using uniffi.meeting_flow_core;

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
/// Pure decisions behind <see cref="ReplyMode"/>. The rules are the shared core's
/// (<c>reply_mode.rs</c>), the same functions macOS calls; titles and details stay
/// here because they name this platform's shortcut.
/// </summary>
public static class ReplyModePolicy
{
    public static readonly double[] PauseChoices = [.. MeetingFlowCoreMethods.AutoReplyPauseChoices()];
    public static readonly ReplyMode[] Modes = [ReplyMode.Questions, ReplyMode.Everything, ReplyMode.OnRequest];

    private static AutoReplyMode Core(ReplyMode mode) => mode switch
    {
        ReplyMode.Everything => AutoReplyMode.Everything,
        ReplyMode.OnRequest => AutoReplyMode.OnRequest,
        _ => AutoReplyMode.Questions,
    };

    public static ReplyMode Parse(string? value) => MeetingFlowCoreMethods.AutoReplyModeFromKey(value) switch
    {
        AutoReplyMode.Everything => ReplyMode.Everything,
        AutoReplyMode.OnRequest => ReplyMode.OnRequest,
        _ => ReplyMode.Questions,
    };

    /// <summary>Same stored values as macOS.</summary>
    public static string Key(ReplyMode mode) => MeetingFlowCoreMethods.AutoReplyModeKey(Core(mode));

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

    public static double ValidPauseSeconds(double seconds) => MeetingFlowCoreMethods.AutoReplyValidPauseSeconds(seconds);

    public static int WordCount(string? text) =>
        string.IsNullOrWhiteSpace(text) ? 0 : text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Length;

    public static bool AnswersAutomatically(ReplyMode mode) => MeetingFlowCoreMethods.AutoReplyAnswersAutomatically(Core(mode));

    public static bool AllowsSpeculation(ReplyMode mode) => MeetingFlowCoreMethods.AutoReplyAllowsSpeculation(Core(mode));

    /// <summary>"Everything they say" answers the other person's finished turn without the question router.</summary>
    public static bool BypassesRouting(ReplyMode mode, bool isOtherSpeaker, bool isMicrophoneOnly, int words) =>
        MeetingFlowCoreMethods.AutoReplyBypassesRouting(Core(mode), isOtherSpeaker, isMicrophoneOnly, (uint)Math.Max(0, words));

    /// <summary>A turn the router skipped can still be answered once the other person goes quiet.</summary>
    public static bool WaitsForPause(ReplyMode mode, bool enabled, bool isOtherSpeaker, int words) =>
        MeetingFlowCoreMethods.AutoReplyWaitsForPause(Core(mode), enabled, isOtherSpeaker, (uint)Math.Max(0, words));

    /// <summary>
    /// At the end of the pause: answer only if the skipped speech is still the latest thing anyone
    /// said, nobody is speaking and no answer is running. The latest turn still counts when it is
    /// the skipped turn (same id) or a merged follow-on sentence that contains it.
    /// </summary>
    public static bool PauseAnswerStillValid(string skippedText, string? latestText, bool latestIsOtherSpeaker, bool someoneSpeaking, bool isGenerating,
        Guid? skippedId = null, Guid? latestId = null) =>
        MeetingFlowCoreMethods.AutoReplyPauseAnswerStillValid(
            skippedId?.ToString(), skippedText,
            latestText is null ? null : new AutoReplyLatestTurn(@id: latestId?.ToString(), @text: latestText, @isOtherSpeaker: latestIsOtherSpeaker),
            someoneSpeaking, isGenerating);

    public static string SkippedNotice(bool isWaitingForMore, double? pauseSeconds) =>
        MeetingFlowCoreMethods.AutoReplySkippedNotice(isWaitingForMore, pauseSeconds);
}
