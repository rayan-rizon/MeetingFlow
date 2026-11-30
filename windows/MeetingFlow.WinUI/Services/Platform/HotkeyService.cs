using System;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.InteropServices;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Registers and handles global hotkeys using Win32 RegisterHotKey.
/// WinUI 3 version — uses raw window handle (HWND) from WinUI window.
/// </summary>
public sealed class HotkeyService : IDisposable
{
    // Default hotkeys matching the macOS app defaults
    public const int HotkeyToggleOverlay = 1;
    // Id 2 was Ctrl+Alt+Shift+S, a meeting-only stop. Ctrl+Alt+G (HotkeyStartStop) replaced it.
    public const int HotkeyNextResponse  = 3;    // Alt+Right — with Alt+Down/Up, while the answer is on screen
    public const int HotkeyPrevResponse  = 4;    // Alt+Left
    public const int HotkeyMoveLeft      = 5;
    public const int HotkeyMoveRight     = 6;
    public const int HotkeyMoveUp        = 7;
    public const int HotkeyMoveDown      = 8;
    public const int HotkeyCaptureScreen = 10;
    public const int HotkeyClickThrough  = 11;
    // Meeting-only (registered while a meeting runs; see SetMeetingShortcutsEnabled).
    public const int HotkeyRefineFirst   = 21;   // 21…25 → Ctrl+Alt+1…5
    // 26 and 27 were Ctrl+Alt+[ / ] (earlier/newer answer); the buttons beside the answer do that.
    public const int HotkeyAnswerNote    = 28;   // Ctrl+Alt+N
    public const int HotkeyAnswerNow     = 29;   // Ctrl+Alt+Enter
    public const int HotkeySelectArea    = 30;   // Ctrl+Alt+A — the exception: registered at all times
    public const int HotkeyRecapture     = 31;   // Ctrl+Alt+R — registered at all times, like Ctrl+Alt+S
    // Ctrl+Alt+J / K scroll the answer in a meeting and the capture panel while it is open
    // (see RefreshScrollShortcuts); Ctrl+Alt+T is the panel's only (SetCapturePanelShortcutsEnabled).
    public const int HotkeyPanelDown     = 32;   // Ctrl+Alt+J
    public const int HotkeyPanelUp       = 33;   // Ctrl+Alt+K
    public const int HotkeyPanelTab      = 34;   // Ctrl+Alt+T
    // Start/stop and the cheat sheet work at any time; copy, pause and Glance only in a meeting.
    public const int HotkeyStartStop     = 35;   // Ctrl+Alt+G
    public const int HotkeyCheatSheet    = 36;   // Ctrl+Alt+/
    public const int HotkeyCopyAnswer    = 37;   // Ctrl+Alt+C — meeting-only
    public const int HotkeyPauseListening = 38;  // Ctrl+Alt+L — meeting-only
    public const int HotkeyGlance        = 39;   // Ctrl+Alt+B — meeting-only
    public const int HotkeyToggleApp     = 40;   // Ctrl+Alt+O — show or hide the whole app, any time
    public const int HotkeyStopAnswer    = 41;   // Esc — only while an answer is being written
    public const int HotkeyAlternates    = 42;   // Ctrl+Alt+6 — meeting-only, the number after the refine chips
    public const int HotkeyLastCapture   = 43;   // Ctrl+Alt+V — show or hide the last screen reading; on-screen scope like Ctrl+Alt+R
    // 100…107 are the shortcuts the user made, meeting-only (see SetMeetingShortcutsEnabled).
    public const int HotkeyCustomFirst   = 100;
    public const int RefineShortcutCount = 5;

    private IntPtr _hwnd;
    private readonly Dictionary<int, Action> _handlers = new();
    private NativeMessageHandler? _msgHandler;

    /// <summary>
    /// Initialize the hotkey service with a WinUI 3 window.
    /// </summary>
    public void Initialize(Microsoft.UI.Xaml.Window window) =>
        Initialize(WinRT.Interop.WindowNative.GetWindowHandle(window));

    internal void Initialize(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero)
        {
            AppLogger.Core.Warning("HotkeyService.Initialize called with a null window handle.");
            return;
        }
        _msgHandler?.Dispose();
        _hwnd = hwnd;
        _msgHandler = new NativeMessageHandler(_hwnd, OnHotkeyMessage);
        RegisterAlwaysOnShortcuts();
        RefreshConflicts();
    }

    // The keys the user may rebind are registered from their choices (macOS registerRebindableHotkeys), and
    // again whenever one changes (RefreshBindings). Ctrl+Alt+Arrows, 1–5, [ ] and J K work as sets, so they
    // stay where they are.
    private static readonly int[] AlwaysOnIds =
    [
        HotkeyToggleOverlay, HotkeySelectArea, HotkeyStartStop, HotkeyCheatSheet, HotkeyToggleApp,
    ];

    private static readonly int[] OnScreenIds =
    [
        HotkeyMoveLeft, HotkeyMoveRight, HotkeyMoveUp, HotkeyMoveDown, HotkeyCaptureScreen, HotkeyClickThrough, HotkeyRecapture, HotkeyLastCapture,
    ];

    private bool _meetingShortcutsOn;
    private bool _capturePanelShortcutsOn;
    private bool _onScreenShortcutsOn;
    private bool _answerWritingShortcutsOn;
    private bool _recording;

    /// <summary>True while Settings is recording a new key combination.</summary>
    public bool IsRecording => _recording;

    /// <summary>The master switch: off, no global key is registered and no other app loses one.</summary>
    private bool Armed => !_recording && _hwnd != IntPtr.Zero && ShortcutBindingStore.Current.IsEnabled;

    /// <summary>Registers the key in force for a rebindable shortcut: the user's choice, else its default.</summary>
    private bool RegisterBound(string shortcutId, int id, ModifierKeys extra, Action handler)
    {
        // A shortcut with no default (e.g. start/stop) or one the user switched off has no chord: nothing to register.
        var chord = ShortcutCatalog.BoundChord(shortcutId);
        if (chord is null) return false;
        return RegisterOrWarn(chord.Label, id, (ModifierKeys)chord.Modifiers | extra, (VirtualKey)chord.Key, handler);
    }

    private void RegisterAlwaysOnShortcuts()
    {
        foreach (var id in AlwaysOnIds) Unregister(id);
        if (!Armed) return;

        // Show / hide: Ctrl+Shift+Space by default, or whatever the user chose.
        // Earlier/newer answer used to be Ctrl+Shift+Left/Right, registered all day:
        // that took word selection away from every other app. It has no key now; the
        // buttons beside the answer do it (macOS parity).
        // Stop capture (was Ctrl+Shift+S) and New Session (was Ctrl+N) were global too, and
        // took "Save As" and "New" from every app. Stopping is now Ctrl+Alt+G, pressed
        // twice, and New Session is an accelerator on the overlay itself (OverlayWindow).
        RegisterBound("toggle", HotkeyToggleOverlay, ModifierKeys.NoRepeat, ToggleOverlay);

        // Ctrl+Alt+A → Select area. Any time: a question about the screen does not wait
        // for a meeting (macOS ⌥⌘A).
        RegisterBound("selectArea", HotkeySelectArea, ModifierKeys.NoRepeat, () => OnSelectAreaShortcut?.Invoke());

        // Ctrl+Alt+G starts a meeting (or asks to end one) and Ctrl+Alt+/ lists every
        // shortcut. Both work at any time: starting is how a meeting begins, and the cheat
        // sheet is for the moment you forgot a key (macOS ⌥⌘G / ⌥⌘/).
        RegisterBound("startStop", HotkeyStartStop, ModifierKeys.NoRepeat, () => OnStartStopShortcut?.Invoke());
        RegisterBound("cheatSheet", HotkeyCheatSheet, ModifierKeys.NoRepeat, () => OnCheatSheetShortcut?.Invoke());
        RegisterBound("toggleApp", HotkeyToggleApp, ModifierKeys.NoRepeat, () => OnToggleAppShortcut?.Invoke());
        ReportRegistrationFailures();
    }

    /// <summary>A key was rebound, reset or switched off: register everything again from the user's choices.</summary>
    public void RefreshBindings()
    {
        if (_hwnd == IntPtr.Zero) return;
        RegisterAlwaysOnShortcuts();
        SetOnScreenShortcutsEnabled(_onScreenShortcutsOn);
        SetMeetingShortcutsEnabled(_meetingShortcutsOn);
        SetCapturePanelShortcutsEnabled(_capturePanelShortcutsOn);
        SetAnswerWritingShortcutsEnabled(_answerWritingShortcutsOn);
        RefreshConflicts();
    }

    /// <summary>
    /// Ctrl+Alt+S, R, P and Arrows act on the overlay, so they are held while Meeting Flow is on screen or a
    /// meeting runs, and other apps get them back while it is hidden (macOS refreshOnScreenHotkeys).
    /// </summary>
    public void SetOnScreenShortcutsEnabled(bool enabled)
    {
        _onScreenShortcutsOn = enabled;
        foreach (var id in OnScreenIds) Unregister(id);
        if (!enabled || !Armed) return;

        // Ctrl+Alt+Arrows → Move overlay
        RegisterOrWarn("Ctrl + Alt + Arrows", HotkeyMoveLeft,  ModifierKeys.Ctrl | ModifierKeys.Alt, VirtualKey.Left,  () => OnMoveOverlay?.Invoke(HotkeyMoveLeft));
        RegisterOrWarn("Ctrl + Alt + Arrows", HotkeyMoveRight, ModifierKeys.Ctrl | ModifierKeys.Alt, VirtualKey.Right, () => OnMoveOverlay?.Invoke(HotkeyMoveRight));
        RegisterOrWarn("Ctrl + Alt + Arrows", HotkeyMoveUp,    ModifierKeys.Ctrl | ModifierKeys.Alt, VirtualKey.Up,    () => OnMoveOverlay?.Invoke(HotkeyMoveUp));
        RegisterOrWarn("Ctrl + Alt + Arrows", HotkeyMoveDown,  ModifierKeys.Ctrl | ModifierKeys.Alt, VirtualKey.Down,  () => OnMoveOverlay?.Invoke(HotkeyMoveDown));

        // Ctrl+Alt+S → Capture Screen
        RegisterBound("capture", HotkeyCaptureScreen, ModifierKeys.None, () => OnCaptureScreen?.Invoke());

        // Ctrl+Alt+P → Toggle click-through (macOS ⌥⌘P parity). Global, so it
        // still fires while the overlay is passing the pointer through.
        RegisterBound("clickThrough", HotkeyClickThrough, ModifierKeys.None, () => OnToggleClickThrough?.Invoke());

        // Ctrl+Alt+R → take the last window or area again and read it, with no picker:
        // the fast loop when the problem on the same screen changes (macOS ⌥⌘R).
        RegisterBound("recapture", HotkeyRecapture, ModifierKeys.NoRepeat, () => OnRecaptureShortcut?.Invoke());

        // Ctrl+Alt+V → bring the last reading back (or close it) without capturing again (macOS ⌥⌘V).
        RegisterBound("lastCapture", HotkeyLastCapture, ModifierKeys.NoRepeat, () => OnLastCaptureShortcut?.Invoke());
        ReportRegistrationFailures();
    }

    /// <summary>
    /// Esc on its own would take the key from every app, so it is held only while an answer is being
    /// written (macOS refreshStopAnswerHotkey).
    /// </summary>
    public void SetAnswerWritingShortcutsEnabled(bool enabled)
    {
        _answerWritingShortcutsOn = enabled;
        Unregister(HotkeyStopAnswer);
        if (!enabled || !Armed) return;
        RegisterBound("stopAnswer", HotkeyStopAnswer, ModifierKeys.NoRepeat, () => OnStopAnswerShortcut?.Invoke());
    }

    private bool _answerVisible;

    /// <summary>The overlay's answer is on screen (the transcript panel is expanded).</summary>
    public void SetAnswerVisible(bool visible)
    {
        if (_answerVisible == visible) return;
        _answerVisible = visible;
        RefreshScrollShortcuts();
    }

    /// <summary>
    /// Alt+Down / Up: the answer while it is on screen in a meeting, the capture panel whenever it is open.
    /// Alt+arrows mean something in other apps (Explorer's parent folder), so they are held only then.
    /// </summary>
    private void RefreshScrollShortcuts()
    {
        Unregister(HotkeyPanelDown);
        Unregister(HotkeyPanelUp);
        Unregister(HotkeyPrevResponse);
        Unregister(HotkeyNextResponse);
        if (!((_meetingShortcutsOn && _answerVisible) || _capturePanelShortcutsOn) || !Armed) return;
        RegisterOrWarn("Alt + Down / Up", HotkeyPanelDown, ModifierKeys.Alt, VirtualKey.Down, () => OnScrollShortcut?.Invoke(1));
        RegisterOrWarn("Alt + Down / Up", HotkeyPanelUp, ModifierKeys.Alt, VirtualKey.Up, () => OnScrollShortcut?.Invoke(-1));
        // Alt+Left / Right: the earlier or newer answer (macOS ⌥← / ⌥→). Only with the answer on
        // screen in a meeting; Alt+Left is Back in browsers and Explorer, so never longer.
        if (!(_meetingShortcutsOn && _answerVisible)) return;
        RegisterOrWarn("Alt + Left / Right", HotkeyPrevResponse, ModifierKeys.Alt, VirtualKey.Left, () => OnBrowseAnswerShortcut?.Invoke(-1));
        RegisterOrWarn("Alt + Left / Right", HotkeyNextResponse, ModifierKeys.Alt, VirtualKey.Right, () => OnBrowseAnswerShortcut?.Invoke(1));
    }

    /// <summary>
    /// While Settings records a new key every hotkey is released. A registered combination is taken by Windows
    /// before any window sees it, so pressing the key you are replacing would run it instead of recording it
    /// (macOS setShortcutRecording).
    /// </summary>
    public void SetRecording(bool recording)
    {
        if (_recording == recording) return;
        _recording = recording;
        if (recording)
        {
            foreach (var id in _handlers.Keys.ToList()) Unregister(id);
            return;
        }
        RefreshBindings();
    }

    // ── Events ───────────────────────────────────────────────

    public event Action? OnToggleOverlay;
    public event Action<int>? OnMoveOverlay;
    public event Action? OnCaptureScreen;
    public event Action? OnToggleClickThrough;
    /// <summary>0-based index of the refine chip (Ctrl+Alt+1 → 0).</summary>
    public event Action<int>? OnRefineShortcut;
    public event Action? OnAnswerNoteShortcut;
    public event Action? OnAnswerNowShortcut;
    /// <summary>Ctrl+Alt+G: start a meeting; in one, ask to end it (a second press ends it).</summary>
    public event Action? OnStartStopShortcut;
    /// <summary>Ctrl+Alt+/: open or close the shortcut cheat sheet drawn inside the overlay.</summary>
    public event Action? OnCheatSheetShortcut;
    public event Action? OnCopyAnswerShortcut;
    public event Action? OnPauseShortcut;
    public event Action? OnGlanceShortcut;
    /// <summary>Ctrl+Alt+O: hide or show every Meeting Flow window.</summary>
    public event Action? OnToggleAppShortcut;
    public event Action? OnSelectAreaShortcut;
    public event Action? OnRecaptureShortcut;
    public event Action? OnLastCaptureShortcut;
    /// <summary>
    /// +1 scrolls down (Ctrl+Alt+J), −1 up (Ctrl+Alt+K): the capture panel while it is open, otherwise the answer.
    /// </summary>
    public event Action<int>? OnScrollShortcut;
    /// <summary>−1 the earlier answer (Alt+Left), +1 the newer one (Alt+Right).</summary>
    public event Action<int>? OnBrowseAnswerShortcut;
    /// <summary>Esc while an answer is being written.</summary>
    public event Action? OnStopAnswerShortcut;
    /// <summary>Ctrl+Alt+6: More responses, or Generate alternates.</summary>
    public event Action? OnAlternatesShortcut;

    public event Action? OnCapturePanelTab;
    /// <summary>A shortcut the user made was pressed: its position in <see cref="ShortcutBindingStore.Custom"/>.</summary>
    public event Action<int>? OnCustomShortcut;

    /// <summary>
    /// Ctrl+Alt+T gives the capture panel the keyboard, without leaving the editor the user is typing in.
    /// It takes the key from other apps, so it exists only while the panel is open (macOS parity).
    /// Ctrl+Alt+J / K, which scroll it, are <see cref="RefreshScrollShortcuts"/>.
    /// </summary>
    public void SetCapturePanelShortcutsEnabled(bool enabled)
    {
        _capturePanelShortcutsOn = enabled;
        Unregister(HotkeyPanelTab);
        RefreshScrollShortcuts();
        if (!enabled || !Armed) return;
        const ModifierKeys panel = ModifierKeys.Ctrl | ModifierKeys.Alt;
        RegisterOrWarn("Ctrl + Alt + T", HotkeyPanelTab, panel | ModifierKeys.NoRepeat, VirtualKey.T, () => OnCapturePanelTab?.Invoke());
        ReportRegistrationFailures();
    }

    /// <summary>
    /// Refine, answer-browse, note, copy, pause and Glance shortcuts take keys from every other app while
    /// registered, so they exist only for the length of a meeting (macOS parity).
    /// </summary>
    public void SetMeetingShortcutsEnabled(bool enabled)
    {
        _meetingShortcutsOn = enabled;
        for (var id = HotkeyRefineFirst; id <= HotkeyAnswerNow; id++) Unregister(id);
        for (var id = HotkeyCopyAnswer; id <= HotkeyGlance; id++) Unregister(id);
        Unregister(HotkeyAlternates);
        for (var id = HotkeyCustomFirst; id < HotkeyCustomFirst + ShortcutBindingStore.MaxCustom; id++) Unregister(id);
        RefreshScrollShortcuts();
        if (!enabled || !Armed) return;
        const ModifierKeys meeting = ModifierKeys.Ctrl | ModifierKeys.Alt | ModifierKeys.NoRepeat;
        for (var index = 0; index < RefineShortcutCount; index++)
        {
            var chip = index;
            RegisterOrWarn("Ctrl + Alt + 1–5", HotkeyRefineFirst + index, meeting, VirtualKey.D1 + (uint)index, () => OnRefineShortcut?.Invoke(chip));
        }
        RegisterOrWarn("Ctrl + Alt + 6", HotkeyAlternates, meeting, VirtualKey.D1 + 5, () => OnAlternatesShortcut?.Invoke());
        RegisterBound("note", HotkeyAnswerNote, ModifierKeys.NoRepeat, () => OnAnswerNoteShortcut?.Invoke());
        RegisterBound("answerNow", HotkeyAnswerNow, ModifierKeys.NoRepeat, () => OnAnswerNowShortcut?.Invoke());
        // Copy, pause and Glance (macOS ⌥⌘C / ⌥⌘L / ⌥⌘B). Ending the meeting is Ctrl+Alt+G, pressed
        // twice; the meeting-only Ctrl+Alt+Shift+S that used to stop it at once is gone, because a
        // stray press threw away the live session.
        RegisterBound("copy", HotkeyCopyAnswer, ModifierKeys.NoRepeat, () => OnCopyAnswerShortcut?.Invoke());
        RegisterBound("pause", HotkeyPauseListening, ModifierKeys.NoRepeat, () => OnPauseShortcut?.Invoke());
        RegisterBound("glance", HotkeyGlance, ModifierKeys.NoRepeat, () => OnGlanceShortcut?.Invoke());

        // The user's own shortcuts. One with no key, or whose key another app owns, is skipped — the
        // Settings row says which.
        var custom = ShortcutBindingStore.Current.Custom;
        for (var slot = 0; slot < custom.Count && slot < ShortcutBindingStore.MaxCustom; slot++)
        {
            if (custom[slot].Chord is not { } chord) continue;
            var index = slot;
            RegisterOrWarn(chord.Label, HotkeyCustomFirst + slot, (ModifierKeys)chord.Modifiers | ModifierKeys.NoRepeat,
                (VirtualKey)chord.Key, () => OnCustomShortcut?.Invoke(index));
        }
        ReportRegistrationFailures();
    }

    // ── Registration failures ────────────────────────────────

    // RegisterHotKey fails when another app already owns the combination. Windows gives no
    // other signal, so without this a shortcut simply did nothing (macOS: STTService.warningMessage).
    private readonly List<string> _failedShortcuts = new();

    // Keys left free because on this keyboard they type a character (AltGr layouts). Said once per key.
    private readonly List<string> _typingKeys = new();
    private readonly HashSet<string> _typingKeysReported = new();

    private bool RegisterOrWarn(string label, int id, ModifierKeys modifiers, VirtualKey key, Action handler)
    {
        // On AltGr layouts Ctrl+Alt+S is ś: registering it would stop the user typing ś in every app.
        var chord = new ShortcutChord((uint)(modifiers & ~ModifierKeys.NoRepeat), (uint)key);
        if (AltGrGuard.TypedCharacter(chord) is { } typed)
        {
            var name = $"{chord.Label} ({typed})";
            if (_typingKeysReported.Add(name)) _typingKeys.Add(name);
            return false;
        }
        if (Register(id, modifiers, key, handler)) return true;
        if (!_failedShortcuts.Contains(label)) _failedShortcuts.Add(label);
        return false;
    }

    private void ReportRegistrationFailures()
    {
        bool hadIssue = false;
        if (_typingKeys.Count > 0)
        {
            hadIssue = true;
            var keys = string.Join(", ", _typingKeys);
            _typingKeys.Clear();
            AppLogger.Core.Info($"On this keyboard {keys} types a character, so Meeting Flow left it free for typing.");
        }
        if (_failedShortcuts.Count > 0)
        {
            hadIssue = true;
            var names = string.Join(", ", _failedShortcuts);
            var message = _failedShortcuts.Count == 1
                ? $"The {names} shortcut is unavailable because another app is using it."
                : $"These shortcuts are unavailable because another app is using them: {names}.";
            _failedShortcuts.Clear();
            AppLogger.Core.Warning(message);
        }
        if (hadIssue && !_refreshingConflicts)
            RefreshConflicts();
    }

    private void ToggleOverlay() => OnToggleOverlay?.Invoke();

    // ── Registration ─────────────────────────────────────────

    [Flags]
    public enum ModifierKeys : uint
    {
        None  = 0,
        Alt   = 0x0001,
        Ctrl  = 0x0002,
        Shift = 0x0004,
        Win   = 0x0008,
        NoRepeat = 0x4000,
    }

    public enum VirtualKey : uint
    {
        Space = 0x20,
        S     = 0x53,
        N     = 0x4E,
        P     = 0x50,
        Left  = 0x25,
        Up    = 0x26,
        Right = 0x27,
        Down  = 0x28,
        D1    = 0x31,
        Enter = 0x0D,
        A     = 0x41,
        R     = 0x52,
        J     = 0x4A,
        K     = 0x4B,
        T     = 0x54,
        OpenBracket  = 0xDB,
        CloseBracket = 0xDD,
    }

    private readonly Dictionary<int, ShortcutChord> _registeredChords = new();

    public ShortcutProbeResult? ProbeChord(ShortcutChord chord)
    {
        if (_registeredChords.ContainsValue(chord)) return null;
        if (AltGrGuard.TypedCharacter(chord) is { } typed)
            return new ShortcutProbeResult(ShortcutConflictKind.TypesCharacter, $"Types “{typed}” on the current keyboard layout.");

        const int probeId = 0xB001;
        if (NativeMethods.RegisterHotKey(IntPtr.Zero, probeId, chord.Modifiers, chord.Key))
        {
            NativeMethods.UnregisterHotKey(IntPtr.Zero, probeId);
            return null;
        }
        var error = Marshal.GetLastWin32Error();
        return error == 1409
            ? new ShortcutProbeResult(ShortcutConflictKind.ClaimedByOtherApp, "Already registered by another app or Windows.")
            : new ShortcutProbeResult(ShortcutConflictKind.SystemFailure, $"Windows could not register this shortcut ({error}).");
    }

    public string? Availability(ShortcutChord chord) => ProbeChord(chord)?.Reason;

    private bool _refreshingConflicts;

    /// <summary>
    /// Scans all active and meeting-scoped shortcuts so conflicts with other active apps are
    /// surfaced proactively before a meeting or live test starts.
    /// </summary>
    public ShortcutConflictSnapshot RefreshConflicts()
    {
        if (_refreshingConflicts) return ShortcutConflictService.Shared.Current;
        _refreshingConflicts = true;
        try { return ShortcutConflictService.Shared.Refresh(ProbeChord, _recording); }
        finally { _refreshingConflicts = false; }
    }

    public bool Register(int id, ModifierKeys modifiers, VirtualKey key, Action handler)
    {
        if (!NativeMethods.RegisterHotKey(_hwnd, id, (uint)modifiers, (uint)key))
            return false;

        _handlers[id] = handler;
        _registeredChords[id] = new ShortcutChord((uint)(modifiers & ~ModifierKeys.NoRepeat), (uint)key);
        return true;
    }

    public void Unregister(int id)
    {
        _registeredChords.Remove(id);
        if (_handlers.Remove(id))
            NativeMethods.UnregisterHotKey(_hwnd, id);
    }

    private void OnHotkeyMessage(int hotkeyId)
    {
        if (_handlers.TryGetValue(hotkeyId, out var action))
            action();
    }

    // ── Cleanup ──────────────────────────────────────────────

    public void Dispose()
    {
        foreach (var id in _handlers.Keys)
            NativeMethods.UnregisterHotKey(_hwnd, id);
        _handlers.Clear();
        _registeredChords.Clear();
        _msgHandler?.Dispose();
    }

    private static class NativeMethods
    {
        [DllImport("user32.dll", SetLastError = true)]
        internal static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);

        [DllImport("user32.dll", SetLastError = true)]
        internal static extern bool UnregisterHotKey(IntPtr hWnd, int id);
    }

    /// <summary>WinUI 3 subclass handler — intercepts WM_HOTKEY messages safely alongside other subclasses.</summary>
    private sealed class NativeMessageHandler : IDisposable
    {
        private const uint WM_HOTKEY = 0x0312;
        private const uint WM_NCDESTROY = 0x0082;
        private static readonly UIntPtr SubclassId = new(0x4D46484B); // "MFHK"
        private readonly Action<int> _onHotkey;
        private readonly SubclassProc _subclassProc;
        private IntPtr _hwnd;

        [UnmanagedFunctionPointer(CallingConvention.Winapi)]
        private delegate IntPtr SubclassProc(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam, UIntPtr id, UIntPtr data);

        public NativeMessageHandler(IntPtr hwnd, Action<int> onHotkey)
        {
            _hwnd = hwnd;
            _onHotkey = onHotkey;
            _subclassProc = HandleMessage;
            if (!SetWindowSubclass(_hwnd, _subclassProc, SubclassId, UIntPtr.Zero))
            {
                var err = Marshal.GetLastWin32Error();
                AppLogger.Core.Warning($"HotkeyService failed to subclass window 0x{_hwnd.ToInt64():X} (error {err}).");
                _hwnd = IntPtr.Zero;
            }
        }

        private IntPtr HandleMessage(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam, UIntPtr id, UIntPtr data)
        {
            if (msg == WM_HOTKEY)
                _onHotkey(wParam.ToInt32());
            else if (msg == WM_NCDESTROY)
                Dispose();

            return DefSubclassProc(hwnd, msg, wParam, lParam);
        }

        public void Dispose()
        {
            if (_hwnd == IntPtr.Zero) return;
            RemoveWindowSubclass(_hwnd, _subclassProc, SubclassId);
            _hwnd = IntPtr.Zero;
            GC.KeepAlive(_subclassProc);
        }

        [DllImport("comctl32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool SetWindowSubclass(IntPtr hwnd, SubclassProc callback, UIntPtr id, UIntPtr data);

        [DllImport("comctl32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool RemoveWindowSubclass(IntPtr hwnd, SubclassProc callback, UIntPtr id);

        [DllImport("comctl32.dll")]
        private static extern IntPtr DefSubclassProc(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);
    }
}
