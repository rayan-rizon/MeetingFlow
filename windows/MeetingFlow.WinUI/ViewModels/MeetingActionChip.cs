using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.ViewModels;

/// <summary>A refine chip as drawn: its label plus the number Ctrl+Alt runs it with.</summary>
public sealed record MeetingActionChip
{
    private static readonly IReadOnlyDictionary<string, string> Icons = new Dictionary<string, string>
    {
        ["clarify"] = "intent-clarify",
        ["shorter"] = "intent-shorter",
        ["giveExample"] = "ph:lightbulb",
        ["moreTechnical"] = "intent-technical",
        ["strongerResult"] = "intent-result",
        ["discovery"] = "ph:chats-circle",
        ["handleObjection"] = "intent-branch",
        ["nextStep"] = "intent-next",
        ["recap"] = "intent-recap",
        ["decision"] = "ph:check-circle",
        ["action"] = "intent-checklist",
    };

    public required string Key { get; init; }
    public required string Label { get; init; }
    public required string Number { get; init; }
    public required string ToolTip { get; init; }
    public bool Revealed { get; init; }

    public bool HasNumber => Number.Length > 0;
    public string Icon => Icons.GetValueOrDefault(Key, "ph:chat-text");
    public double IconOpacity => Revealed && HasNumber ? 0 : 1;
    /// <summary>The number shows only while Ctrl+Alt is held; its slot is kept either way.</summary>
    public double NumberOpacity => Revealed ? 1 : 0;

    public static MeetingActionChip For(MeetingAction action, int index, bool numbered, bool revealed = false) => new()
    {
        Key = action.Key,
        Label = action.Label,
        Number = numbered ? (index + 1).ToString() : string.Empty,
        ToolTip = numbered ? $"{action.Label} (Ctrl+Alt+{index + 1})" : action.Label,
        Revealed = numbered && revealed,
    };
}
