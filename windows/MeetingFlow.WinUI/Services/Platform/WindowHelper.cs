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
    public static void ApplyBrandIcon(Window window, bool? isDark = null)
    {
        var name = (isDark ?? ThemeManager.IsDark) ? "AppIconDark.ico" : "AppIconLight.ico";
        var path = System.IO.Path.Combine(AppContext.BaseDirectory, "Assets", name);
        if (System.IO.File.Exists(path)) window.AppWindow.SetIcon(path);
    }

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
        ApplyBrandIcon(window);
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
        ApplyBrandIcon(window, isDark);
        var hwnd = WindowNative.GetWindowHandle(window);
        if (hwnd == IntPtr.Zero) return;

        // Enable immersive dark mode for caption buttons
        int darkMode = isDark ? 1 : 0;
        DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, ref darkMode, sizeof(int));

        // Use DWM rounded corners (standard Win11 behavior for overlapped windows)
        int cornerPref = DWMWCP_ROUND;
        DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, ref cornerPref, sizeof(int));

        // Set border color to match the dark background — eliminates the white border.
        // COLORREF format: 0x00BBGGRR (BGR, not RGB). #07070A → R=0x07, G=0x07, B=0x0A → 0x000A0707
        int borderColor = isDark ? 0x000A0707 : 0x00FAF7F5;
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

    // ── Quit confirmation ─────────────────────────────────────

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int MessageBoxW(IntPtr hWnd, string text, string caption, uint type);

    private const uint MB_YESNO = 0x4, MB_ICONWARNING = 0x30, MB_DEFBUTTON2 = 0x100, MB_TOPMOST = 0x40000;
    private const int IDYES = 6;

    /// <summary>
    /// Ask before quitting ends a live meeting. A native box rather than a
    /// ContentDialog: the overlay is a 44px bar and crushes dialogs parented to it.
    /// "Cancel" is the default so a stray Enter keeps the meeting.
    /// </summary>
    public static bool ConfirmQuitDuringMeeting() =>
        MessageBoxW(
            IntPtr.Zero,
            "A meeting is in progress. Quitting ends it and saves what was captured so far.",
            "End the meeting and quit?",
            MB_YESNO | MB_ICONWARNING | MB_DEFBUTTON2 | MB_TOPMOST) == IDYES;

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
    private const int WS_EX_TRANSPARENT = 0x00000020;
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
    /// Click-through: when enabled the pointer passes through the overlay to the
    /// window underneath. WS_EX_TRANSPARENT needs WS_EX_LAYERED to take effect,
    /// so we add both and only strip TRANSPARENT again when turning it off — the
    /// layered flag is left in place because the overlay renders composited.
    /// macOS parity: NSWindow.ignoresMouseEvents.
    /// </summary>
    public static void SetClickThrough(Window window, bool enabled)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        if (hwnd == IntPtr.Zero) return;
        int exStyle = GetWindowLong(hwnd, GWL_EXSTYLE);
        int updated = enabled
            ? exStyle | WS_EX_LAYERED | WS_EX_TRANSPARENT
            : exStyle & ~WS_EX_TRANSPARENT;
        SetWindowLong(hwnd, GWL_EXSTYLE, updated);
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

        // Strip ALL non-client borders via WM_NCCALCSIZE before SWP_FRAMECHANGED so WinAppSDK
        // cannot push DesktopChildSiteBridge down 1px or paint a 1px white top border line.
        InstallBorderlessPopupSubclass(hwnd);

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

    private delegate IntPtr BorderlessSubclassProc(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam, UIntPtr uIdSubclass, UIntPtr dwRefData);
    private static readonly Dictionary<IntPtr, BorderlessSubclassProc> _borderlessSubclasses = new();
    private static readonly UIntPtr BorderlessSubclassId = new(0x4D460001);

    private static void InstallBorderlessPopupSubclass(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero || _borderlessSubclasses.ContainsKey(hwnd)) return;
        BorderlessSubclassProc proc = BorderlessWindowProc;
        if (SetWindowSubclass(hwnd, proc, BorderlessSubclassId, UIntPtr.Zero))
            _borderlessSubclasses[hwnd] = proc;
    }

    private static IntPtr BorderlessWindowProc(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam, UIntPtr uIdSubclass, UIntPtr dwRefData)
    {
        const uint WM_ERASEBKGND = 0x0014;
        const uint WM_NCDESTROY = 0x0082;
        const uint WM_NCCALCSIZE = 0x0083;
        const uint WM_NCPAINT = 0x0085;

        if (msg == WM_NCCALCSIZE && wParam != IntPtr.Zero) return IntPtr.Zero;
        if (msg == WM_NCPAINT) return IntPtr.Zero;
        if (msg == WM_ERASEBKGND) return new IntPtr(1);
        if (msg == WM_NCDESTROY)
        {
            RemoveWindowSubclass(hwnd, _borderlessSubclasses.GetValueOrDefault(hwnd)!, BorderlessSubclassId);
            _borderlessSubclasses.Remove(hwnd);
        }
        return DefSubclassProc(hwnd, msg, wParam, lParam);
    }

    [DllImport("comctl32.dll", SetLastError = true)]
    private static extern bool SetWindowSubclass(IntPtr hWnd, BorderlessSubclassProc pfnSubclass, UIntPtr uIdSubclass, UIntPtr dwRefData);

    [DllImport("comctl32.dll", SetLastError = true)]
    private static extern bool RemoveWindowSubclass(IntPtr hWnd, BorderlessSubclassProc pfnSubclass, UIntPtr uIdSubclass);

    [DllImport("comctl32.dll")]
    private static extern IntPtr DefSubclassProc(IntPtr hWnd, uint uMsg, IntPtr wParam, IntPtr lParam);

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
    /// <summary>
    /// Turns the DWM show/hide animation (the ghost that scales in at the window's rectangle) off or on.
    /// DWMWA_TRANSITIONS_FORCEDISABLED = 3.
    /// </summary>
    public static void SetTransitionsDisabled(Window window, bool disabled)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        if (hwnd == IntPtr.Zero) return;
        int value = disabled ? 1 : 0;
        DwmSetWindowAttribute(hwnd, 3, ref value, sizeof(int));
    }

    [DllImport("gdi32.dll")]
    private static extern IntPtr CreateSolidBrush(uint colorRef);

    /// <summary>
    /// Sets the Win32 background brush a window paints before XAML has rendered its first frame.
    /// A WinUI window with no system backdrop otherwise flashes the default white class brush.
    /// </summary>
    public static void SetFirstFrameBackground(Window window, byte r, byte g, byte b)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        if (hwnd == IntPtr.Zero) return;
        var brush = CreateSolidBrush((uint)(r | (g << 8) | (b << 16)));
        const int GCLP_HBRBACKGROUND = -10;
        if (IntPtr.Size == 8) SetClassLongPtr64(hwnd, GCLP_HBRBACKGROUND, brush);
        else SetClassLong32(hwnd, GCLP_HBRBACKGROUND, (uint)brush.ToInt32());
    }

    /// <summary>
    /// DWMWA_CLOAK = 13: the window stays shown, laid out and activated but DWM does not draw it,
    /// and no open animation plays until it is uncloaked.
    /// </summary>
    public static int SetCloaked(Window window, bool cloaked)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        if (hwnd == IntPtr.Zero) return -1;
        int value = cloaked ? 1 : 0;
        return DwmSetWindowAttribute(hwnd, 13, ref value, sizeof(int));
    }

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

    /// <summary>Move a window by a delta offset (clamped inside visible display work areas).</summary>
    public static void MoveWindowBy(Window window, int dx, int dy)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        if (GetWindowRect(hwnd, out var rect))
            MoveWindowToClamped(window, rect.Left + dx, rect.Top + dy);
    }

    /// <summary>Move a window to screen coordinates, clamping outer edges to display work areas.</summary>
    public static void MoveWindowToClamped(Window window, int targetX, int targetY)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        if (hwnd == IntPtr.Zero || !GetWindowRect(hwnd, out var rect)) return;

        int width = Math.Max(1, rect.Right - rect.Left);
        int height = Math.Max(1, rect.Bottom - rect.Top);
        var (clampedX, clampedY) = ClampPositionToDisplays(new ScreenRect(targetX, targetY, width, height));

        if (rect.Left != clampedX || rect.Top != clampedY)
            SetWindowPos(hwnd, IntPtr.Zero, clampedX, clampedY, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE);
    }

    private static (int X, int Y) ClampPositionToDisplays(ScreenRect candidate)
    {
        try
        {
            var center = new Windows.Graphics.PointInt32(
                candidate.X + candidate.Width / 2,
                candidate.Y + candidate.Height / 2);
            var primary = ToScreenRect(Microsoft.UI.Windowing.DisplayArea.GetFromPoint(
                center, Microsoft.UI.Windowing.DisplayAreaFallback.Nearest).WorkArea);
            var allDisplays = Microsoft.UI.Windowing.DisplayArea.FindAll();
            var areas = new List<ScreenRect>(allDisplays.Count);
            for (int i = 0; i < allDisplays.Count; i++)
                areas.Add(ToScreenRect(allDisplays[i].WorkArea));

            return OverlayLayoutPolicy.ClampToWorkAreas(candidate, primary, areas);
        }
        catch
        {
            return (candidate.X, candidate.Y);
        }
    }

    private static ScreenRect ToScreenRect(Windows.Graphics.RectInt32 rect) =>
        new(rect.X, rect.Y, rect.Width, rect.Height);

    /// <summary>Get the current cursor position in physical screen pixels.</summary>
    public static Windows.Graphics.PointInt32 GetCursorPosition()
    {
        return GetCursorPos(out var point)
            ? new Windows.Graphics.PointInt32(point.X, point.Y)
            : new Windows.Graphics.PointInt32(0, 0);
    }

    /// <summary>Physical pixels per DIP of this window's content: the display scale times the app's own zoom
    /// (<see cref="UiZoom"/>). Use it for every DIP-to-pixel conversion of the window.</summary>
    public static double GetRasterizationScale(Window window) => GetDisplayScale(window) * UiZoom.For(window);

    /// <summary>The display's own scale for this window (1.0 at 100%), without the app's zoom.</summary>
    public static double GetDisplayScale(Window window)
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
    /// Drop any GDI window region and stop DWM from rounding, leaving the shape entirely
    /// to XAML.
    /// </summary>
    /// <remarks>
    /// Pairs with <see cref="MakeWindowSurfaceTransparent"/>. A GDI region is a one-bit
    /// stencil: every pixel is either fully kept or fully cut, so a rounded region draws
    /// its arc as a visible staircase — the "rounded corners are showing pixels" defect.
    /// DWM's own rounding is anti-aliased but its radius is fixed by the shell (about 8px)
    /// and cannot be told to match the 22px pill this app draws. Neither mechanism can
    /// produce macOS's shape, so both are switched off and an anti-aliased XAML Border
    /// owns the silhouette instead.
    /// </remarks>
    public static void ClearWindowShapeToXaml(Window window)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        if (hwnd == IntPtr.Zero) return;

        SetWindowRgn(hwnd, IntPtr.Zero, true);

        int cornerPref = DWMWCP_DONOTROUND;
        DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, ref cornerPref, sizeof(int));

        int borderColor = DWMWA_COLOR_NONE;
        DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, ref borderColor, sizeof(int));
    }

    [DllImport("dwmapi.dll")]
    private static extern int DwmEnableBlurBehindWindow(IntPtr hwnd, ref DWM_BLURBEHIND blurBehind);

    [StructLayout(LayoutKind.Sequential)]
    private struct DWM_BLURBEHIND
    {
        public int dwFlags;
        public bool fEnable;
        public IntPtr hRgnBlur;
        public bool fTransitionOnMaximized;
    }

    private const int DWM_BB_ENABLE = 0x1;
    private const int DWM_BB_BLURREGION = 0x2;

    [DllImport("gdi32.dll")]
    private static extern IntPtr CreateRectRgn(int left, int top, int right, int bottom);

    /// <summary>
    /// Ask DWM to composite the window's client area with per-pixel alpha.
    /// </summary>
    /// <remarks>
    /// The <c>SystemBackdrop</c> route is closed on this SDK — the ABI rejects WinAppSDK
    /// brushes with E_NOINTERFACE because it wants system-compositor ones. This is the older
    /// Win32 route to the same end: enabling blur-behind over a deliberately <em>empty</em>
    /// region switches the window into alpha compositing without actually blurring anything,
    /// so whatever the XAML tree leaves unpainted becomes see-through.
    ///
    /// That is what allows an anti-aliased XAML Border to be the window's silhouette at the
    /// full macOS pill radius, instead of the shell's fixed ~8px rounding or a hard-edged GDI
    /// region.
    /// </remarks>
    public static bool EnablePerPixelAlpha(Window window)
    {
        try
        {
            var hwnd = WindowNative.GetWindowHandle(window);
            if (hwnd == IntPtr.Zero) return false;

            // An empty region means "blur nothing" while still turning alpha compositing on.
            // A non-empty region is not used here: DWM stopped honouring blur-behind regions
            // after Windows 7, so asking for one buys nothing and risks the shell clipping the
            // window to it. Alpha is the whole point.
            var emptyRegion = CreateRectRgn(0, 0, -1, -1);
            var blurBehind = new DWM_BLURBEHIND
            {
                dwFlags = DWM_BB_ENABLE | DWM_BB_BLURREGION,
                fEnable = true,
                hRgnBlur = emptyRegion,
                fTransitionOnMaximized = false,
            };

            int hr = DwmEnableBlurBehindWindow(hwnd, ref blurBehind);
            DeleteObject(emptyRegion);

            if (hr < 0)
            {
                TransparencyDiagnostic += $"; blurBehind hr=0x{hr:X8}";
                return false;
            }

            TransparencyDiagnostic += "; blurBehind ok";
            return true;
        }
        catch (Exception ex)
        {
            TransparencyDiagnostic += "; blurBehind " + ex.Message;
            return false;
        }
    }

    /// <summary>Result of the fallback alpha-composition attempt.</summary>
    public static string TransparencyDiagnostic { get; private set; } = "not attempted";

    /// <summary>Result of the last <see cref="ApplyShapedAcrylicBackdrop"/> attempt.</summary>
    public static string BackdropDiagnostic { get; private set; } = "not attempted";

    // ── Shaped acrylic (macOS .thinMaterial on a rounded panel) ───────────────

    private static readonly Dictionary<IntPtr, Window> _shapedBackdrops = new();

    public static bool ApplyShapedAcrylicBackdrop(Window window, double cornerRadius, bool isDark)
    {
        if (!DesktopAcrylicController.IsSupported()) { BackdropDiagnostic = "acrylic unsupported"; return false; }
        var hwnd = WindowNative.GetWindowHandle(window);
        DisposeShapedBackdrop(hwnd);
        try
        {
            // Let WinUI own the system compositor, target and controller lifecycle.
            // Manually replacing the system brush can fail at the compositor commit,
            // beyond the reach of managed exception handlers.
            int hostBackdropEnabled = 1;
            DwmSetWindowAttribute(hwnd, 17 /* DWMWA_USE_HOSTBACKDROPBRUSH */, ref hostBackdropEnabled, sizeof(int));
            window.SystemBackdrop = new RoundedAcrylicBackdrop(window, cornerRadius);
            _shapedBackdrops[hwnd] = window;
            ClearWindowShapeToXaml(window);
            UpdateShapedBackdrop(window, cornerRadius);
            BackdropDiagnostic = "WinUI desktop acrylic with antialiased composition mask";
            return true;
        }
        catch (Exception ex)
        {
            _shapedBackdrops.Remove(hwnd);
            BackdropDiagnostic = ex.GetType().Name + ": " + ex.Message;
            return false;
        }
    }
    public static void UpdateShapedBackdrop(Window window, double cornerRadius, double? visibleHeight = null, double? visibleWidth = null)
    {
        if (!_shapedBackdrops.ContainsKey(WindowNative.GetWindowHandle(window))) return;
        if (window.SystemBackdrop is RoundedAcrylicBackdrop backdrop) backdrop.Resize(cornerRadius, visibleHeight, visibleWidth);
    }
    /// <summary>Refined layout: mask the acrylic to a floating pill plus a card below it (see RoundedAcrylicBackdrop.SetFloating).</summary>
    public static void SetShapedBackdropFloating(Window window, bool floating, double cardTopDip, Windows.Foundation.Rect pillDip, Windows.Foundation.Rect? cardBoundsDip = null)
    {
        if (window.SystemBackdrop is RoundedAcrylicBackdrop backdrop) backdrop.SetFloating(floating, cardTopDip, pillDip, cardBoundsDip);
    }
    /// <summary>The blur strength of the shaped acrylic, 0 (clear) to 1 (full). macOS <c>OverlaySurface.materialOpacity</c>.</summary>
    public static void SetShapedBackdropStrength(Window window, double strength)
    {
        if (window.SystemBackdrop is RoundedAcrylicBackdrop backdrop) backdrop.SetStrength(strength);
    }
    public static bool HasShapedBackdrop(Window window) => _shapedBackdrops.ContainsKey(WindowNative.GetWindowHandle(window));
    public static void DisposeShapedBackdrop(Window window)
    {
        try { DisposeShapedBackdrop(WindowNative.GetWindowHandle(window)); } catch { }
    }
    private static void DisposeShapedBackdrop(IntPtr hwnd)
    {
        if (!_shapedBackdrops.Remove(hwnd, out var window)) return;
        try { window.SystemBackdrop = null; } catch { }
    }
    public static void UpdateShapedBackdropTheme(bool isDark)
    {
        // DesktopAcrylicBackdrop follows the XamlRoot's actual theme automatically.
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
