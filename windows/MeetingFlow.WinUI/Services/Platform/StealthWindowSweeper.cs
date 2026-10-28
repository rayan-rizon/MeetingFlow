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
/// A sweep, not a hook: while stealth is on, every quarter second it walks the
/// process's top-level windows and excludes any not excluded yet. Windows it
/// changed are put back when stealth turns off; windows that manage their own
/// affinity are left alone. Mirrors macOS <c>StealthWindowSweeper</c>.
/// </summary>
internal static class StealthWindowSweeper
{
    private const uint WdaNone = 0x0;
    private const uint WdaExcludeFromCapture = 0x11;
    private static readonly TimeSpan TickInterval = TimeSpan.FromMilliseconds(250);

    private static readonly object Gate = new();
    private static readonly HashSet<IntPtr> ExcludedBySweep = [];
    private static Timer? _timer;

    internal static bool IsActive { get; private set; }

    internal static void SetActive(bool active)
    {
        lock (Gate)
        {
            if (active == IsActive) return;
            IsActive = active;
            if (active)
            {
                _timer = new Timer(_ => Sweep(), null, TimeSpan.Zero, TickInterval);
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

    /// <summary>Exclude every visible top-level window of this process not yet excluded.</summary>
    internal static int Sweep()
    {
        lock (Gate)
        {
            if (!IsActive) return 0;
            ExcludedBySweep.RemoveWhere(hwnd => !IsWindow(hwnd));
            int changed = 0;
            foreach (IntPtr hwnd in OwnTopLevelWindows())
            {
                if (!IsWindowVisible(hwnd)) continue;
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
}
