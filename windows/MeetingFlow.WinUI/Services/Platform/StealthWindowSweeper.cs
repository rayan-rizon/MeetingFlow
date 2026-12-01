using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Keeps every top-level window this process puts on screen out of screen
/// capture while stealth is on — not only the windows Meeting Flow creates.
///
/// The overlay, Settings and sign-in windows set their own display affinity
/// (<see cref="WindowStealthManager"/>). Windows the framework makes for us do
/// not: a file picker's dialog, a message box, a windowed popup or tooltip.
/// Each is its own HWND with default capture visibility, so it showed in a
/// screen share while the overlay beside it was hidden.
///
/// Popup opening events sweep synchronously, including pre-created hidden
/// windows, before their first visible content. A quarter-second fallback also
/// covers windows the framework opens outside those events. Windows it
/// changed are put back when stealth turns off; windows that manage their own
/// affinity are left alone. Mirrors macOS <c>StealthWindowSweeper</c>.
/// </summary>
internal static partial class StealthWindowSweeper
{
    private const uint WdaNone = 0x0;
    private const uint WdaExcludeFromCapture = 0x11;
    private static readonly TimeSpan TickInterval = TimeSpan.FromMilliseconds(250);

    private static readonly object Gate = new();
    private static readonly HashSet<IntPtr> ExcludedBySweep = [];
    private static Timer? _timer;

    internal static bool IsActive { get; private set; }

    internal static void SetActive(bool active, bool useFallbackTimer = true)
    {
        lock (Gate)
        {
            if (active == IsActive) return;
            IsActive = active;
            if (active)
            {
                _timer = useFallbackTimer
                    ? new Timer(_ => Sweep(), null, TimeSpan.Zero, TickInterval)
                    : null;
                return;
            }
            _timer?.Dispose();
            _timer = null;
            foreach (IntPtr hwnd in ExcludedBySweep)
            {
                if (IsWindow(hwnd)) SetWindowDisplayAffinity(hwnd, WdaNone);
            }
            ExcludedBySweep.Clear();
        }
    }

    /// <summary>Protect owned top-level windows, including hidden popup hosts before they are shown.</summary>
    internal static int Sweep()
    {
        lock (Gate)
        {
            if (!IsActive) return 0;
            ExcludedBySweep.RemoveWhere(hwnd => !IsWindow(hwnd));
            int changed = 0;
            foreach (IntPtr hwnd in OwnTopLevelWindows())
            {
                if (!ShouldProtectWindow(hwnd)) continue;
                if (GetWindowDisplayAffinity(hwnd, out uint affinity) && affinity != WdaNone) continue;
                if (!SetWindowDisplayAffinity(hwnd, WdaExcludeFromCapture)) continue;
                ExcludedBySweep.Add(hwnd);
                changed++;
            }
            if (changed > 0) AppLogger.UI.Info($"Stealth sweep excluded {changed} window(s) from capture");
            return changed;
        }
    }

    private static List<IntPtr> OwnTopLevelWindows()
    {
        uint pid = (uint)Environment.ProcessId;
        var windows = new List<IntPtr>();
        EnumWindows((hwnd, _) =>
        {
            GetWindowThreadProcessId(hwnd, out uint owner);
            if (owner == pid) windows.Add(hwnd);
            return true;
        }, IntPtr.Zero);
        return windows;
    }

    /// <summary>
    /// Protects visible application windows and pre-frame popup hosts (WS_POPUP) while skipping
    /// invisible system/framework helper windows (MediaPlayer SMTC's hidden 136x39 overlapped
    /// window, H.NotifyIcon, IME hosts) and unactivated WinUIDesktopWin32WindowClass windows,
    /// whose DWM alpha composition or ghost titlebars at (0, 0) break if excluded early.
    /// </summary>
    internal static bool ShouldProtectWindow(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero) return false;
        var cls = new System.Text.StringBuilder(256);
        string className = GetClassName(hwnd, cls, cls.Capacity) > 0 ? cls.ToString() : string.Empty;
        if (!ShouldProtectClassName(className)) return false;
        if (IsWindowVisible(hwnd)) return true;
        if (string.Equals(className, "WinUIDesktopWin32WindowClass", StringComparison.Ordinal)) return false;
        long style = GetWindowStyle(hwnd);
        const long WsPopup = 0x80000000L;
        return (style & WsPopup) != 0;
    }

    internal static bool ShouldProtectClassName(string className)
        => !className.StartsWith("H.NotifyIcon", StringComparison.Ordinal)
            && !className.StartsWith("MediaPlayer SMTC", StringComparison.Ordinal)
            && !string.Equals(className, "IME", StringComparison.Ordinal)
            && !string.Equals(className, "MSCTFIME UI", StringComparison.Ordinal);

    private static long GetWindowStyle(IntPtr hwnd)
    {
        const int GwlStyle = -16;
        return IntPtr.Size == 8 ? GetWindowLongPtr64(hwnd, GwlStyle).ToInt64() : GetWindowLong32(hwnd, GwlStyle);
    }

    private delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool EnumWindows(EnumWindowsProc callback, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint processId);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool IsWindow(IntPtr hwnd);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool IsWindowVisible(IntPtr hwnd);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetWindowDisplayAffinity(IntPtr hwnd, out uint affinity);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetWindowDisplayAffinity(IntPtr hwnd, uint affinity);

    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")]
    private static extern IntPtr GetWindowLongPtr64(IntPtr hwnd, int index);

    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")]
    private static extern int GetWindowLong32(IntPtr hwnd, int index);
}
