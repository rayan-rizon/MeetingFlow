using System.Text.Json;
using System.Text.Json.Serialization;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// One key plus modifiers, as <c>RegisterHotKey</c> wants them (macOS <c>ShortcutBinding</c>).
/// <see cref="Modifiers"/> uses the Win32 bits: Alt 1, Ctrl 2, Shift 4, Win 8.
/// </summary>
public sealed record ShortcutChord(uint Modifiers, uint Key)
{
    public const uint Alt = 0x0001, Ctrl = 0x0002, Shift = 0x0004, Win = 0x0008;
    public const uint CtrlAlt = Ctrl | Alt;

    /// <summary>Key caps in press order, e.g. <c>["Ctrl", "Alt", "G"]</c>.</summary>
    [JsonIgnore]
    public IReadOnlyList<string> Keys
    {
        get
        {
            var caps = new List<string>();
            if ((Modifiers & Ctrl) != 0) caps.Add("Ctrl");
            if ((Modifiers & Alt) != 0) caps.Add("Alt");
            if ((Modifiers & Shift) != 0) caps.Add("Shift");
            if ((Modifiers & Win) != 0) caps.Add("Win");
            caps.Add(KeyNames.Label(Key));
            return caps;
        }
    }

    /// <summary>"Ctrl+Alt+G", for tooltips and Settings.</summary>
    [JsonIgnore]
    public string Label => string.Join("+", Keys);
}

/// <summary>What a virtual-key code reads as on a key cap.</summary>
public static class KeyNames
{
    public static bool IsFunctionKey(uint vk) => vk is >= 0x70 and <= 0x87;

    /// <summary>
    /// Keys that type a character. These need two modifiers (or Win) to stay out of the way of
    /// whatever app has the focus.
    /// </summary>
    public static bool IsPrintable(uint vk) =>
        vk is >= 0x30 and <= 0x39 or >= 0x41 and <= 0x5A or >= 0xBA and <= 0xC0 or >= 0xDB and <= 0xDF;

    public static string Label(uint vk) => vk switch
    {
        >= 0x30 and <= 0x39 or >= 0x41 and <= 0x5A => ((char)vk).ToString(),
        >= 0x70 and <= 0x87 => $"F{vk - 0x6F}",
        0x08 => "Backspace",
        0x09 => "Tab",
        0x0D => "Enter",
        0x1B => "Esc",
        0x20 => "Space",
        0x21 => "Page Up",
        0x22 => "Page Down",
        0x23 => "End",
        0x24 => "Home",
        0x25 => "Left",
        0x26 => "Up",
        0x27 => "Right",
        0x28 => "Down",
        0x2D => "Insert",
        0x2E => "Delete",
        0xBA => ";",
        0xBB => "=",
        0xBC => ",",
        0xBD => "-",
        0xBE => ".",
        0xBF => "/",
        0xC0 => "`",
        0xDB => "[",
        0xDC => "\\",
        0xDD => "]",
        0xDE => "'",
        _ => $"Key {vk:X2}",
    };

    /// <summary>Modifier-only presses (Ctrl, Shift, Alt, Win) are never a shortcut's key.</summary>
    public static bool IsModifier(uint vk) => vk is 0x10 or 0x11 or 0x12 or 0x5B or 0x5C or 0xA0 or 0xA1 or 0xA2 or 0xA3 or 0xA4 or 0xA5;
}

/// <summary>Why a combination was refused, in words for the person who pressed it.</summary>
public enum ShortcutErrorKind { NeedsModifier, BlocksTyping, ReservedBySystem, Taken, TypesCharacter }

public sealed record ShortcutError(ShortcutErrorKind Kind, string Detail = "")
{
    public string Message => Kind switch
    {
        ShortcutErrorKind.NeedsModifier => "Hold Ctrl or Alt with the key — on its own it would be typed into other apps.",
        ShortcutErrorKind.BlocksTyping => "Use Ctrl+Alt (or Win) with a letter or number. A single modifier would take the key from the app you are typing in.",
        ShortcutErrorKind.ReservedBySystem => $"Windows already uses {Detail}.",
        ShortcutErrorKind.TypesCharacter => $"On this keyboard that key types “{Detail}”, so taking it would stop you typing it. Pick another key, or a function key.",
        _ => $"Already used for “{Detail}”.",
    };
}

/// <summary>The rules a combination must meet to be safe to take from every other app (macOS <c>systemError</c>).</summary>
public static class ShortcutRules
{
    private static readonly (uint Modifiers, uint Key, string Name)[] Reserved =
    [
        (ShortcutChord.CtrlAlt, 0x2E, "Ctrl+Alt+Delete (secure sign-in)"),
        (ShortcutChord.CtrlAlt, 0x09, "Ctrl+Alt+Tab (sticky app switcher)"),
        (ShortcutChord.Alt, 0x09, "Alt+Tab (app switcher)"),
        (ShortcutChord.Alt, 0x73, "Alt+F4 (close window)"),
        (ShortcutChord.Ctrl | ShortcutChord.Shift, 0x1B, "Ctrl+Shift+Esc (Task Manager)"),
        (ShortcutChord.Ctrl, 0x1B, "Ctrl+Esc (Start menu)"),
        (ShortcutChord.Win, 0x4C, "Win+L (lock)"),
        (ShortcutChord.Win, 0x44, "Win+D (show desktop)"),
        (ShortcutChord.Win, 0x09, "Win+Tab (task view)"),
    ];

    /// <summary>Null when the combination is safe. Conflicts with the app's own shortcuts are checked by <see cref="ShortcutCatalog"/>.</summary>
    public static ShortcutError? SystemError(ShortcutChord chord)
    {
        foreach (var (modifiers, key, name) in Reserved)
            if (chord.Key == key && chord.Modifiers == modifiers) return new(ShortcutErrorKind.ReservedBySystem, name);

        // Function keys type nothing and are safe on their own.
        if (KeyNames.IsFunctionKey(chord.Key)) return null;

        var held = chord.Modifiers & (ShortcutChord.Ctrl | ShortcutChord.Alt | ShortcutChord.Win);
        if (held == 0) return new(ShortcutErrorKind.NeedsModifier);

        if (KeyNames.IsPrintable(chord.Key))
        {
            var ctrlAlt = (held & ShortcutChord.CtrlAlt) == ShortcutChord.CtrlAlt;
            if (!ctrlAlt && (held & ShortcutChord.Win) == 0) return new(ShortcutErrorKind.BlocksTyping);
            // On AltGr layouts Ctrl+Alt is AltGr: Ctrl+Alt+S is ś in Polish, Ctrl+Alt+Q is @ in German.
            return AltGrGuard.TypedCharacter(chord) is { } typed ? new(ShortcutErrorKind.TypesCharacter, typed) : null;
        }

        // Enter, Space, Tab, arrows…: Ctrl alone is every app's own shortcut (Ctrl+Enter sends a chat message).
        return held == ShortcutChord.Ctrl ? new(ShortcutErrorKind.BlocksTyping) : null;
    }
}

/// <summary>
/// On many keyboard layouts (Polish, German, French, Czech…) Windows treats Ctrl+Alt as AltGr, so Ctrl+Alt + a
/// letter or digit types a character: Ctrl+Alt+S is ś in Polish, Ctrl+Alt+Q is @ and Ctrl+Alt+E is € in German. A
/// global hotkey on such a combination would stop the user typing that character in every app. This asks the
/// active layout, key by key, so a US keyboard keeps every shortcut and a Polish one loses only the keys it types.
/// </summary>
public static class AltGrGuard
{
    /// <summary>
    /// What the active layout types for a key with Ctrl+Alt held (and Shift, when true), or null for nothing. Set
    /// at startup to a probe of the real layout; null off Windows (tests), where nothing is ever blocked.
    /// </summary>
    public static Func<uint, bool, string?>? Probe { get; set; }

    /// <summary>The character a Ctrl+Alt chord types on this keyboard, or null when it types nothing.</summary>
    public static string? TypedCharacter(ShortcutChord chord)
    {
        var held = chord.Modifiers;
        if ((held & ShortcutChord.CtrlAlt) != ShortcutChord.CtrlAlt || (held & ShortcutChord.Win) != 0) return null;
        if (!KeyNames.IsPrintable(chord.Key)) return null;
        return Probe?.Invoke(chord.Key, (held & ShortcutChord.Shift) != 0) is { Length: > 0 } typed ? typed : null;
    }
}

/// <summary>
/// A shortcut the user made: a name, a prompt and a key. Pressing it during a meeting sends the prompt as a
/// private note — it steers the answer on screen or, with none yet, is asked as a question
/// (macOS <c>CustomShortcut</c>).
/// </summary>
public sealed record CustomShortcut(string Id, string Name, string Prompt, ShortcutChord? Chord)
{
    /// <summary>"custom.&lt;guid&gt;". Prefixed so it can never collide with a built-in id.</summary>
    public const string IdPrefix = "custom.";
}

/// <summary>The persisted shape: the master switch, the keys the user changed, and the shortcuts they made.</summary>
public sealed class ShortcutBindingsData
{
    public bool Enabled { get; set; } = true;
    public Dictionary<string, ShortcutChord> Overrides { get; set; } = [];
    public List<CustomShortcut> Custom { get; set; } = [];
}

/// <summary>
/// The user's key choices (macOS <c>ShortcutStore</c> + <c>CustomShortcutStore</c>). Anything not overridden
/// stays at its default, so an untouched install is unchanged. Persistence is injected, so the rules are
/// testable off Windows; the app wires it to <c>AppPreferences</c> at startup.
/// </summary>
public sealed class ShortcutBindingStore
{
    /// <summary>Each custom shortcut is a registered system hotkey and a row in the cheat sheet.</summary>
    public const int MaxCustom = 8;
    /// <summary>Matches the note path, which clips a note to 600 characters.</summary>
    public const int MaxPromptLength = 600;
    public const int MaxNameLength = 32;

    private static readonly JsonSerializerOptions Json = new() { WriteIndented = false };

    private readonly Func<string?> _read;
    private readonly Action<string> _write;
    private ShortcutBindingsData? _cache;

    public ShortcutBindingStore(Func<string?>? read = null, Action<string>? write = null)
    {
        string? memory = null;
        _read = read ?? (() => memory);
        _write = write ?? (json => memory = json);
    }

    /// <summary>The store the app uses. Replaced at startup with one backed by <c>AppPreferences</c>.</summary>
    public static ShortcutBindingStore Current { get; set; } = new();

    /// <summary>Raised after any change, so registrations, Settings and labels refresh.</summary>
    public event Action? Changed;

    private ShortcutBindingsData Data
    {
        get
        {
            if (_cache is not null) return _cache;
            try
            {
                var json = _read();
                _cache = string.IsNullOrWhiteSpace(json) ? new() : JsonSerializer.Deserialize<ShortcutBindingsData>(json, Json) ?? new();
            }
            catch (JsonException) { _cache = new(); }
            return _cache;
        }
    }

    private void Save()
    {
        _write(JsonSerializer.Serialize(Data, Json));
        Changed?.Invoke();
    }

    // ── Master switch ────────────────────────────────────────

    /// <summary>Off, the app registers no global key at all; the buttons and the tray still do everything.</summary>
    public bool IsEnabled => Data.Enabled;

    public void SetEnabled(bool enabled)
    {
        if (Data.Enabled == enabled) return;
        Data.Enabled = enabled;
        Save();
    }

    // ── Built-in shortcuts ───────────────────────────────────

    public ShortcutChord? Override(string id) => Data.Overrides.GetValueOrDefault(id);

    public bool IsCustomized(string id) => Data.Overrides.ContainsKey(id);

    public bool HasAnyOverride => Data.Overrides.Count > 0;

    /// <summary>Stores a key already checked by <see cref="ShortcutCatalog.Validate"/>. Setting the default clears the override.</summary>
    public void SetOverride(string id, ShortcutChord chord, ShortcutChord? defaultChord)
    {
        if (chord == defaultChord) Data.Overrides.Remove(id);
        else Data.Overrides[id] = chord;
        Save();
    }

    public void Reset(string id)
    {
        if (Data.Overrides.Remove(id)) Save();
    }

    /// <summary>Every built-in key back to its default. Your own shortcuts stay: they have no default.</summary>
    public void ResetAll()
    {
        if (Data.Overrides.Count == 0) return;
        Data.Overrides.Clear();
        Save();
    }

    // ── Your own shortcuts ───────────────────────────────────

    public IReadOnlyList<CustomShortcut> Custom => Data.Custom;

    public CustomShortcut? Find(string id) => Data.Custom.FirstOrDefault(shortcut => shortcut.Id == id);

    /// <summary>The position behind a hotkey id (<c>HotkeyCustomFirst + slot</c>).</summary>
    public int SlotOf(string id) => Data.Custom.FindIndex(shortcut => shortcut.Id == id);

    public static (string Name, string Prompt) Clean(string name, string prompt)
    {
        var cleanName = name.Trim();
        var cleanPrompt = prompt.Trim();
        return (cleanName.Length > MaxNameLength ? cleanName[..MaxNameLength] : cleanName,
            cleanPrompt.Length > MaxPromptLength ? cleanPrompt[..MaxPromptLength] : cleanPrompt);
    }

    /// <summary>A name from the prompt's first words, for a shortcut the user left unnamed.</summary>
    public static string DefaultName(string prompt)
    {
        var words = string.Join(' ', prompt.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Take(4));
        return words.Length > MaxNameLength ? words[..MaxNameLength] : words;
    }

    /// <summary>Adds a shortcut, or returns null when the list is full or the prompt is empty.</summary>
    public CustomShortcut? Add(string name, string prompt)
    {
        var (cleanName, cleanPrompt) = Clean(name, prompt);
        if (Data.Custom.Count >= MaxCustom || cleanPrompt.Length == 0) return null;
        var shortcut = new CustomShortcut(CustomShortcut.IdPrefix + Guid.NewGuid().ToString("N"),
            cleanName.Length == 0 ? DefaultName(cleanPrompt) : cleanName, cleanPrompt, null);
        Data.Custom.Add(shortcut);
        Save();
        return shortcut;
    }

    /// <summary>Changes the name and prompt, keeping the key. An empty prompt is refused.</summary>
    public bool Update(string id, string name, string prompt)
    {
        var (cleanName, cleanPrompt) = Clean(name, prompt);
        var index = SlotOf(id);
        if (index < 0 || cleanPrompt.Length == 0) return false;
        Data.Custom[index] = Data.Custom[index] with
        {
            Name = cleanName.Length == 0 ? DefaultName(cleanPrompt) : cleanName,
            Prompt = cleanPrompt,
        };
        Save();
        return true;
    }

    /// <summary>Puts a key (already checked by <see cref="ShortcutCatalog.Validate"/>) on a shortcut; null clears it.</summary>
    public void SetCustomChord(string id, ShortcutChord? chord)
    {
        var index = SlotOf(id);
        if (index < 0) return;
        Data.Custom[index] = Data.Custom[index] with { Chord = chord };
        Save();
    }

    public void Delete(string id)
    {
        if (Data.Custom.RemoveAll(shortcut => shortcut.Id == id) > 0) Save();
    }
}
