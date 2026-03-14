using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Registers and handles global hotkeys using Win32 RegisterHotKey.
/// Windows equivalent of CGEventTap / MASShortcut on macOS.
/// Must be initialized on the UI thread.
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
    public const int HotkeyCaptureScreen = 10; // Ctrl+Alt+S — mirrors ⌥⌘S on macOS

    private readonly Window _window;
    private IntPtr _hwnd;
    private HwndSource? _source;
    private readonly Dictionary<int, Action> _handlers = new();

    public HotkeyService(Window window) => _window = window;

    // ── Lifecycle ───────────────────────────────────────────

    /// <summary>
    /// Initialize the hook. Must be called after the window is loaded.
    /// </summary>
    public void Initialize()
    {
        _hwnd = new WindowInteropHelper(_window).Handle;
        _source = HwndSource.FromHwnd(_hwnd);
        _source.AddHook(WndProc);

        // Register default hotkeys (match macOS defaults)
        // Ctrl+Shift+Space  → Toggle overlay
        Register(HotkeyToggleOverlay, ModifierKeys.Ctrl | ModifierKeys.Shift, Key.Space, ToggleOverlay);
        // Ctrl+Shift+S      → Stop capture
        Register(HotkeyStopCapture,   ModifierKeys.Ctrl | ModifierKeys.Shift, Key.S,     StopCapture);
        // Ctrl+Shift+Right  → Next response
        Register(HotkeyNextResponse,  ModifierKeys.Ctrl | ModifierKeys.Shift, Key.Right, NextResponse);
        // Ctrl+Shift+Left   → Prev response
        Register(HotkeyPrevResponse,  ModifierKeys.Ctrl | ModifierKeys.Shift, Key.Left,  PrevResponse);

        // Ctrl+Alt+Arrows → Move overlay
        Register(HotkeyMoveLeft,  ModifierKeys.Ctrl | ModifierKeys.Alt, Key.Left,  () => OnMoveOverlay?.Invoke(HotkeyMoveLeft));
        Register(HotkeyMoveRight, ModifierKeys.Ctrl | ModifierKeys.Alt, Key.Right, () => OnMoveOverlay?.Invoke(HotkeyMoveRight));
        Register(HotkeyMoveUp,    ModifierKeys.Ctrl | ModifierKeys.Alt, Key.Up,    () => OnMoveOverlay?.Invoke(HotkeyMoveUp));
        Register(HotkeyMoveDown,  ModifierKeys.Ctrl | ModifierKeys.Alt, Key.Down,  () => OnMoveOverlay?.Invoke(HotkeyMoveDown));

        // Ctrl+N → New Session
        Register(HotkeyNewSession, ModifierKeys.Ctrl, Key.N, () => OnNewSession?.Invoke());

        // Ctrl+Alt+S → Capture Screen (mirrors ⌥⌘S on macOS)
        Register(HotkeyCaptureScreen, ModifierKeys.Ctrl | ModifierKeys.Alt, Key.S, () => OnCaptureScreen?.Invoke());
    }

    // ── Events ───────────────────────────────────────────────

    public event Action? OnToggleOverlay;
    public event Action? OnStopCapture;
    public event Action? OnNextResponse;
    public event Action? OnPrevResponse;
    public event Action<int>? OnMoveOverlay;
    public event Action? OnNewSession;
    public event Action? OnCaptureScreen;

    private void ToggleOverlay() => OnToggleOverlay?.Invoke();
    private void StopCapture()   => OnStopCapture?.Invoke();
    private void NextResponse()  => OnNextResponse?.Invoke();
    private void PrevResponse()  => OnPrevResponse?.Invoke();

    // ── Registration ─────────────────────────────────────────

    [Flags]
    public enum ModifierKeys : uint
    {
        None  = 0,
        Alt   = 0x0001,
        Ctrl  = 0x0002,
        Shift = 0x0004,
        Win   = 0x0008,
    }

    public enum Key : uint
    {
        Space = 0x20,
        S     = 0x53,
        Left  = 0x25,
        Right = 0x27,
        Up    = 0x26,
        Down  = 0x28,
        N     = 0x4E,
    }

    public bool Register(int id, ModifierKeys modifiers, Key key, Action handler)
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

    // ── Message Pump ─────────────────────────────────────────

    private const int WM_HOTKEY = 0x0312;

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == WM_HOTKEY)
        {
            int id = wParam.ToInt32();
            if (_handlers.TryGetValue(id, out var action))
            {
                action();
                handled = true;
            }
        }
        return IntPtr.Zero;
    }

    // ── Cleanup ──────────────────────────────────────────────

    public void Dispose()
    {
        foreach (var id in _handlers.Keys)
            NativeMethods.UnregisterHotKey(_hwnd, id);
        _handlers.Clear();
        _source?.RemoveHook(WndProc);
    }

    private static class NativeMethods
    {
        [DllImport("user32.dll", SetLastError = true)]
        internal static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);

        [DllImport("user32.dll", SetLastError = true)]
        internal static extern bool UnregisterHotKey(IntPtr hWnd, int id);
    }
}
