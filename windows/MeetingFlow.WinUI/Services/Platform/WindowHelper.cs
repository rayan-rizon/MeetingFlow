using System;
using System.Collections.Generic;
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
    private const int DWMWA_NCRENDERING_POLICY = 2;       // disable non-client rendering → no shadow
    private const int DWMNCRP_DISABLED = 1;
    private const int DWMWA_USE_IMMERSIVE_DARK_MODE = 20;
    private const int DWMWA_WINDOW_CORNER_PREFERENCE = 33;
    private const int DWMWA_BORDER_COLOR = 34;
    private const int DWMWA_SYSTEMBACKDROP_TYPE = 38;
    private const int DWMWA_COLOR_NONE = unchecked((int)0xFFFFFFFE);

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

        // 1b. Disable non-client rendering — this kills the DWM drop-shadow that DWM
        //     casts around the window regardless of WS_POPUP. Without this, even
        //     a borderless popup has a visible halo/gray-rectangle behind the rounded pill.
        int ncRenderingPolicy = DWMNCRP_DISABLED;
        DwmSetWindowAttribute(hwnd, DWMWA_NCRENDERING_POLICY, ref ncRenderingPolicy, sizeof(int));

        // 2. Do NOT let DWM round the window — our XAML Border with CornerRadius="28"
        //    is the sole rounded shape. DWMWCP_ROUND (2) clips our pill corners.
        int cornerPref = DWMWCP_DONOTROUND;
        DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, ref cornerPref, sizeof(int));

        // Hide the native rectangular DWM stroke so shaped XAML chrome owns the silhouette.
        int borderColor = DWMWA_COLOR_NONE;
        DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, ref borderColor, sizeof(int));

        // 3. Keep the system backdrop disabled. Transient acrylic paints outside a
        // custom popup region on some Windows builds, creating a rectangular halo.
        try
        {
            int backdropType = 1;
            DwmSetWindowAttribute(hwnd, DWMWA_SYSTEMBACKDROP_TYPE, ref backdropType, sizeof(int));
        }
        catch
        {
            // Fallback for older Windows 11 versions
        }

        // 4. Do NOT extend frame into client area. The previous DwmExtendFrameIntoClientArea
        //    call with negative margins caused DWM to render a shadow/halo AROUND the
        //    popup window — visible as a "gray rectangle behind the rounded pill"
        //    even though the WS_POPUP region was rounded. Zero margins = no frame bleed.
        MARGINS margins = new() { cxLeftWidth = 0, cxRightWidth = 0, cyTopHeight = 0, cyBottomHeight = 0 };
        DwmExtendFrameIntoClientArea(hwnd, ref margins);
    }

    /// <summary>
    /// Apply dark window chrome for standard overlapped windows (Settings, Onboarding, Auth).
    /// Sets DWM border color to match the dark background so no white/light border is visible,
    /// and uses DWM rounded corners (Win11) instead of DONOTROUND.
    /// </summary>
    public static void ApplyDarkWindowChrome(Window window)
        => ApplyWindowChrome(window, ThemeManager.IsDark);

    public static void ApplyWindowChrome(Window window, bool isDark)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        if (hwnd == IntPtr.Zero) return;

        // Enable immersive dark mode for caption buttons
        int darkMode = isDark ? 1 : 0;
        DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, ref darkMode, sizeof(int));

        // Use DWM rounded corners (standard Win11 behavior for overlapped windows)
        int cornerPref = DWMWCP_ROUND;
        DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, ref cornerPref, sizeof(int));

        // Set border color to match the dark background — eliminates the white border.
        // COLORREF format: 0x00BBGGRR (BGR, not RGB). #0D0F14 → R=0x0D, G=0x0F, B=0x14 → 0x00140F0D
        int borderColor = isDark ? 0x00140F0D : 0x00FAF7F5;
        DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, ref borderColor, sizeof(int));
    }

    // ── Acrylic Backdrop (macOS .thinMaterial parity) ─────────

    private static readonly Dictionary<IntPtr, DesktopAcrylicController> _acrylicControllers = new();
    private static readonly Dictionary<IntPtr, SystemBackdropConfiguration> _backdropConfigs = new();

    /// <summary>
    /// Apply DesktopAcrylicController for real background blur, matching macOS 3-layer glass morphism.
    /// Dark: black@0.40 tint + 0.15 luminosity.  Light: white@0.30 tint + 0.20 luminosity.
    /// </summary>
    public static void ApplyAcrylicBackdrop(Window window, bool isDark = true)
    {
        if (!DesktopAcrylicController.IsSupported()) return;

        var hwnd = WindowNative.GetWindowHandle(window);

        // Defensive: if a controller was already registered for this hwnd (e.g. a recycled
        // window handle), tear it down first so we never leak or double-target a backdrop.
        DisposeBackdrop(hwnd);

        var acrylicController = new DesktopAcrylicController();

        if (isDark)
        {
            // Compensates for the (now-transparent) XAML Border overlay so the bar reads
            // as the same depth as before, but with NO inside/outside color mismatch.
            acrylicController.TintColor = Windows.UI.Color.FromArgb(255, 0, 0, 0);
            acrylicController.TintOpacity = 0.55f;
            acrylicController.LuminosityOpacity = 0.20f;
            acrylicController.FallbackColor = Windows.UI.Color.FromArgb(230, 24, 26, 32);
        }
        else
        {
            acrylicController.TintColor = Windows.UI.Color.FromArgb(255, 255, 255, 255);
            acrylicController.TintOpacity = 0.40f;
            acrylicController.LuminosityOpacity = 0.25f;
            acrylicController.FallbackColor = Windows.UI.Color.FromArgb(230, 245, 247, 251);
        }

        var backdropConfig = new SystemBackdropConfiguration
        {
            IsInputActive = true,
            Theme = isDark
                ? SystemBackdropTheme.Dark
                : SystemBackdropTheme.Light
        };

        acrylicController.SetSystemBackdropConfiguration(backdropConfig);
        acrylicController.AddSystemBackdropTarget(WinRT.CastExtensions.As<ICompositionSupportsSystemBackdrop>(window));

        _acrylicControllers[hwnd] = acrylicController;
        _backdropConfigs[hwnd] = backdropConfig;
    }

    /// <summary>
    /// Dispose and unregister the acrylic backdrop for a window. MUST be called when a window
    /// closes — otherwise the DesktopAcrylicController and its compositor target leak, which can
    /// leave the compositor in a state where a freshly re-created window of the same type fails
    /// to render (the "second Settings window won't show" bug).
    /// </summary>
    public static void DisposeBackdrop(Window window)
    {
        try { DisposeBackdrop(WindowNative.GetWindowHandle(window)); } catch { /* window already gone */ }
    }

    private static void DisposeBackdrop(IntPtr hwnd)
    {
        if (_acrylicControllers.TryGetValue(hwnd, out var controller))
        {
            try { controller.Dispose(); } catch { /* best-effort */ }
            _acrylicControllers.Remove(hwnd);
        }
        _backdropConfigs.Remove(hwnd);
    }

    /// <summary>Update backdrop theme (call when theme changes).</summary>
    public static void UpdateBackdropTheme(bool isDark)
    {
        foreach (var backdropConfig in _backdropConfigs.Values)
            backdropConfig.Theme = isDark ? SystemBackdropTheme.Dark : SystemBackdropTheme.Light;

        foreach (var acrylicController in _acrylicControllers.Values)
        {
            if (isDark)
            {
                acrylicController.TintColor = Windows.UI.Color.FromArgb(255, 0, 0, 0);
                acrylicController.TintOpacity = 0.55f;
                acrylicController.LuminosityOpacity = 0.20f;
            }
            else
            {
                acrylicController.TintColor = Windows.UI.Color.FromArgb(255, 255, 255, 255);
                acrylicController.TintOpacity = 0.40f;
                acrylicController.LuminosityOpacity = 0.25f;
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

    // SetClassLongPtr / GetClassLongPtr — used to remove CS_DROPSHADOW from window class.
    // Disabling DWMWA_NCRENDERING_POLICY alone is NOT enough on Win11 — CS_DROPSHADOW
    // on the window CLASS causes DWM to render a soft halo around even WS_POPUP windows.
    [DllImport("user32.dll", EntryPoint = "SetClassLongPtrW")]
    private static extern IntPtr SetClassLongPtr64(IntPtr hWnd, int nIndex, IntPtr dwNewLong);

    [DllImport("user32.dll", EntryPoint = "GetClassLongPtrW")]
    private static extern IntPtr GetClassLongPtr64(IntPtr hWnd, int nIndex);

    [DllImport("user32.dll", EntryPoint = "SetClassLongW")]
    private static extern uint SetClassLong32(IntPtr hWnd, int nIndex, uint dwNewLong);

    [DllImport("user32.dll", EntryPoint = "GetClassLongW")]
    private static extern uint GetClassLong32(IntPtr hWnd, int nIndex);

    private const int GCL_STYLE = -26;
    private const uint CS_DROPSHADOW = 0x00020000;

    private const int GWL_STYLE = -16;
    private const int GWL_EXSTYLE = -20;
    private const int WS_EX_TOOLWINDOW = 0x00000080;
    private const int WS_EX_NOACTIVATE = 0x08000000;
    private const int WS_EX_LAYERED = 0x00080000;
    private const uint WS_OVERLAPPED = 0x00000000;
    private const uint WS_POPUP = 0x80000000;
    private const uint WS_VISIBLE = 0x10000000;
    private const uint WS_CHILD = 0x40000000;
    private const uint WS_MINIMIZE = 0x20000000;
    private const uint WS_MAXIMIZE = 0x01000000;
    private const uint WS_DISABLED = 0x08000000;
    private const uint WS_CLIPSIBLINGS = 0x04000000;
    private const uint WS_CLIPCHILDREN = 0x02000000;
    private const uint WS_CAPTION = 0x00C00000;
    private const uint WS_BORDER = 0x00800000;
    private const uint WS_DLGFRAME = 0x00400000;
    private const uint WS_VSCROLL = 0x00200000;
    private const uint WS_HSCROLL = 0x00100000;
    private const uint WS_SYSMENU = 0x00080000;
    private const uint WS_THICKFRAME = 0x00040000;
    private const uint WS_GROUP = 0x00020000;
    private const uint WS_TABSTOP = 0x00010000;
    private const uint WS_MINIMIZEBOX = 0x00020000;
    private const uint WS_MAXIMIZEBOX = 0x00010000;
    private const uint WS_OVERLAPPEDWINDOW = WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_THICKFRAME | WS_MINIMIZEBOX | WS_MAXIMIZEBOX;
    private const uint WM_NCLBUTTONDOWN = 0x00A1;
    private const uint SWP_FRAMECHANGED = 0x0020;
    private static readonly IntPtr HT_CAPTION = new(2);

    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")]
    private static extern IntPtr GetWindowLongPtr(IntPtr hWnd, int nIndex);

    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")]
    private static extern IntPtr SetWindowLongPtr(IntPtr hWnd, int nIndex, IntPtr dwNewLong);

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
    /// Strip all OS chrome (caption, border, sysmenu, thick frame) and convert the
    /// window into a true WS_POPUP, matching macOS NSPanel.borderless. Without this,
    /// `SetBorderAndTitleBar(false, false)` still leaves a 1–2 px DWM rectangle
    /// visible above and around the XAML rounded pill — the user-reported "rectangle
    /// around the bar". Must be called after AppWindow customization but before the
    /// window is first shown.
    /// </summary>
    public static void MakeBorderlessPopup(Window window)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        if (hwnd == IntPtr.Zero) return;

        long style = IntPtr.Size == 8
            ? GetWindowLongPtr(hwnd, GWL_STYLE).ToInt64()
            : GetWindowLong(hwnd, GWL_STYLE);

        // Remove caption, border, sysmenu, thick frame, dialog frame, min/max boxes.
        style &= ~(long)(WS_OVERLAPPEDWINDOW | WS_CAPTION | WS_BORDER | WS_DLGFRAME |
                          WS_SYSMENU | WS_THICKFRAME | WS_MINIMIZEBOX | WS_MAXIMIZEBOX);
        // Add popup, clip children/siblings to avoid edge bleed.
        style |= (long)(WS_POPUP | WS_CLIPCHILDREN | WS_CLIPSIBLINGS);

        if (IntPtr.Size == 8)
            SetWindowLongPtr(hwnd, GWL_STYLE, new IntPtr(style));
        else
            SetWindowLong(hwnd, GWL_STYLE, (int)style);

        // Force the frame to recompute so the new style takes effect immediately.
        SetWindowPos(hwnd, IntPtr.Zero, 0, 0, 0, 0,
            SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED);

        // SWP_FRAMECHANGED re-triggers DWM frame rendering and re-enables the drop
        // shadow. Re-apply the non-client-rendering DISABLED attribute AFTER the
        // SetWindowPos so the shadow stays off. Without this, DWM casts a soft gray
        // halo around the rounded pill that reads as a "gray rectangle behind the bar".
        int ncRenderingPolicy = DWMNCRP_DISABLED;
        DwmSetWindowAttribute(hwnd, DWMWA_NCRENDERING_POLICY, ref ncRenderingPolicy, sizeof(int));

        // Remove CS_DROPSHADOW from the window CLASS so DWM doesn't render the
        // soft halo. NCRENDERING_POLICY alone doesn't suppress this on Win11.
        if (IntPtr.Size == 8)
        {
            var classStyle = GetClassLongPtr64(hwnd, GCL_STYLE).ToInt64();
            classStyle &= ~(long)CS_DROPSHADOW;
            SetClassLongPtr64(hwnd, GCL_STYLE, new IntPtr(classStyle));
        }
        else
        {
            uint classStyle = GetClassLong32(hwnd, GCL_STYLE);
            classStyle &= ~CS_DROPSHADOW;
            SetClassLong32(hwnd, GCL_STYLE, classStyle);
        }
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

    [DllImport("user32.dll")]
    private static extern bool GetCursorPos(out POINT lpPoint);

    [DllImport("user32.dll")]
    private static extern uint GetDpiForWindow(IntPtr hWnd);

    [DllImport("gdi32.dll")]
    private static extern IntPtr CreateRoundRectRgn(int nLeftRect, int nTopRect, int nRightRect, int nBottomRect, int nWidthEllipse, int nHeightEllipse);

    [DllImport("user32.dll")]
    private static extern int SetWindowRgn(IntPtr hWnd, IntPtr hRgn, bool bRedraw);

    [DllImport("gdi32.dll")]
    private static extern bool DeleteObject(IntPtr hObject);

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT { public int X, Y; }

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

    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    [DllImport("user32.dll")]
    private static extern bool IsIconic(IntPtr hWnd);

    private const int SW_RESTORE = 9;
    private const int SW_SHOW = 5;

    /// <summary>
    /// Bring a window to the front and give it focus. Handles minimized state.
    /// Use this instead of just Activate() when the window may be hidden behind
    /// a topmost window (like the overlay).
    /// </summary>
    public static void BringToFront(Window window)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        if (hwnd == IntPtr.Zero) return;

        if (IsIconic(hwnd))
            ShowWindow(hwnd, SW_RESTORE);
        else
            ShowWindow(hwnd, SW_SHOW);

        SetForegroundWindow(hwnd);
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

    /// <summary>Get the current cursor position in physical screen pixels.</summary>
    public static Windows.Graphics.PointInt32 GetCursorPosition()
    {
        return GetCursorPos(out var point)
            ? new Windows.Graphics.PointInt32(point.X, point.Y)
            : new Windows.Graphics.PointInt32(0, 0);
    }

    public static double GetRasterizationScale(Window window)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        if (hwnd == IntPtr.Zero)
            return 1.0;

        var dpi = GetDpiForWindow(hwnd);
        return dpi > 0 ? dpi / 96.0 : 1.0;
    }

    /// <summary>Physically clip the HWND to a rounded rectangle so no native rectangular box leaks through.</summary>
    public static void SetRoundedWindowRegion(Window window, int width, int height, int radius)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        if (hwnd == IntPtr.Zero || width <= 0 || height <= 0)
            return;

        // CRITICAL: clamp the radius so the rounding ellipse never exceeds the
        // window's own dimensions. CreateRoundRectRgn produces a *degenerate* region
        // when the ellipse diameter is larger than the rectangle height (or width) —
        // GDI then clips the top/bottom edge and the bare black HWND surface bleeds
        // through as a hard "black border" along the top of the bar. A 44px-tall
        // compact bar can therefore never round at more than 22px, and a 32px-tall
        // minimized pill never more than 16px. Clamp to half the smaller dimension.
        int maxRadius = Math.Max(1, Math.Min(width, height) / 2);
        int safeRadius = Math.Clamp(radius, 1, maxRadius);
        int diameter = Math.Max(1, safeRadius * 2);

        var region = CreateRoundRectRgn(0, 0, width + 1, height + 1, diameter, diameter);
        if (region == IntPtr.Zero)
            return;

        if (SetWindowRgn(hwnd, region, true) == 0)
            DeleteObject(region);
    }

    public static void UseAntialiasedDwmCorners(Window window)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        if (hwnd == IntPtr.Zero) return;

        SetWindowRgn(hwnd, IntPtr.Zero, true);
        int cornerPref = DWMWCP_ROUND;
        DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, ref cornerPref, sizeof(int));
    }

    public static void UseCustomWindowRegion(Window window)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        if (hwnd == IntPtr.Zero) return;

        int cornerPref = DWMWCP_DONOTROUND;
        DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, ref cornerPref, sizeof(int));
    }

    /// <summary>
    /// Set the window size programmatically. Uses AppWindow.Resize (the WinUI 3
    /// canonical resize API) which goes through the proper WinAppSDK presenter
    /// pipeline; raw SetWindowPos sometimes appears to ignore size requests on
    /// WS_POPUP windows that previously had OverlappedPresenter.SetBorderAndTitleBar
    /// applied. Falls back to SetWindowPos if AppWindow can't be resolved.
    /// </summary>
    public static void SetWindowSize(Window window, int width, int height)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        if (hwnd == IntPtr.Zero) return;

        try
        {
            var id = Microsoft.UI.Win32Interop.GetWindowIdFromWindow(hwnd);
            var appWindow = Microsoft.UI.Windowing.AppWindow.GetFromWindowId(id);
            if (appWindow is not null)
            {
                appWindow.Resize(new Windows.Graphics.SizeInt32(width, height));
                return;
            }
        }
        catch { /* fall through */ }

        SetWindowPos(hwnd, IntPtr.Zero, 0, 0, width, height,
            SWP_NOMOVE | SWP_NOACTIVATE);
    }
}
