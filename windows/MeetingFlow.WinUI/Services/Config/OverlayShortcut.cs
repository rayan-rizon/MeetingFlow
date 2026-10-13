namespace MeetingFlow.WinUI.Services;

public sealed record OverlayShortcut(string Id, string DisplayName, uint Modifiers, uint Key)
{
    public const string DefaultId = "ctrlShiftSpace";
    public static IReadOnlyList<OverlayShortcut> Options { get; } =
    [
        new(DefaultId, "Ctrl+Shift+Space", 0x0002 | 0x0004, 0x20),
        new("ctrlAltSpace", "Ctrl+Alt+Space", 0x0002 | 0x0001, 0x20),
        new("ctrlAltM", "Ctrl+Alt+M", 0x0002 | 0x0001, 0x4D),
        new("ctrlShiftBackslash", "Ctrl+Shift+\\", 0x0002 | 0x0004, 0xDC),
        new("ctrlShiftGrave", "Ctrl+Shift+`", 0x0002 | 0x0004, 0xC0),
    ];

    public static OverlayShortcut Resolve(string? id) =>
        Options.FirstOrDefault(option => option.Id == id) ?? Options[0];
}
