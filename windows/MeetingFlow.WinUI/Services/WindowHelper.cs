using System;
using System.Runtime.InteropServices;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Window styling helper for WinUI 3.
/// Uses DWM API for Mica/Acrylic backdrop, dark mode title bar, and rounded corners.
/// </summary>
public static class WindowHelper
{
    [DllImport("dwmapi.dll", PreserveSig = true)]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

    [DllImport("dwmapi.dll")]
    private static extern int DwmExtendFrameIntoClientArea(IntPtr hwnd, ref MARGINS pMarInset);

    [StructLayout(LayoutKind.Sequential)]
    private struct MARGINS
    {
        public int cxLeftWidth;
        public int cxRightWidth;
        public int cyTopHeight;
        public int cyBottomHeight;
    }

    // DWMWA attributes
    private const int DWMWA_USE_IMMERSIVE_DARK_MODE = 20;
    private const int DWMWA_WINDOW_CORNER_PREFERENCE = 33;
    private const int DWMWA_SYSTEMBACKDROP_TYPE = 38;

    // Backdrop types
    private const int DWMSBT_MAINWINDOW = 2; // Mica
    private const int DWMSBT_TRANSIENTWINDOW = 3; // Acrylic

    // Corner preferences
    private const int DWMWCP_ROUND = 2;

    /// <summary>Apply modern glass + rounded corners styling to a WinUI 3 window.</summary>
    public static void ApplyModernWindowStyle(Microsoft.UI.Xaml.Window window, bool isTransient = false)
    {
        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(window);
        if (hwnd == IntPtr.Zero)
            throw new InvalidOperationException("Window handle not available.");

        // 1. Enable immersive dark mode for title bar
        int trueValue = 1;
        DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, ref trueValue, sizeof(int));

        // 2. Enable rounded corners
        int cornerPref = DWMWCP_ROUND;
        DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, ref cornerPref, sizeof(int));

        // 3. Enable backdrop (Mica / Acrylic)
        try
        {
            int backdropType = isTransient ? DWMSBT_TRANSIENTWINDOW : DWMSBT_MAINWINDOW;
            DwmSetWindowAttribute(hwnd, DWMWA_SYSTEMBACKDROP_TYPE, ref backdropType, sizeof(int));
        }
        catch
        {
            // Fallback for older Windows 11 versions
        }

        // 4. Extend frame for backdrop bleed
        MARGINS margins = new() { cxLeftWidth = -1, cxRightWidth = -1, cyTopHeight = -1, cyBottomHeight = -1 };
        DwmExtendFrameIntoClientArea(hwnd, ref margins);
    }

    // ── Window Positioning ────────────────────────────────────

    [DllImport("user32.dll")]
    private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

    [DllImport("user32.dll")]
    private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT { public int Left, Top, Right, Bottom; }

    private static readonly IntPtr HWND_TOPMOST = new(-1);
    private static readonly IntPtr HWND_NOTOPMOST = new(-2);
    private const uint SWP_NOMOVE = 0x0002;
    private const uint SWP_NOSIZE = 0x0001;
    private const uint SWP_NOACTIVATE = 0x0010;

    /// <summary>Make a window always-on-top or remove always-on-top.</summary>
    public static void SetTopmost(Microsoft.UI.Xaml.Window window, bool topmost)
    {
        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(window);
        SetWindowPos(hwnd, topmost ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
            SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    }

    /// <summary>Move a window by a delta offset (for hotkey nudging).</summary>
    public static void MoveWindowBy(Microsoft.UI.Xaml.Window window, int dx, int dy)
    {
        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(window);
        if (GetWindowRect(hwnd, out var rect))
        {
            SetWindowPos(hwnd, IntPtr.Zero,
                rect.Left + dx, rect.Top + dy, 0, 0,
                SWP_NOSIZE | SWP_NOACTIVATE);
        }
    }

    /// <summary>Set the window size programmatically.</summary>
    public static void SetWindowSize(Microsoft.UI.Xaml.Window window, int width, int height)
    {
        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(window);
        SetWindowPos(hwnd, IntPtr.Zero, 0, 0, width, height,
            SWP_NOMOVE | SWP_NOACTIVATE);
    }
}
