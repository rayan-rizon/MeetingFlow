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

    /// <summary>
    /// Make the window's composition surface per-pixel transparent, so anything the XAML
    /// tree leaves unpainted shows the desktop through instead of an opaque black plate.
    /// </summary>
    /// <remarks>
    /// WinUI clears each window to an opaque backdrop before compositing XAML over it.
    /// Replacing that backdrop with a fully transparent colour brush is the supported way
    /// to opt out; the window then honours the alpha of whatever XAML draws, which is what
    /// lets a rounded <c>Border</c> define an anti-aliased silhouette and lets the panel be
    /// genuinely translucent the way macOS's material is.
    ///
    /// Must be called after the window has content (the compositor is resolved from the
    /// content's element visual).
    /// </remarks>
    public static bool MakeWindowSurfaceTransparent(Window window)
    {
        if (window.Content is null)
        {
            TransparencyDiagnostic = "no content";
            return false;
        }

        var compositor = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview
            .GetElementVisual(window.Content).Compositor;
        var transparent = compositor.CreateColorBrush(Windows.UI.Color.FromArgb(0, 0, 0, 0));

        return SetSystemBackdropBrush(window, transparent, out var reason)
            ? Ok()
            : Fail(reason);

        bool Ok() { TransparencyDiagnostic = "ok"; return true; }
        bool Fail(string why) { TransparencyDiagnostic = why; return false; }
    }

    /// <summary>
    /// Install a composition brush as a window's system backdrop, through the WinRT ABI.
    /// </summary>
    /// <remarks>
    /// <para>
    /// This should be a one-line property assignment. It cannot be, because this SDK's
    /// projection declares <c>ICompositionSupportsSystemBackdrop.SystemBackdrop</c> as a
    /// <c>Windows.UI.Composition.CompositionBrush</c> — a leftover from when WinUI 3 used the
    /// system compositor — while every brush the runtime actually accepts is a
    /// <c>Microsoft.UI.Composition</c> one. The two managed types are unrelated, so the typed
    /// assignment will not compile, <c>.As&lt;&gt;()</c> QIs for an interface the object does
    /// not implement, and reflection binds to <c>Window.SystemBackdrop</c> (an entirely
    /// different XAML property) instead.
    /// </para>
    /// <para>
    /// At the ABI level there is no mismatch: the slot takes an <c>IInspectable*</c>. Calling
    /// it directly is therefore both correct and the only route. Vtable layout is the WinRT
    /// standard — six <c>IInspectable</c> slots, then the property's getter and setter.
    /// </para>
    /// </remarks>
    private static unsafe bool SetSystemBackdropBrush(
        Window window, Microsoft.UI.Composition.CompositionBrush brush, out string reason)
    {
        const int IInspectableSlots = 6;
        const int PutSystemBackdropSlot = IInspectableSlots + 1; // after get_SystemBackdrop

        try
        {
            if (window is not WinRT.IWinRTObject windowObject ||
                brush is not WinRT.IWinRTObject brushObject)
            {
                reason = "not projected WinRT objects";
                return false;
            }

            var iid = WinRT.GuidGenerator.GetIID(
                typeof(Microsoft.UI.Composition.ICompositionSupportsSystemBackdrop));

            using var backdropTarget = windowObject.NativeObject.As(iid);

            var vtable = *(void***)backdropTarget.ThisPtr;
            var putSystemBackdrop =
                (delegate* unmanaged[Stdcall]<IntPtr, IntPtr, int>)vtable[PutSystemBackdropSlot];

            int hr = putSystemBackdrop(backdropTarget.ThisPtr, brushObject.NativeObject.ThisPtr);
            if (hr < 0)
            {
                reason = $"put_SystemBackdrop hr=0x{hr:X8}";
                return false;
            }

            reason = "ok";
            return true;
        }
        catch (Exception ex)
        {
            reason = ex.GetType().Name + ": " + ex.Message;
            return false;
        }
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

    /// <summary>Result of the last <see cref="MakeWindowSurfaceTransparent"/> attempt.</summary>
    public static string TransparencyDiagnostic { get; private set; } = "not attempted";

    /// <summary>Result of the last <see cref="ApplyShapedAcrylicBackdrop"/> attempt.</summary>
    public static string BackdropDiagnostic { get; private set; } = "not attempted";

    // ── Shaped acrylic (macOS .thinMaterial on a rounded panel) ───────────────

    /// <summary>
    /// Bridge a WinAppSDK composition brush across to the type
    /// <c>ICompositionSupportsSystemBackdrop.SystemBackdrop</c> is declared as.
    /// </summary>
    /// <remarks>
    /// The WinAppSDK projection declares that property as
    /// <c>Windows.UI.Composition.CompositionBrush</c> even though the interface itself lives in
    /// <c>Microsoft.UI.Composition</c> and the only brushes it ever holds are WinAppSDK ones.
    /// Both managed types wrap the same underlying WinRT object, so re-projecting through
    /// <c>IWinRTObject</c> is the supported way across; nothing is copied or converted.
    /// </remarks>
    private static Windows.UI.Composition.CompositionBrush AsSystemBackdropBrush(
        Microsoft.UI.Composition.CompositionBrush brush)
        => WinRT.CastExtensions.As<Windows.UI.Composition.CompositionBrush>(brush);

    /// <summary>Inverse of <see cref="AsSystemBackdropBrush"/>.</summary>
    private static Microsoft.UI.Composition.CompositionBrush FromSystemBackdropBrush(
        Windows.UI.Composition.CompositionBrush brush)
        => WinRT.CastExtensions.As<Microsoft.UI.Composition.CompositionBrush>(brush);

    private sealed class ShapedBackdrop
    {
        public required DesktopAcrylicController Controller;
        public required SystemBackdropConfiguration Config;
        public required CompositionRoundedRectangleGeometry Geometry;
        public required CompositionVisualSurface Surface;
        public required ShapeVisual ShapeRoot;
    }

    private static readonly Dictionary<IntPtr, ShapedBackdrop> _shapedBackdrops = new();

    /// <summary>
    /// Give a window real desktop acrylic that is confined to an anti-aliased rounded
    /// rectangle, instead of filling the whole window rect.
    /// </summary>
    /// <remarks>
    /// <para>
    /// <see cref="DesktopAcrylicController"/> is the only API that blurs what is genuinely
    /// behind the window, but it paints the entire HWND rectangle. That rectangle is what
    /// forced the old design to clip the window with <c>SetWindowRgn</c>, whose one-bit
    /// stencil is what made the corners look like a staircase.
    /// </para>
    /// <para>
    /// The controller publishes its brush through <c>ICompositionSupportsSystemBackdrop</c>.
    /// Taking that brush back and re-assigning it wrapped in a <see cref="CompositionMaskBrush"/>
    /// whose mask is a rounded-rectangle <see cref="ShapeVisual"/> keeps the real blur while
    /// letting the compositor anti-alias its edge — so the shape is smooth at any radius, and
    /// no window region is needed at all.
    /// </para>
    /// <para>
    /// Call <see cref="UpdateShapedBackdrop"/> whenever the window resizes or changes radius.
    /// Returns false when acrylic is unavailable (unsupported hardware, transparency disabled
    /// in Windows settings), so the caller can raise its own tint instead.
    /// </para>
    /// </remarks>
    public static bool ApplyShapedAcrylicBackdrop(Window window, double cornerRadius, bool isDark)
    {
        if (!DesktopAcrylicController.IsSupported()) return false;
        if (window.Content is null) return false;

        var hwnd = WindowNative.GetWindowHandle(window);
        DisposeShapedBackdrop(hwnd);

        try
        {
            var compositor = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview
                .GetElementVisual(window.Content).Compositor;
            var target = WinRT.CastExtensions.As<Microsoft.UI.Composition.ICompositionSupportsSystemBackdrop>(window);

            var controller = new DesktopAcrylicController();
            ConfigureAcrylicTint(controller, isDark);

            var config = new SystemBackdropConfiguration
            {
                IsInputActive = true,
                Theme = isDark ? SystemBackdropTheme.Dark : SystemBackdropTheme.Light,
            };
            controller.SetSystemBackdropConfiguration(config);
            controller.AddSystemBackdropTarget(target);

            // The controller has now installed its brush; borrow it as the mask source.
            var installed = target.SystemBackdrop;
            var acrylicBrush = installed is null ? null : FromSystemBackdropBrush(installed);
            if (acrylicBrush is null)
            {
                // Nothing to shape — leave the controller in place rather than losing the
                // blur entirely; the corners fall back to whatever the window shape is.
                _shapedBackdrops[hwnd] = new ShapedBackdrop
                {
                    Controller = controller,
                    Config = config,
                    Geometry = compositor.CreateRoundedRectangleGeometry(),
                    Surface = compositor.CreateVisualSurface(),
                    ShapeRoot = compositor.CreateShapeVisual(),
                };
                return true;
            }

            // White-filled rounded rectangle → the alpha channel of the mask.
            var geometry = compositor.CreateRoundedRectangleGeometry();
            var shape = compositor.CreateSpriteShape(geometry);
            shape.FillBrush = compositor.CreateColorBrush(Windows.UI.Color.FromArgb(255, 255, 255, 255));

            var shapeRoot = compositor.CreateShapeVisual();
            shapeRoot.Shapes.Add(shape);

            var surface = compositor.CreateVisualSurface();
            surface.SourceVisual = shapeRoot;

            var maskBrush = compositor.CreateMaskBrush();
            maskBrush.Source = acrylicBrush;
            maskBrush.Mask = compositor.CreateSurfaceBrush(surface);

            target.SystemBackdrop = AsSystemBackdropBrush(maskBrush);

            _shapedBackdrops[hwnd] = new ShapedBackdrop
            {
                Controller = controller,
                Config = config,
                Geometry = geometry,
                Surface = surface,
                ShapeRoot = shapeRoot,
            };

            UpdateShapedBackdrop(window, cornerRadius);
            BackdropDiagnostic = "shaped";
            return true;
        }
        catch (Exception ex)
        {
            BackdropDiagnostic = ex.GetType().Name + ": " + ex.Message;
            DisposeShapedBackdrop(hwnd);
            return false;
        }
    }

    /// <summary>
    /// Resize the shaped backdrop's mask to the window's current client size and radius.
    /// </summary>
    public static void UpdateShapedBackdrop(Window window, double cornerRadius)
    {
        try
        {
            var hwnd = WindowNative.GetWindowHandle(window);
            if (!_shapedBackdrops.TryGetValue(hwnd, out var backdrop)) return;
            if (window.Content is not FrameworkElement root) return;

            var width = (float)Math.Max(0, root.ActualWidth);
            var height = (float)Math.Max(0, root.ActualHeight);
            if (width <= 0 || height <= 0) return;

            var size = new System.Numerics.Vector2(width, height);
            backdrop.ShapeRoot.Size = size;
            backdrop.Geometry.Size = size;
            backdrop.Surface.SourceSize = size;

            var maxRadius = Math.Min(width, height) / 2f;
            var radius = (float)Math.Clamp(cornerRadius, 0, maxRadius);
            backdrop.Geometry.CornerRadius = new System.Numerics.Vector2(radius, radius);
        }
        catch { /* non-critical */ }
    }

    /// <summary>True when this window currently has a real acrylic blur behind it.</summary>
    public static bool HasShapedBackdrop(Window window)
    {
        try { return _shapedBackdrops.ContainsKey(WindowNative.GetWindowHandle(window)); }
        catch { return false; }
    }

    public static void DisposeShapedBackdrop(Window window)
    {
        try { DisposeShapedBackdrop(WindowNative.GetWindowHandle(window)); } catch { /* gone */ }
    }

    private static void DisposeShapedBackdrop(IntPtr hwnd)
    {
        if (!_shapedBackdrops.TryGetValue(hwnd, out var backdrop)) return;
        try { backdrop.Controller.Dispose(); } catch { /* best-effort */ }
        try { backdrop.Surface.Dispose(); } catch { /* best-effort */ }
        try { backdrop.ShapeRoot.Dispose(); } catch { /* best-effort */ }
        try { backdrop.Geometry.Dispose(); } catch { /* best-effort */ }
        _shapedBackdrops.Remove(hwnd);
    }

    /// <summary>
    /// macOS layers <c>.thinMaterial</c> under black@0.34 (dark) / white@0.24 (light). The
    /// acrylic carries the blur; the XAML scrim above it carries the tint, so this stays
    /// deliberately light — double-tinting is what made the Windows panel read as opaque.
    /// </summary>
    private static void ConfigureAcrylicTint(DesktopAcrylicController controller, bool isDark)
    {
        // Deliberately light on both counts. The XAML scrim above this adds macOS's black@0.34 /
        // white@0.24, and stacking a heavy acrylic tint under a heavy scrim is what collapsed
        // the panel into an opaque plate with no desktop visible through it.
        if (isDark)
        {
            controller.TintColor = Windows.UI.Color.FromArgb(255, 24, 24, 28);
            controller.TintOpacity = 0.15f;
            controller.LuminosityOpacity = 0.42f;
            controller.FallbackColor = Windows.UI.Color.FromArgb(205, 24, 26, 32);
        }
        else
        {
            controller.TintColor = Windows.UI.Color.FromArgb(255, 250, 250, 253);
            controller.TintOpacity = 0.12f;
            controller.LuminosityOpacity = 0.45f;
            controller.FallbackColor = Windows.UI.Color.FromArgb(205, 245, 247, 251);
        }
    }

    /// <summary>Re-tint an existing shaped backdrop when the app theme flips.</summary>
    public static void UpdateShapedBackdropTheme(bool isDark)
    {
        foreach (var backdrop in _shapedBackdrops.Values)
        {
            try
            {
                backdrop.Config.Theme = isDark ? SystemBackdropTheme.Dark : SystemBackdropTheme.Light;
                ConfigureAcrylicTint(backdrop.Controller, isDark);
            }
            catch { /* non-critical */ }
        }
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
