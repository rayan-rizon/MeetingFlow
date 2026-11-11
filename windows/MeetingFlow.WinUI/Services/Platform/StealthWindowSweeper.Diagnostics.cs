using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

namespace MeetingFlow.WinUI.Services;

internal static partial class StealthWindowSweeper
{
    /// <summary>Read-only verification of this process's native window hosts.</summary>
    internal static IReadOnlyList<WindowCaptureState> CaptureState()
    {
        var states = new List<WindowCaptureState>();
        foreach (var hwnd in OwnTopLevelWindows())
        {
            var name = new StringBuilder(256);
            GetClassName(hwnd, name, name.Capacity);
            uint? affinity = GetWindowDisplayAffinity(hwnd, out var value) ? value : null;
            states.Add(new WindowCaptureState(hwnd.ToInt64(), name.ToString(), IsWindowVisible(hwnd), affinity));
        }
        return states;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassName(IntPtr window, StringBuilder name, int capacity);

    internal readonly record struct WindowCaptureState(long Handle, string ClassName, bool Visible, uint? Affinity);
}
