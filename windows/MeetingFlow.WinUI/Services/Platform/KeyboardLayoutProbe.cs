using System;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Asks the active keyboard layout what a key types with Ctrl+Alt held — that is, with AltGr — for
/// <see cref="AltGrGuard"/>. Reads the layout of the app in front, which is the one the user is typing in.
/// </summary>
internal static class KeyboardLayoutProbe
{
    private const byte Down = 0x80;
    private const uint MapVkToVsc = 0;
    /// <summary>Do not change the keyboard state (no dead key left pending). Windows 10 1607 and later.</summary>
    private const uint NoStateChange = 0x4;

    public static string? TypedWithAltGr(uint virtualKey, bool shift)
    {
        var thread = GetWindowThreadProcessId(GetForegroundWindow(), out _);
        var layout = GetKeyboardLayout(thread);
        if (layout == IntPtr.Zero) layout = GetKeyboardLayout(0);

        var state = new byte[256];
        state[0x11] = state[0xA2] = Down;   // Ctrl, left Ctrl
        state[0x12] = state[0xA5] = Down;   // Alt, right Alt (AltGr)
        if (shift) state[0x10] = state[0xA0] = Down;

        var buffer = new StringBuilder(8);
        var scanCode = MapVirtualKeyEx(virtualKey, MapVkToVsc, layout);
        var count = ToUnicodeEx(virtualKey, scanCode, state, buffer, buffer.Capacity, NoStateChange, layout);
        // A dead key (count < 0) still means the combination is in use for typing.
        if (count < 0) return buffer.Length > 0 ? buffer.ToString(0, 1) : "´";
        if (count == 0) return null;
        var typed = buffer.ToString(0, count);
        // Ctrl alone turns letters into control codes; that is not something the user types.
        return typed.Any(char.IsControl) ? null : typed;
    }

    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);

    [DllImport("user32.dll")]
    private static extern IntPtr GetKeyboardLayout(uint thread);

    [DllImport("user32.dll")]
    private static extern uint MapVirtualKeyEx(uint code, uint mapType, IntPtr layout);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int ToUnicodeEx(uint virtualKey, uint scanCode, byte[] keyState,
        [Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder buffer, int bufferSize, uint flags, IntPtr layout);
}
