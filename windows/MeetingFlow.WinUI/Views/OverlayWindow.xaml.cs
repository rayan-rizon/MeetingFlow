using System;
using System.ComponentModel;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
using Windows.Graphics;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

/// <summary>
/// Code-behind for the WinUI 3 OverlayWindow.
/// Manages window lifecycle, always-on-top, stealth mode, orb animations,
/// resize handle, and composition effects. Full macOS UnifiedView parity.
/// </summary>
public sealed partial class OverlayWindow : Window
{
    private const int CompactBarWidth = 890;
    // The full control bar deliberately has a wider fixed layout, while the
    // expanded transcript/report surface follows macOS's 540 pt minimum.
    private const int MinExpandedWidth = 540;
    private const int MinimizedBarWidth = 74;
    private const int CompactBarHeight = 44;
    private const int MinimizedBarHeight = 32;
    // macOS OverlayWindowLayout.minHeight = 240; keep the expanded shell at the
    // same compact floor so the Windows card does not feel vertically heavier.
    private const int MinExpandedHeight = 240;
    private const int MinReportHeight = (int)ReportWindowLayout.PreferredHeight;

    // ── Canonical corner radii (single source of truth) ──
    // These MUST stay ≤ half the corresponding bar height, otherwise the GDI
    // window region (CreateRoundRectRgn) degenerates and clips the top/bottom
    // edge, exposing the bare black HWND surface as a "black border". The XAML
    // CornerRadius and the GDI region radius are always driven from these values
    // so the visible pill shape and the physical clip stay pixel-aligned.
    //   Compact bar  = 44px tall → 22 max
    //   Minimized    = 32px tall → 16 max
    //   Expanded     = tall card → 22 (matches macOS large container)
    private const int CompactBarRadius = 22;
    private const int MinimizedBarRadius = 16;
    private const int ExpandedRadius = 12;

    /// <summary>The corner radius that matches the current bar state.</summary>
    private int CurrentCornerRadius =>
        ViewModel.IsExpanded ? ExpandedRadius
        : ViewModel.IsBarMinimized ? MinimizedBarRadius
        : CompactBarRadius;

    public OverlayViewModel ViewModel { get; }

    // Screen-capture pipeline VM (capture → analyze → solve) mirrored into the code panel.
    private readonly ScreenCaptureViewModel _screenCapture;

    // Resize state
    private bool _isResizing;
    private Point _resizeStartPointer;
    private Windows.Graphics.SizeInt32 _resizeStartSize;

    // Manual drag state. Native caption dragging is disabled so the window can be borderless.
    private bool _isDraggingWindow;
    private PointInt32 _lastDragCursor;

    // Composition for orb animations
    private Compositor? _compositor;

    // ── Height animation (macOS spring(0.4, 0.8) parity) ──
    // We animate the WINDOW height ourselves because SetWindowPos is instant.
    // Without this, expanding the overlay snaps the window to its target height
    // in a single frame while the content slides in over 280ms — that mismatch
    // is what reads as "the overlay is growing" to the user.
    private DispatcherTimer? _heightAnimTimer;
    private DispatcherTimer? _teleprompterTimer;
    private double _heightAnimStart;
    private double _heightAnimTarget;
    private int _heightAnimWidth;
    private System.Diagnostics.Stopwatch? _heightAnimClock;
    private TimeSpan _heightAnimDuration;
    private Action? _heightAnimCompleted;
    private bool _isAnimatingHeight;
    private bool _isMeetingButtonHovered;
    private WindowGeometry? _frameBeforeReport;
    private WindowGeometry? _reportTargetFrame;
    private bool _wasExpandedBeforeReport;
    private bool _isReportPresentationActive;

    // Orb colors per state
    private static readonly Color OrbIdle = Color.FromArgb(255, 160, 160, 160);
    private static readonly Color OrbListening = Color.FromArgb(255, 16, 185, 129);  // macOS #10B981
    private static readonly Color OrbProcessing = Color.FromArgb(255, 246, 165, 13);  // macOS orange processing
    private static readonly Color OrbOffline = Color.FromArgb(255, 166, 158, 148);
    private static readonly Color OrbError = Color.FromArgb(255, 255, 95, 86);

    public OverlayWindow()
    {
        ViewModel = new OverlayViewModel();
        this.InitializeComponent();
        RootGrid.DataContext = ViewModel;

        Title = "Meeting Flow";

        // ── Extend content into title bar so window is fully custom ──
        ExtendsContentIntoTitleBar = true;

        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(this);
        var windowId = Microsoft.UI.Win32Interop.GetWindowIdFromWindow(hwnd);
        var appWindow = AppWindow.GetFromWindowId(windowId);

        // ── Hide min/max buttons; keep close (required for app cleanup) ──
        if (appWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.IsMinimizable = false;
            presenter.IsMaximizable = false;
            presenter.SetBorderAndTitleBar(false, false);
            // Manual pointer dragging replaces native caption dragging.
        }

        // ── Collapse title bar to 0px so content fills the full window with no chrome ──
        appWindow.TitleBar.ExtendsContentIntoTitleBar = true;
        appWindow.TitleBar.PreferredHeightOption = TitleBarHeightOption.Collapsed;

        // ── Make all title-bar button colors transparent so they're invisible ──
        appWindow.TitleBar.ButtonBackgroundColor          = Colors.Transparent;
        appWindow.TitleBar.ButtonForegroundColor          = Colors.Transparent;
        appWindow.TitleBar.ButtonHoverBackgroundColor     = Colors.Transparent;
        appWindow.TitleBar.ButtonHoverForegroundColor     = Colors.Transparent;
        appWindow.TitleBar.ButtonPressedBackgroundColor   = Colors.Transparent;
        appWindow.TitleBar.ButtonPressedForegroundColor   = Colors.Transparent;
        appWindow.TitleBar.ButtonInactiveBackgroundColor  = Colors.Transparent;
        appWindow.TitleBar.ButtonInactiveForegroundColor  = Colors.Transparent;

        // ── Apply DWM rounded corners + dark title bar ──
        WindowHelper.ApplyModernWindowStyle(this, isTransient: true);

        // ── Non-activating tool window (macOS NSPanel parity) ──
        WindowHelper.SetToolWindow(this);

        // ── Always on top (macOS .floating window level) ──
        WindowHelper.SetTopmost(this, true);

        // ── Strip ALL window chrome (macOS NSPanel.borderless parity) ──
        // OverlappedPresenter.SetBorderAndTitleBar leaves a 1–2 px DWM rectangle
        // around the rounded XAML pill. Converting the HWND to WS_POPUP removes
        // every pixel of OS chrome so SetWindowRgn cleanly defines the shape.
        WindowHelper.MakeBorderlessPopup(this);

        // ── Start compact: ControlBar only (~56px), minimum width 540 ──
        var savedWidth = Math.Max(CompactBarWidth, Math.Min(1200, (int)AppPreferences.Shared.OverlayWidth));
        var savedHeight = Math.Max(MinExpandedHeight, Math.Min(1000, (int)AppPreferences.Shared.OverlayHeight));
        if (ViewModel.IsBarMinimized && !ViewModel.IsExpanded)
            SetLogicalWindowSize(MinimizedBarWidth, MinimizedBarHeight);
        else if (ViewModel.IsExpanded)
            SetLogicalWindowSize(savedWidth, savedHeight);
        else
            SetLogicalWindowSize(CompactBarWidth, CompactBarHeight);

        // OverlayContentBorder visibility is code-driven (see OnExpansionChanged).
        OverlayContentBorder.Visibility = ViewModel.IsExpanded && !ViewModel.ShowMeetingReport
            ? Visibility.Visible
            : Visibility.Collapsed;

        // Position at top-center of the primary display (macOS:
        //   xPos = screenFrame.origin.x + (screenFrame.width - width) / 2
        //   yPos = screenFrame.maxY - height - 20
        // — the WinUI Y-axis is top-down so we just offset 20pt from the top).
        PositionWindowAtTopCenter();

        // ── Stealth mode ──
        if (AppPreferences.Shared.StealthMode)
            WindowStealthManager.Apply(this, true);

        // ── Theme ──
        ThemeManager.Initialize(this);
        ApplyAdaptiveThemeResources();

        // ── Persist size changes; enforce minimum window size ──
        this.SizeChanged += OnSizeChanged;

        // ── ViewModel bindings ──
        ViewModel.ExpansionChanged += OnExpansionChanged;
        ViewModel.PropertyChanged += OnViewModelPropertyChanged;

        // ── Screen-capture → code panel wiring (macOS CodePanelView parity) ──
        // ScreenCaptureViewModel runs the capture→analyze→solve pipeline; mirror its
        // results into the overlay's CodePanelView and toggle ShowCodePanel.
        _screenCapture = ScreenCaptureViewModel.Shared;
        _screenCapture.PropertyChanged += OnScreenCapturePropertyChanged;
        _screenCapture.TargetSelectionRequested += ShowCaptureTargetPicker;

        // ── Get compositor for animations ──
        _compositor = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(MainContainer).Compositor;

        // ── Resize handle cursor feedback ──
        ResizeHandle.PointerEntered += (_, _) => ResizeHandle.Opacity = 1.0;
        ResizeHandle.PointerExited += (_, _) => ResizeHandle.Opacity = 0.6;
        ResizeHandle.Opacity = 0.6;

        // ── Register control bar as non-client draggable caption region ──
        // This uses InputNonClientPointerSource (WinAppSDK 1.3+) which is more
        // reliable than WM_NCLBUTTONDOWN especially with extended title bar.
        MainContainer.Loaded += (_, _) => RefreshDragRegion();
        this.SizeChanged += (_, _) => RefreshDragRegion();
        ControlBarDragArea.PointerPressed += ControlBarDragArea_PointerPressed;
        ControlBarDragArea.PointerMoved += ControlBarDragArea_PointerMoved;
        ControlBarDragArea.PointerReleased += ControlBarDragArea_PointerReleased;
        ControlBarDragArea.PointerCanceled += ControlBarDragArea_PointerCanceled;
        ControlBarDragArea.PointerCaptureLost += ControlBarDragArea_PointerCaptureLost;

        // ── Wire bar minimize handler ──
        ViewModel.BarMinimizedChanged += OnBarMinimizedChanged;

        // ── Apply initial overlay opacity from preferences and listen for changes ──
        ApplyOverlayOpacity(AppPreferences.Shared.OverlayOpacity);
        AppPreferences.Shared.PropertyChanged += OnPreferencesChanged;
        UpdateTeleprompterTimer();

        // ── Wire hover animations (macOS scaleEffect + spring parity) ──
        WireHoverAnimations();

        // ── Wire report panel dismiss (macOS MeetingReportView parity) ──
        if (ReportPanel is not null)
        {
            ReportPanel.Dismissed += (_, _) => ViewModel.DismissReport();
            ReportPanel.WindowHandle = hwnd;
        }

        UpdateOrbVisuals();

        // ── Set initial pill shape, no border ──
        // Radius is derived from CurrentCornerRadius so the XAML CornerRadius and
        // code-behind region stay in sync from frame one.
        MainContainer.Loaded += (_, _) => UpdateContainerShape(
            cornerRadius: CurrentCornerRadius,
            showBorder: ViewModel.IsExpanded);
    }

    private void PositionWindowAtTopCenter()
    {
        try
        {
            var appWindow = GetAppWindow();
            if (appWindow is null) return;

            var displayArea = Microsoft.UI.Windowing.DisplayArea.Primary;
            var workArea = displayArea.WorkArea;
            var size = appWindow.Size;
            var topMarginPhysical = (int)Math.Round(20 * RasterizationScale);

            int x = workArea.X + (workArea.Width - size.Width) / 2;
            int y = workArea.Y + topMarginPhysical;
            appWindow.Move(new PointInt32(x, y));
        }
        catch { /* Non-critical positioning */ }
    }

    // ── Drag Region (caption area for the control bar) ───────

    private AppWindow? GetAppWindow()
    {
        try
        {
            var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(this);
            var id = Microsoft.UI.Win32Interop.GetWindowIdFromWindow(hwnd);
            return AppWindow.GetFromWindowId(id);
        }
        catch { return null; }
    }

    /// <summary>
    /// Register the control bar area as the non-client caption drag region.
    /// macOS: isMovableByWindowBackground = true on the NSPanel.
    /// WinUI 3 equivalent: InputNonClientPointerSource.SetRegionRects (WinAppSDK 1.3+).
    /// The bar height is 48px (expanded) or 36px (minimized). Interactive controls
    /// within the region still receive their own pointer events normally.
    /// </summary>
    private void RefreshDragRegion()
    {
        try
        {
            var appWindow = GetAppWindow();
            if (appWindow is null) return;

            var source = InputNonClientPointerSource.GetForWindowId(appWindow.Id);
            source.SetRegionRects(NonClientRegionKind.Caption, Array.Empty<RectInt32>());
        }
        catch { /* Non-critical; fall back to no drag */ }
    }

    private void ControlBarDragArea_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        if (e.Handled || IsInteractiveElement(e.OriginalSource as DependencyObject))
            return;

        var point = e.GetCurrentPoint(ControlBarDragArea);
        if (!point.Properties.IsLeftButtonPressed)
            return;

        _isDraggingWindow = true;
        _lastDragCursor = WindowHelper.GetCursorPosition();
        ControlBarDragArea.CapturePointer(e.Pointer);
        e.Handled = true;
    }

    private void ControlBarDragArea_PointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (!_isDraggingWindow)
            return;

        var point = e.GetCurrentPoint(ControlBarDragArea);
        if (!point.Properties.IsLeftButtonPressed)
        {
            EndWindowDrag(e.Pointer);
            return;
        }

        var cursor = WindowHelper.GetCursorPosition();
        var dx = cursor.X - _lastDragCursor.X;
        var dy = cursor.Y - _lastDragCursor.Y;
        if (dx != 0 || dy != 0)
        {
            WindowHelper.MoveWindowBy(this, dx, dy);
            _lastDragCursor = cursor;
        }

        e.Handled = true;
    }

    private void ControlBarDragArea_PointerReleased(object sender, PointerRoutedEventArgs e)
    {
        EndWindowDrag(e.Pointer);
        e.Handled = true;
    }

    private void ControlBarDragArea_PointerCanceled(object sender, PointerRoutedEventArgs e) =>
        EndWindowDrag(e.Pointer);

    private void ControlBarDragArea_PointerCaptureLost(object sender, PointerRoutedEventArgs e) =>
        _isDraggingWindow = false;

    private void EndWindowDrag(Pointer pointer)
    {
        if (!_isDraggingWindow)
            return;

        _isDraggingWindow = false;
        ControlBarDragArea.ReleasePointerCapture(pointer);
    }

    private static bool IsInteractiveElement(DependencyObject? source)
    {
        while (source is not null)
        {
            if (source is ButtonBase or ToggleSwitch or TextBox or ComboBox or ListBoxItem or Slider or FlyoutPresenter)
                return true;

            source = VisualTreeHelper.GetParent(source);
        }

        return false;
    }

    // ── Size Persistence ──────────────────────────────────────

    /// <summary>x:Bind helper — returns Collapsed when value is true, Visible when false.</summary>
    public Visibility InverseVisibility(bool value) =>
        value ? Visibility.Collapsed : Visibility.Visible;

    private void OnSizeChanged(object sender, WindowSizeChangedEventArgs args)
    {
        // Enforce minimum window size (macOS min 540×250 for overlay, 160×36 for minimized pill).
        // While the expand/collapse height animation is running we deliberately drive the
        // window between the bar height (56) and the expanded height — the floor must
        // follow the same logic or we'd clamp the animation back up to MinExpandedHeight.
        int minW = ViewModel.IsBarMinimized
            ? MinimizedBarWidth
            : ViewModel.IsExpanded ? MinExpandedWidth : CompactBarWidth;
        int minH;
        if (ViewModel.IsBarMinimized)
            minH = MinimizedBarHeight;
        else if (_isAnimatingHeight)
            minH = CompactBarHeight; // allow animation to descend to the bar height
        else
            minH = ViewModel.IsExpanded ? MinExpandedHeight : CompactBarHeight;

        var effectiveWidth = AppWindow.Size.Width / RasterizationScale;
        var effectiveHeight = AppWindow.Size.Height / RasterizationScale;
        bool tooSmall = effectiveWidth < minW || effectiveHeight < minH;
        if (tooSmall)
        {
            SetLogicalWindowSize(
                Math.Max(minW, (int)Math.Round(effectiveWidth)),
                Math.Max(minH, (int)Math.Round(effectiveHeight)));
            return; // Exit early; SizeChanged will fire again with correct size
        }

        // Persist only user-driven sizes. Skip while:
        //   • the resize handle is being dragged (handled at release),
        //   • the expand/collapse animation is driving the height, or
        //   • the bar is in compact mode (height=56 must NOT overwrite the user's
        //     last expanded height — that's the macOS @AppStorage("overlayHeight") rule).
        if (!_isResizing && !_isAnimatingHeight && !_isReportPresentationActive)
        {
            // Only persist width when expanded — compact bar is always CompactBarWidth
            if (ViewModel.IsExpanded && !ViewModel.IsBarMinimized)
                AppPreferences.Shared.OverlayWidth = effectiveWidth;
            if (ViewModel.IsExpanded && !ViewModel.IsBarMinimized && effectiveHeight >= MinExpandedHeight)
                AppPreferences.Shared.OverlayHeight = effectiveHeight;
        }

        ApplyWindowRegion();
    }

    private void OnBarMinimizedChanged(bool minimized)
    {
        // macOS: minimized pill ~200px wide × 36px tall, expanded uses saved width
        if (ViewModel.IsExpanded)
        {
            UpdateContainerShape(cornerRadius: ExpandedRadius, showBorder: true);
            RefreshDragRegion();
            return;
        }

        // Cancel any in-flight height animation — minimize/restore takes priority
        // over a still-running expand/collapse tween. Without this, the ticker
        // would keep driving the height back to CompactBarHeight (56) and even
        // re-stamp the saved width over our 200×36 pill.
        StopHeightAnimation();

        if (minimized)
        {
            UpdateContainerShape(cornerRadius: MinimizedBarRadius, showBorder: false);
            SetLogicalWindowSize(MinimizedBarWidth, MinimizedBarHeight);
        }
        else
        {
            // Compact bar always restores to CompactBarWidth; only expanded overlay uses saved OverlayWidth
            var w = ViewModel.IsExpanded
                ? Math.Max(CompactBarWidth, Math.Min(1200, (int)AppPreferences.Shared.OverlayWidth))
                : CompactBarWidth;
            var barH = ViewModel.IsExpanded
                ? Math.Max(MinExpandedHeight, Math.Min(1000, (int)AppPreferences.Shared.OverlayHeight))
                : CompactBarHeight;
            UpdateContainerShape(
                cornerRadius: ViewModel.IsExpanded ? ExpandedRadius : CompactBarRadius,
                showBorder: ViewModel.IsExpanded);
            SetLogicalWindowSize(w, barH);
        }

        // Quick fade-in for newly visible bar state; refresh caption drag region
        RefreshDragRegion();
        try
        {
            if (_compositor is null) return;
            var target = minimized ? (Microsoft.UI.Xaml.UIElement)MinimizedBar : ExpandedBar;
            if (target is null) return;
            AnimationHelper.FadeIn(target, TimeSpan.FromMilliseconds(150));
        }
        catch { }
    }

    private void OnExpansionChanged(bool expanded)
    {
        // macOS UnifiedView shows/hides OverlayView with .transition(.move(edge: .top)
        // .combined(with: .opacity)) inside an animated VStack. The window grows because
        // the SwiftUI content does — bar height (56) → bar + overlay.
        //
        // WinUI 3 has no equivalent layout-driven window resize, so we explicitly:
        //   1. Drive the OverlayContentBorder's visibility (no x:Bind — we own it).
        //   2. Animate the window height with a cubic-ease-out timer (~280 ms).
        //   3. Run a Composition slide+fade on the content in parallel.
        // The two animations share the same easing so the bar never appears to
        // "jump" away from the overlay.
        UpdateContainerShape(cornerRadius: expanded ? ExpandedRadius : CompactBarRadius, showBorder: expanded);

        if (expanded)
        {
            // Expanding: grow to saved overlay width (user may have resized previously)
            var expandW = ViewModel.ShowMeetingReport && _reportTargetFrame is { } reportFrame
                ? (int)Math.Round(reportFrame.Width)
                : Math.Max(CompactBarWidth, Math.Min(1200, (int)AppPreferences.Shared.OverlayWidth));
            var currentW = (int)Math.Round(AppWindow.Size.Width / RasterizationScale);
            if (currentW != expandW)
            {
                var currentH = (int)Math.Round(AppWindow.Size.Height / RasterizationScale);
                SetLogicalWindowSize(expandW, currentH);
            }
            UpdateContentMode(animate: true);
            var savedHeight = Math.Max(MinExpandedHeight, Math.Min(1000, (int)AppPreferences.Shared.OverlayHeight));
            var targetH = ViewModel.ShowMeetingReport
                ? CurrentReportTargetHeight(savedHeight)
                : savedHeight;
            if (!ViewModel.ShowMeetingReport)
                AnimateContentTransition(true);
            AnimateWindowHeight(targetH, TimeSpan.FromMilliseconds(320));
        }
        else
        {
            // Collapsing: snap width back to compact pill width (680px)
            var currentW2 = (int)Math.Round(AppWindow.Size.Width / RasterizationScale);
            if (currentW2 != CompactBarWidth)
            {
                var currentH2 = (int)Math.Round(AppWindow.Size.Height / RasterizationScale);
                SetLogicalWindowSize(CompactBarWidth, currentH2);
            }
            AnimateContentTransition(false);
            AnimateWindowHeight(CompactBarHeight, TimeSpan.FromMilliseconds(260),
                onCompleted: () => OverlayContentBorder.Visibility = Visibility.Collapsed);
        }
    }

    /// <summary>
    /// Updates container corner radius and border to match macOS UnifiedView dynamic styling.
    /// Pill bar (collapsed): 28pt. Expanded overlay: 22pt. Minimized mini-pill: 18pt.
    /// DWM is set to DWMWCP_DONOTROUND so these XAML radii are never clipped by the OS.
    /// Border: only visible when transcript is open (dark specular gradient).
    /// </summary>
    private void UpdateContainerShape(int cornerRadius, bool showBorder)
    {
        try
        {
            // Apply the correct radius — callers pass 28 (pill), 22 (expanded), 18 (mini-pill)
            var cr = new CornerRadius(cornerRadius);
            MainContainer.CornerRadius = cr;
            InnerContainer.CornerRadius = cr;

            MainContainer.BorderThickness = new Thickness(0);
            MainContainer.BorderBrush = null;

            if (ViewModel.IsExpanded)
                WindowHelper.UseAntialiasedDwmCorners(this);
            else
                ApplyWindowRegion(cornerRadius);
        }
        catch { }
    }

    private void ApplyWindowRegion(int? cornerRadius = null)
    {
        try
        {
            if (ViewModel.IsExpanded)
            {
                WindowHelper.UseAntialiasedDwmCorners(this);
                return;
            }

            var size = AppWindow.Size;
            var logicalRadius = cornerRadius ?? CurrentCornerRadius;
            var physicalRadius = ToPhysicalPixels(logicalRadius);
            WindowHelper.UseCustomWindowRegion(this);
            WindowHelper.SetRoundedWindowRegion(this, size.Width, size.Height, physicalRadius);
        }
        catch { }
    }

    private double RasterizationScale =>
        Content?.XamlRoot?.RasterizationScale ?? WindowHelper.GetRasterizationScale(this);

    private int ToPhysicalPixels(double effectivePixels) =>
        Math.Max(1, (int)Math.Round(effectivePixels * RasterizationScale));

    private void SetLogicalWindowSize(int width, int height)
    {
        var pw = ToPhysicalPixels(width);
        var ph = ToPhysicalPixels(height);
        WindowHelper.SetWindowSize(this, pw, ph);

        // CRITICAL: use the size we just set, NOT AppWindow.Size — the latter is
        // stale until WM_SIZE pumps. Reading AppWindow.Size here was causing the
        // SetWindowRgn to clip to the OLD bounds, so a 720-wide rectangle stayed
        // behind the new 200-wide minimized pill (image 2 of the bug report).
        if (ViewModel.IsExpanded)
        {
            WindowHelper.UseAntialiasedDwmCorners(this);
        }
        else
        {
            var physicalRadius = ToPhysicalPixels(CurrentCornerRadius);
            WindowHelper.UseCustomWindowRegion(this);
            WindowHelper.SetRoundedWindowRegion(this, pw, ph, physicalRadius);
        }
    }

    private void AnimateContentTransition(bool expanded)
    {
        // Animate via XAML Opacity (NOT Composition Visual). Composition Visual.Opacity
        // had a stale-resting-value bug where the animation would "release" and the
        // visual stayed at 0 if `visual.Opacity = 0f` was the last explicit set.
        // XAML Opacity is reliable and behaves identically to macOS .opacity transition.
        try
        {
            if (OverlayContentBorder is null) return;

            if (expanded)
            {
                // Force visible. Brief XAML opacity tween (the window-height animation
                // already provides the slide-in feel).
                OverlayContentBorder.Opacity = 1.0;
                var fade = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimation
                {
                    From = 0.0,
                    To = 1.0,
                    Duration = TimeSpan.FromMilliseconds(280),
                    EasingFunction = new Microsoft.UI.Xaml.Media.Animation.CubicEase
                    {
                        EasingMode = Microsoft.UI.Xaml.Media.Animation.EasingMode.EaseOut
                    }
                };
                Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(fade, OverlayContentBorder);
                Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(fade, "Opacity");
                var sb = new Microsoft.UI.Xaml.Media.Animation.Storyboard();
                sb.Children.Add(fade);
                sb.Begin();
            }
            else
            {
                var fade = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimation
                {
                    From = 1.0,
                    To = 0.0,
                    Duration = TimeSpan.FromMilliseconds(180),
                    EasingFunction = new Microsoft.UI.Xaml.Media.Animation.CubicEase
                    {
                        EasingMode = Microsoft.UI.Xaml.Media.Animation.EasingMode.EaseOut
                    }
                };
                Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(fade, OverlayContentBorder);
                Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(fade, "Opacity");
                var sb = new Microsoft.UI.Xaml.Media.Animation.Storyboard();
                sb.Children.Add(fade);
                sb.Begin();
            }
        }
        catch { /* Animation is non-critical */ }
    }

    // ── Window-height animation (macOS layout-driven resize parity) ──

    private void AnimateWindowHeight(int targetHeight, TimeSpan duration, Action? onCompleted = null)
    {
        // Stop any in-flight animation but DO NOT invoke its onCompleted — that callback
        // belongs to the previous direction (e.g. it would hide OverlayContentBorder when
        // the user starts an EXPAND mid-COLLAPSE, breaking the show/hide toggle).
        if (_heightAnimTimer is not null)
        {
            _heightAnimTimer.Stop();
            _heightAnimTimer.Tick -= HeightAnimTick;
            _heightAnimTimer = null;
        }
        _heightAnimClock = null;
        _heightAnimCompleted = null; // drop stale callback without invoking it
        _isAnimatingHeight = false;

        var currentHeight = AppWindow.Size.Height / RasterizationScale;
        if (Math.Abs(currentHeight - targetHeight) < 0.5)
        {
            onCompleted?.Invoke();
            return;
        }

        _heightAnimStart = currentHeight;
        _heightAnimTarget = targetHeight;
        // Snapshot the width at the START of the animation so concurrent resize
        // events (e.g. bar minimize firing mid-tween) can't be undone by a tick
        // that reads back a stale AppWindow.Size.Width.
        _heightAnimWidth = (int)Math.Round(AppWindow.Size.Width / RasterizationScale);
        _heightAnimDuration = duration;
        _heightAnimCompleted = onCompleted;
        _heightAnimClock = System.Diagnostics.Stopwatch.StartNew();
        _isAnimatingHeight = true;

        _heightAnimTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(16) };
        _heightAnimTimer.Tick += HeightAnimTick;
        _heightAnimTimer.Start();
    }

    private void HeightAnimTick(object? sender, object e)
    {
        if (_heightAnimClock is null) return;

        var t = Math.Min(1.0, _heightAnimClock.Elapsed.TotalMilliseconds / _heightAnimDuration.TotalMilliseconds);
        // Ease-out cubic — approximates the slope of macOS spring(0.4, 0.8).
        var eased = 1.0 - Math.Pow(1.0 - t, 3.0);
        var current = _heightAnimStart + (_heightAnimTarget - _heightAnimStart) * eased;
        SetLogicalWindowSize(_heightAnimWidth, (int)Math.Round(current));

        if (t >= 1.0)
        {
            StopHeightAnimation(invokeCompleted: true);
        }
    }

    private void StopHeightAnimation(bool invokeCompleted = false)
    {
        if (_heightAnimTimer is not null)
        {
            _heightAnimTimer.Stop();
            _heightAnimTimer.Tick -= HeightAnimTick;
            _heightAnimTimer = null;
        }
        _heightAnimClock = null;
        _isAnimatingHeight = false;
        var done = _heightAnimCompleted;
        _heightAnimCompleted = null;
        if (invokeCompleted)
            done?.Invoke();
    }

    private void FollowUpBorder_Loaded(object sender, RoutedEventArgs e)
    {
        // macOS: silence coach fades in with .transition(.opacity.combined(with: .move(edge: .bottom)))
        AnimationHelper.FadeIn(FollowUpBorder, TimeSpan.FromMilliseconds(400), slideUpPx: 8);
    }

    // ── Minimize / expand chevron hover (macOS ControlBarView.minimizeButton parity) ──
    // On hover the chevron flips direction (chevron.right → chevron.left) and brightens;
    // the circular hover fill comes from CircleHoverButtonStyle. Resting state is restored
    // on exit. Works for both the expand pill chevron and the collapse-bar chevron since
    // each button's content is a single FontIcon.
    private void Chevron_PointerEntered(object sender, PointerRoutedEventArgs e)
    {
        if (sender is Button { Content: FontIcon icon })
        {
            icon.Glyph = ((char)0xE76B).ToString(); // ChevronLeft
            icon.Foreground = (Brush)RootGrid.Resources["TextPrimary"];
        }
    }

    private void Chevron_PointerExited(object sender, PointerRoutedEventArgs e)
    {
        if (sender is Button { Content: FontIcon icon })
        {
            icon.Glyph = ((char)0xE76C).ToString(); // ChevronRight
            icon.Foreground = (Brush)RootGrid.Resources["TextDimmed"];
        }
    }

    // ── ViewModel Property Changes ────────────────────────────

    private void OnViewModelPropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        switch (e.PropertyName)
        {
            case nameof(OverlayViewModel.OrbState):
                UpdateOrbVisuals();
                break;
            case nameof(OverlayViewModel.ConfidenceScore):
                UpdateConfidenceCoachColor();
                break;
            case nameof(OverlayViewModel.ShowReasoningHints):
                if (ReasoningChevron is not null)
                    ReasoningChevron.RenderTransform = new Microsoft.UI.Xaml.Media.RotateTransform
                    {
                        Angle = ViewModel.ShowReasoningHints ? 180 : 0,
                        CenterX = 8, CenterY = 8
                    };
                break;
            case nameof(OverlayViewModel.CurrentMeetingReport):
                if (ReportPanel is not null && ViewModel.CurrentMeetingReport is { } report)
                    ReportPanel.SetReport(report);
                break;
            case nameof(OverlayViewModel.ShowMeetingReport):
                UpdateContentMode(animate: true);
                SetReportPresented(ViewModel.ShowMeetingReport);
                break;
            case nameof(OverlayViewModel.IsGenerating):
                if (ViewModel.IsGenerating && ViewModel.TeleprompterEnabled)
                    ResponseScrollViewer?.ChangeView(null, 0, null);
                break;
        }
    }

    private void UpdateContentMode(bool animate)
    {
        if (OverlayContentBorder is null || ReportPanel is null)
            return;

        var showReport = ViewModel.ShowMeetingReport && ViewModel.IsExpanded;
        OverlayContentBorder.Visibility = !showReport && ViewModel.IsExpanded
            ? Visibility.Visible
            : Visibility.Collapsed;
        ReportPanel.Visibility = showReport ? Visibility.Visible : Visibility.Collapsed;

        var liveVisual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(OverlayContentBorder);
        var reportVisual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(ReportPanel);
        liveVisual.StopAnimation("Offset");
        reportVisual.StopAnimation("Offset");

        if (animate && showReport)
            AnimationHelper.FadeIn(ReportPanel, TimeSpan.FromMilliseconds(220));
    }

    private int CurrentReportTargetHeight(int fallbackHeight) =>
        _reportTargetFrame is { } target
            ? (int)Math.Round(target.Height)
            : Math.Max(MinReportHeight, fallbackHeight);

    private void SetReportPresented(bool isPresented)
    {
        var appWindow = GetAppWindow();
        if (appWindow is null)
        {
            return;
        }

        if (isPresented)
        {
            if (_frameBeforeReport is not null)
            {
                return;
            }

            _wasExpandedBeforeReport = ViewModel.IsExpanded;
            _frameBeforeReport = GetLogicalFrame(appWindow);
            var workArea = GetLogicalWorkArea(appWindow);
            _reportTargetFrame = ReportWindowLayout.ExpandedFrame(
                _frameBeforeReport.Value,
                workArea);
            _isReportPresentationActive = true;

            MoveLogicalWindow(appWindow, _reportTargetFrame.Value);
            SetLogicalWindowSize(
                (int)Math.Round(_reportTargetFrame.Value.Width),
                (int)Math.Round(appWindow.Size.Height / RasterizationScale));
            if (!ViewModel.IsExpanded)
            {
                ViewModel.IsExpanded = true;
            }
            else
            {
                AnimateWindowHeight(
                    (int)Math.Round(_reportTargetFrame.Value.Height),
                    TimeSpan.FromMilliseconds(280));
            }
            return;
        }

        if (_frameBeforeReport is not { } savedFrame)
        {
            return;
        }

        var restored = ReportWindowLayout.Constrain(savedFrame, GetLogicalWorkArea(appWindow));
        _frameBeforeReport = null;
        _reportTargetFrame = null;
        MoveLogicalWindow(appWindow, restored);

        if (!_wasExpandedBeforeReport)
        {
            ViewModel.IsExpanded = false;
            _isReportPresentationActive = false;
            return;
        }

        SetLogicalWindowSize(
            (int)Math.Round(restored.Width),
            (int)Math.Round(AppWindow.Size.Height / RasterizationScale));
        AnimateWindowHeight(
            (int)Math.Round(restored.Height),
            TimeSpan.FromMilliseconds(280),
            onCompleted: () => _isReportPresentationActive = false);
    }

    private WindowGeometry GetLogicalFrame(AppWindow appWindow)
    {
        double scale = RasterizationScale;
        return new WindowGeometry(
            appWindow.Position.X / scale,
            appWindow.Position.Y / scale,
            appWindow.Size.Width / scale,
            appWindow.Size.Height / scale);
    }

    private WindowGeometry GetLogicalWorkArea(AppWindow appWindow)
    {
        double scale = RasterizationScale;
        var displayArea = DisplayArea.GetFromWindowId(
            appWindow.Id,
            DisplayAreaFallback.Nearest);
        var workArea = displayArea.WorkArea;
        return new WindowGeometry(
            workArea.X / scale,
            workArea.Y / scale,
            workArea.Width / scale,
            workArea.Height / scale);
    }

    private void MoveLogicalWindow(AppWindow appWindow, WindowGeometry frame)
    {
        appWindow.Move(new PointInt32(
            ToPhysicalPosition(frame.X),
            ToPhysicalPosition(frame.Y)));
    }

    private int ToPhysicalPosition(double logicalPosition) =>
        (int)Math.Round(logicalPosition * RasterizationScale);

    // ── Screen-capture results → CodePanelView (macOS parity) ──
    private void OnScreenCapturePropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        switch (e.PropertyName)
        {
            case nameof(ScreenCaptureViewModel.IsAnalyzing):
                if (CodePanel is not null)
                {
                    CodePanel.IsAnalyzing = _screenCapture.IsAnalyzing;
                    CodePanel.AnalysisStatusText = _screenCapture.StatusText;
                }
                break;

            case nameof(ScreenCaptureViewModel.AnalysisResult):
                if (_screenCapture.AnalysisResult is { } analysis)
                {
                    CodePanel?.SetAnalysis(analysis);
                    ViewModel.ShowCodePanel = true;
                    ViewModel.IsExpanded = true;
                }
                break;

            case nameof(ScreenCaptureViewModel.CodeSolution):
                if (_screenCapture.CodeSolution is { } solution)
                {
                    var complexity = string.IsNullOrWhiteSpace(solution.TimeComplexity)
                        ? string.Empty
                        : $"Time: {solution.TimeComplexity}   Space: {solution.SpaceComplexity}";
                    CodePanel?.SetSolution(solution.Approach, solution.Code, complexity);
                    ViewModel.ShowCodePanel = true;
                    ViewModel.IsExpanded = true;
                }
                break;

            case nameof(ScreenCaptureViewModel.IsCodePanelVisible):
                ViewModel.ShowCodePanel = _screenCapture.IsCodePanelVisible;
                if (!_screenCapture.IsCodePanelVisible) CodePanel?.Clear();
                break;
        }
    }

    private void CaptureFlyout_Opened(object sender, object e)
    {
        _screenCapture.RefreshTargets();
    }

    private void ShowCaptureTargetPicker()
    {
        ViewModel.IsExpanded = true;
        CaptureWindowButton.Flyout?.ShowAt(CaptureWindowButton);
    }

    // ── Orb Visual State ──────────────────────────────────────

    private void UpdateOrbVisuals()
    {
        if (StatusOrb is null) return;

        var state = ViewModel.OrbState;
        Color orbColor;
        bool shouldPulse;

        switch (state)
        {
            case "Listening":
                orbColor = OrbListening;
                shouldPulse = true;
                break;
            case "Processing":
                orbColor = OrbProcessing;
                shouldPulse = true;
                break;
            case "Offline":
                orbColor = OrbOffline;
                shouldPulse = false;
                break;
            case "Error":
                orbColor = OrbError;
                shouldPulse = false;
                break;
            default:
                orbColor = OrbIdle;
                shouldPulse = false;
                break;
        }

        StatusOrb.Fill = new SolidColorBrush(orbColor);

        // Outer/middle ring colors at lower opacity
        if (OrbOuterRing is not null)
            OrbOuterRing.Fill = new SolidColorBrush(Color.FromArgb(50, orbColor.R, orbColor.G, orbColor.B));
        if (OrbMiddleRing is not null)
            OrbMiddleRing.Fill = new SolidColorBrush(Color.FromArgb(90, orbColor.R, orbColor.G, orbColor.B));

        // Update MeetingButton color: orange=Start, red=Stop (macOS capsule colors)
        UpdateMeetingButtonColor();
        if (MeetingButtonIcon is not null)
        {
            MeetingButtonIcon.Glyph = ViewModel.MeetingButtonIsListening
                ? "\uE769"  // stop
                : "\uE768"; // microphone/play
        }

        if (shouldPulse)
            AnimationHelper.StartPulse(StatusOrb);
        else
            AnimationHelper.StopPulse(StatusOrb);
    }

    private void UpdateConfidenceCoachColor()
    {
        if (ConfidenceText is null) return;
        var score = ViewModel.ConfidenceScore;
        Color textColor = score >= 0.75
            ? Color.FromArgb(255, 16, 185, 129)   // green
            : score >= 0.5
                ? Color.FromArgb(255, 246, 165, 13) // amber
                : Color.FromArgb(255, 239, 68, 68);  // red
        ConfidenceText.Foreground = new SolidColorBrush(textColor);
    }

    // ── Resize Handle ─────────────────────────────────────────

    private void ResizeHandle_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        _isResizing = true;
        ResizeHandle.CapturePointer(e.Pointer);
        _resizeStartPointer = e.GetCurrentPoint(null).Position;
        var appWindow = this.AppWindow;
        if (appWindow is not null)
        {
            var size = appWindow.Size;
            _resizeStartSize = new Windows.Graphics.SizeInt32(
                (int)Math.Round(size.Width / RasterizationScale),
                (int)Math.Round(size.Height / RasterizationScale));
        }
        e.Handled = true;
    }

    private void ResizeHandle_PointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (!_isResizing) return;
        var currentPos = e.GetCurrentPoint(null).Position;
        var deltaX = currentPos.X - _resizeStartPointer.X;
        var deltaY = currentPos.Y - _resizeStartPointer.Y;

        // macOS constraints: min 540×250, max 1200×1000
        var newWidth = Math.Max(MinExpandedWidth, Math.Min(1200, _resizeStartSize.Width + (int)deltaX));
        var newHeight = Math.Max(MinExpandedHeight, Math.Min(1000, _resizeStartSize.Height + (int)deltaY));

        SetLogicalWindowSize((int)newWidth, (int)newHeight);
        e.Handled = true;
    }

    private void ResizeHandle_PointerReleased(object sender, PointerRoutedEventArgs e)
    {
        if (!_isResizing) return;
        _isResizing = false;
        ResizeHandle.ReleasePointerCapture(e.Pointer);

        // Persist new size
        var appWindow = this.AppWindow;
        if (appWindow is not null)
        {
            AppPreferences.Shared.OverlayWidth = appWindow.Size.Width / RasterizationScale;
            AppPreferences.Shared.OverlayHeight = appWindow.Size.Height / RasterizationScale;
        }
        e.Handled = true;
    }

    // ── Hover Animations ─────────────────────────────────────

    private void WireHoverAnimations()
    {
        // ControlBar buttons — matching macOS scaleEffect(1.02-1.04) spring interactions
        if (MeetingButton is not null)
        {
            AnimationHelper.ApplyHoverScale(MeetingButton, hoverScale: 1.04f, pressScale: 0.96f);
            MeetingButton.PointerEntered += (_, _) =>
            {
                _isMeetingButtonHovered = true;
                UpdateMeetingButtonColor();
            };
            MeetingButton.PointerExited += (_, _) =>
            {
                _isMeetingButtonHovered = false;
                UpdateMeetingButtonColor();
            };
        }
        if (SignInButton is not null)
            AnimationHelper.ApplyHoverScale(SignInButton, hoverScale: 1.03f, pressScale: 0.97f);
        if (NewSessionButton is not null)
            AnimationHelper.ApplyHoverScale(NewSessionButton, hoverScale: 1.02f, pressScale: 0.97f);
        if (ShowHideButton is not null)
            AnimationHelper.ApplyHoverScale(ShowHideButton, hoverScale: 1.02f, pressScale: 0.97f);
        if (ProfileChipButton is not null)
            AnimationHelper.ApplyHoverScale(ProfileChipButton, hoverScale: 1.02f, pressScale: 0.97f);

        // Glass capsules brighten on hover (macOS .thinMaterial 0.04 → 0.08 reflective layer).
        // rest = #5C000000 (black@0.36), hover = #73000000 (black@0.45) — a subtle lift.
        var capsuleRest = Windows.UI.Color.FromArgb(0x5C, 0x00, 0x00, 0x00);
        var capsuleHover = Windows.UI.Color.FromArgb(0x73, 0x00, 0x00, 0x00);
        if (NewSessionCapsule is not null)
            AnimationHelper.ApplyHoverFill(NewSessionCapsule, capsuleRest, capsuleHover);
        if (ShowHideCapsule is not null)
            AnimationHelper.ApplyHoverFill(ShowHideCapsule, capsuleRest, capsuleHover);
        if (ProfileCapsule is not null)
            AnimationHelper.ApplyHoverFill(ProfileCapsule, capsuleRest, capsuleHover);

        // Settings gear — rotation 45° + scale 1.15 on hover (macOS settingsGearButton)
        if (SettingsGearButton is not null)
            AnimationHelper.ApplyGearHoverAnimation(SettingsGearButton);

        // Minimize/collapse bar buttons
        if (MinimizeBarButton is not null)
            AnimationHelper.ApplyHoverScale(MinimizeBarButton, hoverScale: 1.10f, pressScale: 0.92f);
        if (CollapseBarButton is not null)
            AnimationHelper.ApplyHoverScale(CollapseBarButton, hoverScale: 1.10f, pressScale: 0.92f);

        // Overlay action buttons
        if (FocusBtn is not null)
            AnimationHelper.ApplyHoverScale(FocusBtn, hoverScale: 1.0f, pressScale: 0.98f);
    }

    private void UpdateMeetingButtonColor()
    {
        if (MeetingButtonBg is null)
            return;

        MeetingButtonBg.Color = ViewModel.MeetingButtonIsListening
            ? (_isMeetingButtonHovered
                ? Color.FromArgb(255, 255, 117, 109)
                : Color.FromArgb(255, 255, 95, 86))
            : (_isMeetingButtonHovered
                ? Color.FromArgb(255, 255, 181, 43)
                : Color.FromArgb(255, 246, 165, 13));
    }

    // ── Cleanup ──────────────────────────────────────────────

    private void Window_Closed(object sender, WindowEventArgs args)
    {
        StopHeightAnimation();
        _teleprompterTimer?.Stop();
        _teleprompterTimer = null;

        ViewModel.Dispose();
        ViewModel.PropertyChanged -= OnViewModelPropertyChanged;
        ViewModel.ExpansionChanged -= OnExpansionChanged;
        _screenCapture.PropertyChanged -= OnScreenCapturePropertyChanged;
        _screenCapture.TargetSelectionRequested -= ShowCaptureTargetPicker;
        ViewModel.BarMinimizedChanged -= OnBarMinimizedChanged;
        AppPreferences.Shared.PropertyChanged -= OnPreferencesChanged;
    }

    // ── Overlay opacity (from Settings → Appearance → Overlay Opacity slider) ──
    //
    // OverlayOpacity changes the dark glass tint only. Content remains fully opaque,
    // matching macOS material behavior and preserving text/button contrast.
    private void OnPreferencesChanged(object? sender, PropertyChangedEventArgs e)
    {
        switch (e.PropertyName)
        {
            case nameof(AppPreferences.OverlayOpacity):
                ApplyOverlayOpacity(AppPreferences.Shared.OverlayOpacity);
                break;
            case nameof(AppPreferences.Theme):
                ApplyAdaptiveThemeResources();
                break;
            case nameof(AppPreferences.StealthMode):
                // Apply stealth (hide from screen capture) live as the user toggles in Settings.
                WindowStealthManager.Apply(this, AppPreferences.Shared.StealthMode);
                break;
            case nameof(AppPreferences.TeleprompterMode):
                UpdateTeleprompterTimer();
                break;
        }
    }

    private void UpdateTeleprompterTimer()
    {
        if (!AppPreferences.Shared.TeleprompterMode)
        {
            _teleprompterTimer?.Stop();
            _teleprompterTimer = null;
            return;
        }

        if (_teleprompterTimer is not null) return;
        _teleprompterTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(16) };
        _teleprompterTimer.Tick += TeleprompterTimer_Tick;
        _teleprompterTimer.Start();
    }

    private void TeleprompterTimer_Tick(object? sender, object e)
    {
        if (!ViewModel.TeleprompterEnabled ||
            ResponsePanel.Visibility != Visibility.Visible ||
            !ViewModel.HasResponse)
            return;

        var nextOffset = ResponseScrollViewer.VerticalOffset + (AppConfig.TeleprompterScrollSpeed / 60.0);
        if (nextOffset < ResponseScrollViewer.ScrollableHeight)
            ResponseScrollViewer.ChangeView(null, nextOffset, null);
    }

    private void ApplyOverlayOpacity(double opacity)
    {
        try
        {
            var clamped = Math.Clamp(opacity, 0.5, 1.0);
            var normalized = (clamped - 0.5) / 0.5;
            byte tintAlpha = (byte)Math.Round((0.72 + (normalized * 0.24)) * 255.0);
            var tint = ThemeManager.IsDark
                ? Color.FromArgb(tintAlpha, 0x18, 0x18, 0x1C)
                : Color.FromArgb((byte)Math.Max((int)tintAlpha, 220), 0xF5, 0xF7, 0xFB);
            OverlayTintBrush.Color = tint;
            RootGrid.Background = new SolidColorBrush(tint);
            MainContainer.Opacity = 1.0;
        }
        catch { /* non-critical */ }
    }

    private void ApplyAdaptiveThemeResources()
    {
        bool isDark = ThemeManager.IsDark;
        SetLocalBrush("CardBg", isDark ? Color.FromArgb(64, 0, 0, 0) : Color.FromArgb(210, 255, 255, 255));
        SetLocalBrush("CardBgElevated", isDark ? Color.FromArgb(89, 0, 0, 0) : Color.FromArgb(235, 255, 255, 255));
        SetLocalBrush("CardBorder", isDark ? Color.FromArgb(31, 255, 255, 255) : Color.FromArgb(24, 17, 24, 39));
        SetLocalBrush("CardBorderSubtle", isDark ? Color.FromArgb(20, 255, 255, 255) : Color.FromArgb(12, 17, 24, 39));
        SetLocalBrush("TextPrimary", isDark ? Color.FromArgb(240, 240, 240, 240) : Color.FromArgb(255, 17, 24, 39));
        SetLocalBrush("TextSecondary", isDark ? Color.FromArgb(179, 255, 255, 255) : Color.FromArgb(255, 75, 85, 99));
        SetLocalBrush("TextDimmed", isDark ? Color.FromArgb(128, 255, 255, 255) : Color.FromArgb(255, 107, 114, 128));
        SetLocalBrush("GlassCapsuleFill", isDark ? Color.FromArgb(92, 0, 0, 0) : Color.FromArgb(210, 255, 255, 255));
        SetLocalBrush("GlassCapsuleFillHover", isDark ? Color.FromArgb(115, 0, 0, 0) : Color.FromArgb(235, 255, 255, 255));
        SetLocalBrush("ControlBarDivider", isDark ? Color.FromArgb(51, 255, 255, 255) : Color.FromArgb(40, 17, 24, 39));
        SetLocalBrush("ControlBarKeycapFill", isDark ? Color.FromArgb(13, 255, 255, 255) : Color.FromArgb(18, 17, 24, 39));
        SetLocalBrush("ControlBarKeycapBorder", isDark ? Color.FromArgb(51, 255, 255, 255) : Color.FromArgb(45, 17, 24, 39));
        SetLocalBrush("ControlBarHover", isDark ? Color.FromArgb(20, 255, 255, 255) : Color.FromArgb(18, 17, 24, 39));
        SetLocalBrush("GlassPopoverBg", isDark ? Color.FromArgb(242, 17, 19, 24) : Color.FromArgb(248, 250, 252, 255));
        SetLocalBrush("GlassPopoverDivider", isDark ? Color.FromArgb(31, 255, 255, 255) : Color.FromArgb(28, 17, 24, 39));
        SetLocalBrush("BrandIconRim", isDark ? Color.FromArgb(61, 255, 255, 255) : Color.FromArgb(128, 184, 92, 0));
        ViewModel.RefreshThemePresentation();
        WindowHelper.UpdateBackdropTheme(isDark);
        ApplyOverlayOpacity(AppPreferences.Shared.OverlayOpacity);
    }

    private void SetLocalBrush(string key, Color color)
    {
        if (RootGrid.Resources[key] is SolidColorBrush brush)
        {
            brush.Color = color;
        }
    }
}
