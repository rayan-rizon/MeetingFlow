namespace MeetingFlow.WinUI.Services;

/// <summary>
/// When a shortcut is registered with Windows. Anything outside <see cref="Anytime"/> exists
/// only for part of the day, so it never takes a key from another app otherwise
/// (macOS <c>ShortcutScope</c>).
/// </summary>
public enum ShortcutScope
{
    Anytime,
    /// <summary>While Meeting Flow is on screen, or a meeting runs. Hiding the app gives the keys back.</summary>
    OnScreen,
    Meeting,
    /// <summary>For the seconds an answer is being written.</summary>
    AnswerWriting,
    CapturePanel,
}

/// <summary>One key in the strip held Ctrl+Alt shows along the overlay (macOS <c>ShortcutHintStrip</c>).</summary>
public sealed record ShortcutHint(string Keys, string Title);

/// <summary>One shortcut as the user reads it (macOS <c>ShortcutEntry</c>).</summary>
/// <param name="Keys">Key caps in press order, e.g. <c>["Ctrl", "Alt", "G"]</c>.</param>
/// <param name="VirtualKeys">
/// The virtual-key codes this entry holds, with <see cref="ShortcutEntry.Modifiers"/>. Empty for a shortcut
/// the user made and has not given a key yet.
/// </param>
public sealed record ShortcutEntry(
    string Id, ShortcutScope Scope, string Title, IReadOnlyList<string> Keys, IReadOnlyList<uint> VirtualKeys)
{
    /// <summary>"Ctrl+Alt+G", for tooltips and Settings.</summary>
    public string Label => string.Join("+", Keys);

    /// <summary>The modifiers every key in <see cref="VirtualKeys"/> is held with. Ctrl+Alt unless the user rebound it.</summary>
    public uint Modifiers { get; init; } = ShortcutChord.CtrlAlt;

    /// <summary>The user can put another key on it. Keys that work as a set (arrows, 1–5…) cannot move one by one.</summary>
    public bool Rebindable { get; init; }

    /// <summary>A shortcut the user made: it can be renamed and deleted, and has no default key.</summary>
    public bool IsCustom { get; init; }

    /// <summary>Where a rebindable shortcut starts; null for the rest.</summary>
    public ShortcutChord? Default { get; init; }

    /// <summary>Whether a key is on it. Built-ins always have one; a custom shortcut starts without.</summary>
    public bool HasKey => VirtualKeys.Count > 0 || Keys.Count > 0;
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
        public const uint Enter = 0x0D, Escape = 0x1B;
        public const uint Left = 0x25, Up = 0x26, Right = 0x27, Down = 0x28;
        public const uint D1 = 0x31;                       // D1…D5 are 0x31…0x35
        public const uint A = 0x41, B = 0x42, C = 0x43, G = 0x47, J = 0x4A, K = 0x4B, L = 0x4C,
                          N = 0x4E, O = 0x4F, P = 0x50, R = 0x52, S = 0x53, T = 0x54, V = 0x56;
        public const uint Slash = 0xBF;                    // VK_OEM_2 on a US layout
        public const uint OpenBracket = 0xDB, CloseBracket = 0xDD;
    }

    public const int RefineCount = 5;

    private static readonly string[] Chord = ["Ctrl", "Alt"];

    private static string[] Chorded(string key) => [.. Chord, key];

    /// <summary>
    /// The show/hide preset this install started with (<c>AppPreferences.OverlayShortcutId</c>). It is where that
    /// shortcut goes back to; set once at startup so the catalog stays free of app state.
    /// </summary>
    public static string? LegacyOverlayShortcutId { get; set; }

    private static ShortcutChord PresetChord(string? overlayShortcutId)
    {
        var preset = OverlayShortcut.Resolve(overlayShortcutId ?? LegacyOverlayShortcutId);
        return new(preset.Modifiers, preset.Key);
    }

    /// <summary>Where each rebindable shortcut starts: Ctrl+Alt + a key, except show/hide (its preset).</summary>
    public static ShortcutChord? DefaultChord(string id, string? overlayShortcutId = null) => id switch
    {
        "toggle" => PresetChord(overlayShortcutId),
        "capture" => new(ShortcutChord.Ctrl, Vk.K),
        "selectArea" => new(ShortcutChord.CtrlAlt, Vk.A),
        "recapture" => new(ShortcutChord.CtrlAlt, Vk.R),
        "lastCapture" => new(ShortcutChord.CtrlAlt, Vk.V),
        "clickThrough" => new(ShortcutChord.CtrlAlt, Vk.P),
        "cheatSheet" => new(ShortcutChord.CtrlAlt, Vk.Slash),
        "toggleApp" => new(ShortcutChord.CtrlAlt, Vk.O),
        "answerNow" => new(ShortcutChord.Alt, Vk.Enter),
        "copy" => new(ShortcutChord.CtrlAlt, Vk.C),
        "note" => new(ShortcutChord.Ctrl, Vk.J),
        "pause" => new(ShortcutChord.CtrlAlt, Vk.L),
        "glance" => new(ShortcutChord.CtrlAlt, Vk.B),
        // Esc on its own, like every other "stop": registered only while an answer is being
        // written, so it is never taken from other apps longer.
        "stopAnswer" => new(0, Vk.Escape),
        _ => null,
    };

    /// <summary>The key in force for a rebindable shortcut: the user's choice, else its default.</summary>
    public static ShortcutChord? BoundChord(string id) =>
        ShortcutBindingStore.Current.Override(id) ?? DefaultChord(id);

    private static ShortcutEntry Bound(string id, ShortcutScope scope, string title, string? overlayShortcutId)
    {
        var fallback = DefaultChord(id, overlayShortcutId);
        var chord = ShortcutBindingStore.Current.Override(id) ?? fallback;
        return new(id, scope, title, chord?.Keys ?? [], chord is null ? [] : [chord.Key])
        {
            Modifiers = chord?.Modifiers ?? 0,
            Rebindable = true,
            Default = fallback,
        };
    }

    /// <summary>The user's own shortcuts, as meeting entries. One with no key yet has empty keys and takes nothing from an app.</summary>
    private static IEnumerable<ShortcutEntry> CustomEntries() =>
        ShortcutBindingStore.Current.Custom.Select(shortcut => new ShortcutEntry(
            shortcut.Id, ShortcutScope.Meeting, shortcut.Name,
            shortcut.Chord?.Keys ?? Array.Empty<string>(),
            shortcut.Chord is { } chord ? new[] { chord.Key } : Array.Empty<uint>())
        {
            Modifiers = shortcut.Chord?.Modifiers ?? ShortcutChord.CtrlAlt,
            IsCustom = true,
        });

    /// <summary>The catalog with the user's keys in force and the show/hide shortcut as its first entry.</summary>
    public static IReadOnlyList<ShortcutEntry> For(string? overlayShortcutId) =>
    [
        Bound("toggle", ShortcutScope.Anytime, "Show or hide the overlay", overlayShortcutId),
        Bound("startStop", ShortcutScope.Anytime, "Start a meeting · press twice to end it", overlayShortcutId),
        Bound("selectArea", ShortcutScope.Anytime, "Add an area to ask about", overlayShortcutId),
        Bound("cheatSheet", ShortcutScope.Anytime, "Show every shortcut", overlayShortcutId),
        Bound("toggleApp", ShortcutScope.Anytime, "Show or hide Meeting Flow", overlayShortcutId),

        // Ctrl+Alt+Arrows and Ctrl+Alt+S are taken by editors and drivers, so these give their
        // keys back while Meeting Flow is hidden (macOS ShortcutScope.onScreen).
        Bound("capture", ShortcutScope.OnScreen, "Read the screen", overlayShortcutId),
        Bound("recapture", ShortcutScope.OnScreen, "Capture the last area again", overlayShortcutId),
        Bound("lastCapture", ShortcutScope.OnScreen, "Show or hide the last screen reading", overlayShortcutId),
        Bound("clickThrough", ShortcutScope.OnScreen, "Let clicks pass through the overlay", overlayShortcutId),
        new("move", ShortcutScope.OnScreen, "Move the overlay", Chorded("Arrows"), [Vk.Left, Vk.Right, Vk.Up, Vk.Down]),

        Bound("answerNow", ShortcutScope.Meeting, "Answer what was just said", overlayShortcutId),
        new("refine", ShortcutScope.Meeting, "Refine the answer", Chorded("1–5"),
            [.. Enumerable.Range(0, RefineCount).Select(index => Vk.D1 + (uint)index)]),
        new("alternates", ShortcutScope.Meeting, "More responses, or generate alternates", Chorded("6"), [Vk.D1 + 5]),
        Bound("copy", ShortcutScope.Meeting, "Copy the answer", overlayShortcutId),
        Bound("note", ShortcutScope.Meeting, "Tell AI what to change, or ask it something", overlayShortcutId),
        Bound("pause", ShortcutScope.Meeting, "Pause or resume listening", overlayShortcutId),
        Bound("glance", ShortcutScope.Meeting, "Key points only (Glance mode)", overlayShortcutId),
        // Two keys, not three: scrolling is what you do most while reading (macOS ⌥↓ / ⌥↑). Held only
        // while the answer is on screen in a meeting, or the screen panel is open.
        new("scroll", ShortcutScope.Meeting, "Scroll the answer, or the screen panel when it is open", ["Alt", "↓ ↑"], [Vk.Down, Vk.Up])
        {
            Modifiers = ShortcutChord.Alt,
        },
        // macOS ⌥← / ⌥→: same modifier and same hold as scrolling.
        new("browse", ShortcutScope.Meeting, "Earlier or newer answer", ["Alt", "← →"], [Vk.Left, Vk.Right])
        {
            Modifiers = ShortcutChord.Alt,
        },
        .. CustomEntries(),

        Bound("stopAnswer", ShortcutScope.AnswerWriting, "Stop the answer", overlayShortcutId),

        new("panelTab", ShortcutScope.CapturePanel, "Switch tab and take the keyboard", Chorded("T"), [Vk.T]),
        // Plain keys inside the panel, once it has the keyboard. Listed so they can be found; they hold
        // no global key, so they cannot clash with anything.
        new("panelAsk", ShortcutScope.CapturePanel, "Run a suggested follow-up", ["1–6"], []),
        new("panelScroll", ShortcutScope.CapturePanel, "Scroll the panel", ["J", "K"], []),
        new("panelRun", ShortcutScope.CapturePanel, "Run the examples again", ["E"], []),
        new("panelRegenerate", ShortcutScope.CapturePanel, "Write a different solution", ["R"], []),
        new("panelType", ShortcutScope.CapturePanel, "Typing mode: big code, line by line", ["L"], []),
        new("panelCopy", ShortcutScope.CapturePanel, "Copy the code, or what to say", ["C"], []),
        new("panelHistory", ShortcutScope.CapturePanel, "Earlier or later reading", ["←", "→"], []),
        new("panelClose", ShortcutScope.CapturePanel, "Stop, or close the panel", ["Esc"], []),
    ];

    /// <summary>The catalog with the user's keys — for tooltips of keys that can move.</summary>
    public static IReadOnlyList<ShortcutEntry> All => For(null);

    /// <summary>
    /// Entries of one scope. A custom shortcut with no key is left out unless <paramref name="includeUnbound"/>:
    /// the cheat sheet lists what a key does, and Settings lists what you could still give a key.
    /// </summary>
    public static IReadOnlyList<ShortcutEntry> EntriesIn(ShortcutScope scope, string? overlayShortcutId = null, bool includeUnbound = false) =>
        [.. For(overlayShortcutId).Where(entry => entry.Scope == scope && (includeUnbound || entry.HasKey))];

    /// <summary>
    /// Why <paramref name="chord"/> cannot go on <paramref name="id"/>, or null when it can. Putting a shortcut back on
    /// its own default is always allowed — it is the way out of any muddle — unless something took it since.
    /// </summary>
    public static ShortcutError? Validate(string id, ShortcutChord chord, string? overlayShortcutId = null)
    {
        foreach (var entry in For(overlayShortcutId))
            if (entry.Id != id && entry.VirtualKeys.Contains(chord.Key) && entry.Modifiers == chord.Modifiers)
                return new(ShortcutErrorKind.Taken, entry.Title);
        return chord == DefaultChord(id, overlayShortcutId) ? null : ShortcutRules.SystemError(chord);
    }

    /// <summary>Binds <paramref name="id"/> (built-in or yours) to <paramref name="chord"/>, or says why it cannot be.</summary>
    public static ShortcutError? TrySetChord(string id, ShortcutChord chord, string? overlayShortcutId = null)
    {
        if (Validate(id, chord, overlayShortcutId) is { } error) return error;
        if (id.StartsWith(CustomShortcut.IdPrefix, StringComparison.Ordinal))
            ShortcutBindingStore.Current.SetCustomChord(id, chord);
        else
            ShortcutBindingStore.Current.SetOverride(id, chord, DefaultChord(id, overlayShortcutId));
        return null;
    }

    /// <summary>Settings and the cheat sheet draw the same groups, in the same order.</summary>
    public static IReadOnlyList<ShortcutGroup> Groups(string? overlayShortcutId = null, bool includeUnbound = false) =>
    [
        .. Enum.GetValues<ShortcutScope>().Select(scope =>
            new ShortcutGroup(scope, ScopeTitle(scope), ScopeCaption(scope), EntriesIn(scope, overlayShortcutId, includeUnbound))),
    ];

    public static string ScopeTitle(ShortcutScope scope) => scope switch
    {
        ShortcutScope.Anytime => "Anytime",
        ShortcutScope.OnScreen => "While Meeting Flow is on screen",
        ShortcutScope.Meeting => "During a meeting",
        ShortcutScope.AnswerWriting => "While an answer is being written",
        _ => "While the screen panel is open",
    };

    public static string ScopeCaption(ShortcutScope scope) => scope switch
    {
        ShortcutScope.Anytime => "Work in or out of a meeting.",
        ShortcutScope.OnScreen => "Off while you have hidden Meeting Flow and no meeting runs, so apps like your editor and browser get these keys back.",
        ShortcutScope.Meeting => "On only while a meeting runs, so other apps keep these keys the rest of the day.",
        ShortcutScope.AnswerWriting => "On only for the seconds an answer is being written.",
        _ => "On only while the screen panel is open.",
    };

    // Tooltips that name the key. Here rather than in the view model so a test can pin them.

    public static string StartStopHelp(bool listening)
    {
        var label = Label("startStop");
        var action = listening ? "Stop the meeting (asks to confirm)" : "Start a meeting";
        if (string.IsNullOrEmpty(label)) return action;
        return listening ? $"Stop the meeting (press {label} twice to confirm)" : $"Start a meeting ({label})";
    }

    public static string PauseHelp(bool paused) => paused
        ? $"Resume listening to the meeting ({Label("pause")})"
        : $"Pause audio capture ({Label("pause")})";

    public static string GlanceHelp => $"Glance mode: key points only ({Label("glance")})";

    public static string CopyHelp => $"Copy the answer ({Label("copy")})";

    /// <summary>
    /// The keys for what the overlay can do right now, shown while Ctrl+Alt is held (macOS
    /// <c>ShortcutHintStrip</c>). From the catalog, so a rebound key is the one listed.
    /// </summary>
    public static IReadOnlyList<ShortcutHint> HintStrip(bool isMeeting, bool isWriting)
    {
        var ids = new List<string>();
        if (isWriting) ids.Add("stopAnswer");
        ids.AddRange(isMeeting
            // Only what matters in the moment (macOS ShortcutHintStrip); the rest is in the cheat sheet.
            ? ["answerNow", "toggle", "capture", "note", "pause"]
            : ["startStop", "capture"]);
        ids.Add("cheatSheet");
        var all = All;
        return [.. ids
            .Select(id => all.FirstOrDefault(entry => entry.Id == id && entry.HasKey))
            .OfType<ShortcutEntry>()
            .Select(entry => new ShortcutHint(entry.Label, HintTitle(entry.Id) ?? entry.Title))];
    }

    /// <summary>How long Ctrl+Alt must be held: a chord pressed at normal speed never flashes hints.</summary>
    public static readonly TimeSpan HintHoldDelay = TimeSpan.FromMilliseconds(450);

    /// <summary>Exactly Ctrl+Alt — with Shift or Win as well it is some other app's shortcut.</summary>
    public static bool IsHintChord(bool ctrl, bool alt, bool shift, bool win) => ctrl && alt && !shift && !win;

    /// <summary>The strip has one line per key, so it uses the short words.</summary>
    public static string? HintTitle(string id) => id switch
    {
        "stopAnswer" => "Stop",
        "answerNow" => "Answer",
        "scroll" => "Scroll",
        "browse" => "Earlier answer",
        "refine" => "Refine",
        "note" => "Steer or ask",
        "startStop" => "Start meeting",
        "capture" => "Read screen",
        "selectArea" => "Select area",
        "toggle" => "Show / hide",
        "pause" => "Pause",
        "glance" => "Key points",
        "cheatSheet" => "All shortcuts",
        _ => null,
    };

    /// <summary>"Ctrl+Alt+G" for a catalog id, for tooltips and toasts. Empty for an unknown id.</summary>
    public static string Label(string id) => All.FirstOrDefault(entry => entry.Id == id)?.Label ?? "";
}

/// <summary>
/// A whole set of keys, applied in one click from Settings › Shortcuts (macOS <c>ShortcutPreset</c>). Function
/// keys type nothing, so they are safe on their own: one key on a desk keyboard, Fn + the key on many laptops,
/// and what a Stream Deck or a mouse with extra buttons sends. A preset moves only the keys reached for in a
/// meeting; everything else keeps its default.
/// </summary>
public enum ShortcutPreset
{
    Standard,
    FunctionKeys,
}

public static class ShortcutPresets
{
    private const uint F6 = 0x75, F7 = 0x76, F8 = 0x77, F9 = 0x78, F10 = 0x79;

    public static string Title(ShortcutPreset preset) => preset switch
    {
        ShortcutPreset.FunctionKeys => "Function keys",
        _ => "Default",
    };

    public static string Detail(ShortcutPreset preset) => preset switch
    {
        ShortcutPreset.FunctionKeys => "F6 answer, F7 select area, F8 read screen, F9 ask, F10 pause. Some laptops need Fn as well.",
        _ => "Ctrl+K Screen, Alt+Enter Answer, Ctrl+J Ask.",
    };

    /// <summary>The keys a preset sets. Ids it does not list stay at their default.</summary>
    public static IReadOnlyDictionary<string, ShortcutChord> Bindings(ShortcutPreset preset) => preset switch
    {
        ShortcutPreset.FunctionKeys => new Dictionary<string, ShortcutChord>
        {
            ["answerNow"] = new(0, F6),
            ["selectArea"] = new(0, F7),
            ["capture"] = new(0, F8),
            ["note"] = new(0, F9),
            ["pause"] = new(0, F10),
        },
        _ => new Dictionary<string, ShortcutChord>(),
    };

    /// <summary>The preset the user's keys match, or null once they changed a key by hand.</summary>
    public static ShortcutPreset? Current()
    {
        foreach (var preset in Enum.GetValues<ShortcutPreset>())
        {
            var bindings = Bindings(preset);
            var matches = ShortcutCatalog.All
                .Where(entry => entry.Rebindable && entry.Id != "toggle")
                .All(entry => ShortcutCatalog.BoundChord(entry.Id) == (bindings.TryGetValue(entry.Id, out var chord) ? chord : ShortcutCatalog.DefaultChord(entry.Id)));
            if (matches) return preset;
        }
        return null;
    }

    /// <summary>
    /// Every built-in key back to its default, then this preset's keys. Returns the ids whose key could not be
    /// set — taken by one of the user's own shortcuts — which keep their default.
    /// </summary>
    public static IReadOnlyList<string> Apply(ShortcutPreset preset)
    {
        ShortcutBindingStore.Current.ResetAll();
        var failed = new List<string>();
        foreach (var (id, chord) in Bindings(preset).OrderBy(pair => pair.Key, StringComparer.Ordinal))
            if (ShortcutCatalog.TrySetChord(id, chord) is not null) failed.Add(id);
        return failed;
    }
}
