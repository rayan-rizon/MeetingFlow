namespace MeetingFlow.WinUI.Services;

/// <summary>
/// When a shortcut is registered with Windows. Anything outside <see cref="Anytime"/> exists
/// only for part of the day, so it never takes a key from another app otherwise
/// (macOS <c>ShortcutScope</c>).
/// </summary>
public enum ShortcutScope
{
    Anytime,
    Meeting,
    CapturePanel,
}

/// <summary>One shortcut as the user reads it (macOS <c>ShortcutEntry</c>).</summary>
/// <param name="Keys">Key caps in press order, e.g. <c>["Ctrl", "Alt", "G"]</c>.</param>
/// <param name="VirtualKeys">
/// The virtual-key codes this entry holds with Ctrl+Alt. Empty for the show/hide shortcut,
/// which the user can rebind to something that is not Ctrl+Alt.
/// </param>
public sealed record ShortcutEntry(
    string Id, ShortcutScope Scope, string Title, IReadOnlyList<string> Keys, IReadOnlyList<uint> VirtualKeys)
{
    /// <summary>"Ctrl+Alt+G", for tooltips and Settings.</summary>
    public string Label => string.Join("+", Keys);
}

/// <summary>One scope with its entries, as Settings and the cheat sheet draw it.</summary>
public sealed record ShortcutGroup(ShortcutScope Scope, string Title, string Caption, IReadOnlyList<ShortcutEntry> Entries)
{
    /// <summary>XAML cannot upper-case a binding, so the cheat sheet's small-caps heading is made here.</summary>
    public string Heading => Title.ToUpperInvariant();
}

/// <summary>
/// The single list of shortcuts: Settings, the Ctrl+Alt+/ cheat sheet and the collision tests all
/// read it, and <c>HotkeyService</c> registers the keys named here (macOS <c>ShortcutCatalog</c>).
/// Ordered the way a meeting goes — what you reach for first comes first.
/// </summary>
public static class ShortcutCatalog
{
    /// <summary>Virtual-key codes (winuser.h). Plain numbers so the catalog stays testable off Windows.</summary>
    public static class Vk
    {
        public const uint Enter = 0x0D;
        public const uint Left = 0x25, Up = 0x26, Right = 0x27, Down = 0x28;
        public const uint D1 = 0x31;                       // D1…D5 are 0x31…0x35
        public const uint A = 0x41, B = 0x42, C = 0x43, G = 0x47, J = 0x4A, K = 0x4B, L = 0x4C,
                          N = 0x4E, O = 0x4F, P = 0x50, R = 0x52, S = 0x53, T = 0x54;
        public const uint Slash = 0xBF;                    // VK_OEM_2 on a US layout
        public const uint OpenBracket = 0xDB, CloseBracket = 0xDD;
    }

    public const int RefineCount = 5;

    private static readonly string[] Chord = ["Ctrl", "Alt"];

    private static string[] Chorded(string key) => [.. Chord, key];

    /// <summary>The catalog with the user's chosen show/hide shortcut as its first entry.</summary>
    public static IReadOnlyList<ShortcutEntry> For(string? overlayShortcutId) =>
    [
        new("toggle", ShortcutScope.Anytime, "Show or hide the overlay",
            OverlayShortcut.Resolve(overlayShortcutId).DisplayName.Split('+'), []),
        new("startStop", ShortcutScope.Anytime, "Start a meeting · press twice to end it", Chorded("G"), [Vk.G]),
        new("capture", ShortcutScope.Anytime, "Read the screen", Chorded("S"), [Vk.S]),
        new("selectArea", ShortcutScope.Anytime, "Add an area to ask about", Chorded("A"), [Vk.A]),
        new("recapture", ShortcutScope.Anytime, "Capture the last area again", Chorded("R"), [Vk.R]),
        new("clickThrough", ShortcutScope.Anytime, "Let clicks pass through the overlay", Chorded("P"), [Vk.P]),
        new("move", ShortcutScope.Anytime, "Move the overlay", Chorded("Arrows"), [Vk.Left, Vk.Right, Vk.Up, Vk.Down]),
        new("cheatSheet", ShortcutScope.Anytime, "Show every shortcut", Chorded("/"), [Vk.Slash]),
        new("toggleApp", ShortcutScope.Anytime, "Show or hide Meeting Flow", Chorded("O"), [Vk.O]),

        new("answerNow", ShortcutScope.Meeting, "Answer what was just said", Chorded("Enter"), [Vk.Enter]),
        new("refine", ShortcutScope.Meeting, "Refine the answer", Chorded("1–5"),
            [.. Enumerable.Range(0, RefineCount).Select(index => Vk.D1 + (uint)index)]),
        new("copy", ShortcutScope.Meeting, "Copy the answer", Chorded("C"), [Vk.C]),
        new("browse", ShortcutScope.Meeting, "Earlier or newer answer", Chorded("[ ]"), [Vk.OpenBracket, Vk.CloseBracket]),
        new("note", ShortcutScope.Meeting, "Tell AI what to change, or ask it something", Chorded("N"), [Vk.N]),
        new("pause", ShortcutScope.Meeting, "Pause or resume listening", Chorded("L"), [Vk.L]),
        new("glance", ShortcutScope.Meeting, "Key points only (Glance mode)", Chorded("B"), [Vk.B]),

        new("panelScroll", ShortcutScope.CapturePanel, "Scroll the result", Chorded("J K"), [Vk.J, Vk.K]),
        new("panelTab", ShortcutScope.CapturePanel, "Switch tab and take the keyboard", Chorded("T"), [Vk.T]),
    ];

    /// <summary>The catalog with the default show/hide shortcut — for tooltips of fixed keys.</summary>
    public static IReadOnlyList<ShortcutEntry> All { get; } = For(null);

    public static IReadOnlyList<ShortcutEntry> EntriesIn(ShortcutScope scope, string? overlayShortcutId = null) =>
        [.. For(overlayShortcutId).Where(entry => entry.Scope == scope)];

    /// <summary>Settings and the cheat sheet draw the same groups, in the same order.</summary>
    public static IReadOnlyList<ShortcutGroup> Groups(string? overlayShortcutId = null) =>
    [
        .. Enum.GetValues<ShortcutScope>().Select(scope =>
            new ShortcutGroup(scope, ScopeTitle(scope), ScopeCaption(scope), EntriesIn(scope, overlayShortcutId))),
    ];

    public static string ScopeTitle(ShortcutScope scope) => scope switch
    {
        ShortcutScope.Anytime => "Anytime",
        ShortcutScope.Meeting => "During a meeting",
        _ => "While the screen panel is open",
    };

    public static string ScopeCaption(ShortcutScope scope) => scope switch
    {
        ShortcutScope.Anytime => "Work in or out of a meeting.",
        ShortcutScope.Meeting => "On only while a meeting runs, so other apps keep these keys the rest of the day.",
        _ => "On only while the screen panel is open.",
    };

    // Tooltips that name the key. Here rather than in the view model so a test can pin them.

    public static string StartStopHelp(bool listening) => listening
        ? $"Stop the meeting and build the report ({Label("startStop")} twice)"
        : $"Start a meeting ({Label("startStop")})";

    public static string PauseHelp(bool paused) => paused
        ? $"Resume listening to the meeting ({Label("pause")})"
        : $"Pause audio capture; requested AI actions still use credits ({Label("pause")})";

    public static string GlanceHelp => $"Glance mode: key points only ({Label("glance")})";

    public static string CopyHelp => $"Copy the answer ({Label("copy")})";

    /// <summary>"Ctrl+Alt+G" for a catalog id, for tooltips and toasts. Empty for an unknown id.</summary>
    public static string Label(string id) => All.FirstOrDefault(entry => entry.Id == id)?.Label ?? "";
}
