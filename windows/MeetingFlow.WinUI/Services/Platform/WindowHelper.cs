using System;
using System.Runtime.InteropServices;
using Microsoft.UI.Composition;
using Microsoft.UI.Composition.SystemBackdrops;
using Microsoft.UI.Xaml;
using WinRT.Interop;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Window styling helper for WinUI 3.
/// Uses DWM API and DesktopAcrylicController for glass morphism backdrop,
/// dark mode title bar, rounded corners, non-activating tool window support,
/// and drag-by-caption.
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
    private const int DWMWCP_DONOTROUND = 1; // Let XAML Border control the shape exclusively
    private const int DWMWCP_ROUND      = 2; // kept for reference, not used on overlay

    /// <summary>Apply modern glass + rounded corners styling to a WinUI 3 window.</summary>
    public static void ApplyModernWindowStyle(Window window, bool isTransient = false)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        if (hwnd == IntPtr.Zero)
            throw new InvalidOperationException("Window handle not available.");

        // 1. Enable immersive dark mode for title bar
        int trueValue = 1;
        DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, ref trueValue, sizeof(int));

        // 2. Do NOT let DWM round the window — our XAML Border with CornerRadius="28"
        //    is the sole rounded shape. DWMWCP_ROUND (2) clips our pill corners.
        int cornerPref = DWMWCP_DONOTROUND;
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

    // ── Acrylic Backdrop (macOS .thinMaterial parity) ─────────

    private static DesktopAcrylicController? _acrylicController;
    private static SystemBackdropConfiguration? _backdropConfig;

    /// <summary>
    /// Apply DesktopAcrylicController for real background blur, matching macOS 3-layer glass morphism.
    /// Dark: black@0.40 tint + 0.15 luminosity.  Light: white@0.30 tint + 0.20 luminosity.
    /// </summary>
    public static void ApplyAcrylicBackdrop(Window window, bool isDark = true)
    {
        if (!DesktopAcrylicController.IsSupported()) return;

        _acrylicController = new DesktopAcrylicController();

        if (isDark)
        {
            _acrylicController.TintColor = Windows.UI.Color.FromArgb(255, 0, 0, 0);
            _acrylicController.TintOpacity = 0.40f;
            _acrylicController.LuminosityOpacity = 0.15f;
            _acrylicController.FallbackColor = Windows.UI.Color.FromArgb(230, 24, 26, 32);
        }
        else
        {
            _acrylicController.TintColor = Windows.UI.Color.FromArgb(255, 255, 255, 255);
            _acrylicController.TintOpacity = 0.30f;
            _acrylicController.LuminosityOpacity = 0.20f;
            _acrylicController.FallbackColor = Windows.UI.Color.FromArgb(230, 245, 247, 251);
        }

        _backdropConfig = new SystemBackdropConfiguration
        {
            IsInputActive = true,
            Theme = isDark
                ? SystemBackdropTheme.Dark
                : SystemBackdropTheme.Light
        };

        _acrylicController.SetSystemBackdropConfiguration(_backdropConfig);
        _acrylicController.AddSystemBackdropTarget(WinRT.CastExtensions.As<ICompositionSupportsSystemBackdrop>(window));
    }

    /// <summary>Update backdrop theme (call when theme changes).</summary>
    public static void UpdateBackdropTheme(bool isDark)
    {
        if (_backdropConfig is not null)
            _backdropConfig.Theme = isDark ? SystemBackdropTheme.Dark : SystemBackdropTheme.Light;

        if (_acrylicController is not null)
        {
            if (isDark)
            {
                _acrylicController.TintColor = Windows.UI.Color.FromArgb(255, 0, 0, 0);
                _acrylicController.TintOpacity = 0.40f;
                _acrylicController.LuminosityOpacity = 0.15f;
            }
            else
            {
                _acrylicController.TintColor = Windows.UI.Color.FromArgb(255, 255, 255, 255);
                _acrylicController.TintOpacity = 0.30f;
                _acrylicController.LuminosityOpacity = 0.20f;
            }
        }
    }

    // ── Tool Window (non-activating, macOS NSPanel parity) ────

    [DllImport("user32.dll", SetLastError = true)]
    private static extern int GetWindowLong(IntPtr hWnd, int nIndex);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);

    [DllImport("user32.dll")]
    private static extern bool SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);

    private const int GWL_EXSTYLE = -20;
    private const int WS_EX_TOOLWINDOW = 0x00000080;
    private const int WS_EX_NOACTIVATE = 0x08000000;
    private const uint WM_NCLBUTTONDOWN = 0x00A1;
    private static readonly IntPtr HT_CAPTION = new(2);

    /// <summary>
    /// Make a window behave like macOS NSPanel: no taskbar entry, non-activating.
    /// Matches .nonactivatingPanel + .utilityWindow style mask.
    /// </summary>
    public static void SetToolWindow(Window window)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        int exStyle = GetWindowLong(hwnd, GWL_EXSTYLE);
        SetWindowLong(hwnd, GWL_EXSTYLE, exStyle | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE);
    }

    /// <summary>
    /// Initiate window drag by sending a caption-area mouse-down message.
    /// Matches macOS isMovableByWindowBackground = true.
    /// </summary>
    public static void DragWindow(Window window)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        SendMessage(hwnd, WM_NCLBUTTONDOWN, HT_CAPTION, IntPtr.Zero);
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
    public static void SetTopmost(Window window, bool topmost)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        SetWindowPos(hwnd, topmost ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
            SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    }

    /// <summary>Move a window by a delta offset (for hotkey nudging).</summary>
    public static void MoveWindowBy(Window window, int dx, int dy)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        if (GetWindowRect(hwnd, out var rect))
        {
            SetWindowPos(hwnd, IntPtr.Zero,
                rect.Left + dx, rect.Top + dy, 0, 0,
                SWP_NOSIZE | SWP_NOACTIVATE);
        }
    }

    /// <summary>Set the window size programmatically.</summary>
    public static void SetWindowSize(Window window, int width, int height)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        SetWindowPos(hwnd, IntPtr.Zero, 0, 0, width, height,
            SWP_NOMOVE | SWP_NOACTIVATE);
    }
}
