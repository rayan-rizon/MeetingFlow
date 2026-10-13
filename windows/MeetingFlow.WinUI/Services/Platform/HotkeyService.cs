using System;
using System.Collections.Generic;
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
    public const int HotkeyStopCapture   = 2;
    public const int HotkeyNextResponse  = 3;
    public const int HotkeyPrevResponse  = 4;
    public const int HotkeyMoveLeft      = 5;
    public const int HotkeyMoveRight     = 6;
    public const int HotkeyMoveUp        = 7;
    public const int HotkeyMoveDown      = 8;
    public const int HotkeyNewSession    = 9;
    public const int HotkeyCaptureScreen = 10;
    public const int HotkeyClickThrough  = 11;

    private IntPtr _hwnd;
    private readonly Dictionary<int, Action> _handlers = new();
    private NativeMessageHandler? _msgHandler;

    /// <summary>
    /// Initialize the hotkey service with a WinUI 3 window.
    /// </summary>
    public void Initialize(Microsoft.UI.Xaml.Window window)
    {
        _hwnd = WinRT.Interop.WindowNative.GetWindowHandle(window);
        _msgHandler = new NativeMessageHandler(_hwnd, OnHotkeyMessage);

        // Register default hotkeys (match macOS defaults)
        RegisterOverlayShortcut(OverlayShortcut.Resolve(AppPreferences.Shared.OverlayShortcutId));
        Register(HotkeyStopCapture,   ModifierKeys.Ctrl | ModifierKeys.Shift, VirtualKey.S,     StopCapture);
        Register(HotkeyNextResponse,  ModifierKeys.Ctrl | ModifierKeys.Shift, VirtualKey.Right, NextResponse);
        Register(HotkeyPrevResponse,  ModifierKeys.Ctrl | ModifierKeys.Shift, VirtualKey.Left,  PrevResponse);

        // Ctrl+Alt+Arrows → Move overlay
        Register(HotkeyMoveLeft,  ModifierKeys.Ctrl | ModifierKeys.Alt, VirtualKey.Left,  () => OnMoveOverlay?.Invoke(HotkeyMoveLeft));
        Register(HotkeyMoveRight, ModifierKeys.Ctrl | ModifierKeys.Alt, VirtualKey.Right, () => OnMoveOverlay?.Invoke(HotkeyMoveRight));
        Register(HotkeyMoveUp,    ModifierKeys.Ctrl | ModifierKeys.Alt, VirtualKey.Up,    () => OnMoveOverlay?.Invoke(HotkeyMoveUp));
        Register(HotkeyMoveDown,  ModifierKeys.Ctrl | ModifierKeys.Alt, VirtualKey.Down,  () => OnMoveOverlay?.Invoke(HotkeyMoveDown));

        // Ctrl+N → New Session
        Register(HotkeyNewSession, ModifierKeys.Ctrl, VirtualKey.N, () => OnNewSession?.Invoke());

        // Ctrl+Alt+S → Capture Screen
        Register(HotkeyCaptureScreen, ModifierKeys.Ctrl | ModifierKeys.Alt, VirtualKey.S, () => OnCaptureScreen?.Invoke());

        // Ctrl+Alt+P → Toggle click-through (macOS ⌥⌘P parity). Global, so it
        // still fires while the overlay is passing the pointer through.
        Register(HotkeyClickThrough, ModifierKeys.Ctrl | ModifierKeys.Alt, VirtualKey.P, () => OnToggleClickThrough?.Invoke());
    }

    // ── Events ───────────────────────────────────────────────

    public event Action? OnToggleOverlay;
    public event Action? OnStopCapture;
    public event Action? OnNextResponse;
    public event Action? OnPrevResponse;
    public event Action<int>? OnMoveOverlay;
    public event Action? OnNewSession;
    public event Action? OnCaptureScreen;
    public event Action? OnToggleClickThrough;

    private void ToggleOverlay() => OnToggleOverlay?.Invoke();
    private void StopCapture()   => OnStopCapture?.Invoke();
    private void NextResponse()  => OnNextResponse?.Invoke();
    private void PrevResponse()  => OnPrevResponse?.Invoke();

    // ── Registration ─────────────────────────────────────────

    private bool RegisterOverlayShortcut(OverlayShortcut shortcut) =>
        Register(HotkeyToggleOverlay, (ModifierKeys)(shortcut.Modifiers | 0x4000),
            (VirtualKey)shortcut.Key, ToggleOverlay);

    public bool TryChangeOverlayShortcut(string id)
    {
        var previous = OverlayShortcut.Resolve(AppPreferences.Shared.OverlayShortcutId);
        var next = OverlayShortcut.Resolve(id);
        if (next == previous && _handlers.ContainsKey(HotkeyToggleOverlay)) return true;
        Unregister(HotkeyToggleOverlay);
        if (!RegisterOverlayShortcut(next))
        {
            RegisterOverlayShortcut(previous);
            return false;
        }
        AppPreferences.Shared.OverlayShortcutId = next.Id;
        return true;
    }

    [Flags]
    public enum ModifierKeys : uint
    {
        None  = 0,
        Alt   = 0x0001,
        Ctrl  = 0x0002,
        Shift = 0x0004,
        Win   = 0x0008,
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
    }

    public bool Register(int id, ModifierKeys modifiers, VirtualKey key, Action handler)
    {
        if (!NativeMethods.RegisterHotKey(_hwnd, id, (uint)modifiers, (uint)key))
            return false;

        _handlers[id] = handler;
        return true;
    }

    public void Unregister(int id)
    {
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
        _msgHandler?.Dispose();
    }

    private static class NativeMethods
    {
        [DllImport("user32.dll", SetLastError = true)]
        internal static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);

        [DllImport("user32.dll", SetLastError = true)]
        internal static extern bool UnregisterHotKey(IntPtr hWnd, int id);
    }

    /// <summary>WinUI 3 subclass handler — intercepts WM_HOTKEY messages.</summary>
    private sealed class NativeMessageHandler : IDisposable
    {
        private const int WM_HOTKEY = 0x0312;
        private const int GWLP_WNDPROC = -4;
        private readonly IntPtr _hwnd;
        private readonly Action<int> _onHotkey;
        private IntPtr _oldWndProc;
        private NativeWndProc? _newWndProc;

        private delegate IntPtr NativeWndProc(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);

        public NativeMessageHandler(IntPtr hwnd, Action<int> onHotkey)
        {
            _hwnd = hwnd;
            _onHotkey = onHotkey;
            _newWndProc = WndProc;
            _oldWndProc = SetWindowLongPtr(_hwnd, GWLP_WNDPROC,
                Marshal.GetFunctionPointerForDelegate(_newWndProc));
        }

        private IntPtr WndProc(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam)
        {
            if (msg == WM_HOTKEY)
            {
                _onHotkey(wParam.ToInt32());
            }
            return CallWindowProc(_oldWndProc, hwnd, msg, wParam, lParam);
        }

        public void Dispose()
        {
            if (_oldWndProc != IntPtr.Zero)
            {
                SetWindowLongPtr(_hwnd, GWLP_WNDPROC, _oldWndProc);
                _oldWndProc = IntPtr.Zero;
            }
            _newWndProc = null;
        }

        [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")]
        private static extern IntPtr SetWindowLongPtr(IntPtr hWnd, int nIndex, IntPtr dwNewLong);

        [DllImport("user32.dll")]
        private static extern IntPtr CallWindowProc(IntPtr lpPrevWndFunc, IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
    }
}
