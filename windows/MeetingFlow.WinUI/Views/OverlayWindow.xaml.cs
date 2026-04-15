using System;
using System.ComponentModel;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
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
    public OverlayViewModel ViewModel { get; }

    // Resize state
    private bool _isResizing;
    private Point _resizeStartPointer;
    private Windows.Graphics.SizeInt32 _resizeStartSize;

    // Composition for orb animations
    private Compositor? _compositor;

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
            // NOTE: Do NOT call SetBorderAndTitleBar(false,false) — it strips WS_CAPTION
            // which breaks WM_NCLBUTTONDOWN dragging and causes client-area clipping.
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

        // ── Apply real background blur (macOS .thinMaterial parity) ──
        bool isDark = ThemeManager.IsDark;
        WindowHelper.ApplyAcrylicBackdrop(this, isDark);

        // ── Non-activating tool window (macOS NSPanel parity) ──
        WindowHelper.SetToolWindow(this);

        // ── Always on top (macOS .floating window level) ──
        WindowHelper.SetTopmost(this, true);

        // ── Start compact: ControlBar only (~56px), minimum width 540 ──
        var savedWidth = Math.Max(540, (int)AppPreferences.Shared.OverlayWidth);
        WindowHelper.SetWindowSize(this, savedWidth, 56);

        // ── Stealth mode ──
        if (AppPreferences.Shared.StealthMode)
            WindowStealthManager.Apply(this, true);

        // ── Theme ──
        ThemeManager.Initialize(this);

        // ── Persist size changes; enforce minimum window size ──
        this.SizeChanged += OnSizeChanged;

        // ── ViewModel bindings ──
        ViewModel.ExpansionChanged += OnExpansionChanged;
        ViewModel.PropertyChanged += OnViewModelPropertyChanged;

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

        // ── Wire bar minimize handler ──
        ViewModel.BarMinimizedChanged += OnBarMinimizedChanged;

        // ── Wire hover animations (macOS scaleEffect + spring parity) ──
        WireHoverAnimations();

        // ── Wire report panel dismiss (macOS MeetingReportView parity) ──
        if (ReportPanel is not null)
        {
            ReportPanel.Dismissed += (_, _) => ViewModel.DismissReport();
            ReportPanel.WindowHandle = hwnd;
        }

        UpdateOrbVisuals();

        // ── Set initial pill shape: 28pt radius (collapsed control bar mode), no border ──
        // This ensures the XAML CornerRadius="28" and code-behind are in sync from frame one.
        MainContainer.Loaded += (_, _) => UpdateContainerShape(cornerRadius: 28, showBorder: false);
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

            // Get display scale from Window.Content's XamlRoot
            double scale = (Content?.XamlRoot?.RasterizationScale) ?? 1.0;
            int winW = appWindow.Size.Width;
            // Minimized pill: 36px bar; expanded: 56px bar
            int barH = ViewModel.IsBarMinimized ? (int)(36 * scale) : (int)(56 * scale);
            // Exclude the rightmost 80px for the resize handle area (bottom-right)
            var dragRegion = new RectInt32(0, 0, winW, barH);

            var source = InputNonClientPointerSource.GetForWindowId(appWindow.Id);
            source.SetRegionRects(NonClientRegionKind.Caption, new[] { dragRegion });
        }
        catch { /* Non-critical; fall back to no drag */ }
    }

    // ── Size Persistence ──────────────────────────────────────

    /// <summary>x:Bind helper — returns Collapsed when value is true, Visible when false.</summary>
    public Visibility InverseVisibility(bool value) =>
        value ? Visibility.Collapsed : Visibility.Visible;

    private void OnSizeChanged(object sender, WindowSizeChangedEventArgs args)
    {
        // Enforce minimum window size (macOS min 540×250 for overlay, 160×36 for minimized pill)
        int minW = ViewModel.IsBarMinimized ? 200 : 540;
        int minH = ViewModel.IsBarMinimized ? 36 : (ViewModel.IsExpanded ? 250 : 56);
        bool tooSmall = args.Size.Width < minW || args.Size.Height < minH;
        if (tooSmall)
        {
            WindowHelper.SetWindowSize(this,
                Math.Max(minW, (int)args.Size.Width),
                Math.Max(minH, (int)args.Size.Height));
            return; // Exit early; SizeChanged will fire again with correct size
        }

        if (!_isResizing)
        {
            AppPreferences.Shared.OverlayWidth = args.Size.Width;
            AppPreferences.Shared.OverlayHeight = args.Size.Height;
        }
    }

    private void OnBarMinimizedChanged(bool minimized)
    {
        // macOS: minimized pill ~200px wide × 36px tall, expanded uses saved width
        if (minimized)
        {
            WindowHelper.SetWindowSize(this, 200, 36);
            UpdateContainerShape(cornerRadius: 18, showBorder: false);
        }
        else
        {
            var w = Math.Max(540, Math.Min(1200, (int)AppPreferences.Shared.OverlayWidth));
            var barH = ViewModel.IsExpanded
                ? Math.Max(250, Math.Min(1000, (int)AppPreferences.Shared.OverlayHeight))
                : 56;
            WindowHelper.SetWindowSize(this, w, barH);
            UpdateContainerShape(
                cornerRadius: ViewModel.IsExpanded ? 22 : 28,
                showBorder: ViewModel.IsExpanded);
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
        // macOS: compact = ControlBar only (56px), expanded = saved height
        UpdateContainerShape(cornerRadius: expanded ? 22 : 28, showBorder: expanded);

        if (expanded)
        {
            var w = Math.Max(540, Math.Min(1200, (int)AppPreferences.Shared.OverlayWidth));
            var h = Math.Max(250, Math.Min(1000, (int)AppPreferences.Shared.OverlayHeight));
            WindowHelper.SetWindowSize(this, w, h);
        }
        else
        {
            var w = Math.Max(540, Math.Min(1200, (int)AppPreferences.Shared.OverlayWidth));
            WindowHelper.SetWindowSize(this, w, 56);
        }

        // macOS: spring(0.35, 0.82) — animate ONLY the overlay content, not the full container
        // This prevents the control bar from going blank when the overlay hides.
        AnimateContentTransition(expanded);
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

            if (showBorder)
            {
                MainContainer.BorderThickness = new Thickness(1);
                MainContainer.BorderBrush = new LinearGradientBrush
                {
                    StartPoint = new Windows.Foundation.Point(0, 0),
                    EndPoint = new Windows.Foundation.Point(1, 1),
                    GradientStops =
                    {
                        new GradientStop { Color = Color.FromArgb(0x59, 0xFF, 0xFF, 0xFF), Offset = 0 },
                        new GradientStop { Color = Color.FromArgb(0x05, 0xFF, 0xFF, 0xFF), Offset = 0.5 },
                        new GradientStop { Color = Color.FromArgb(0x1A, 0xFF, 0xFF, 0xFF), Offset = 1 }
                    }
                };
            }
            else
            {
                MainContainer.BorderThickness = new Thickness(0);
                MainContainer.BorderBrush = null;
            }
        }
        catch { }
    }

    private void AnimateContentTransition(bool expanded)
    {
        // Animate ONLY the overlay content border — NOT the MainContainer.
        // Animating MainContainer would blank the control bar when hiding.
        try
        {
            var target = OverlayContentBorder;
            if (target is null || _compositor is null) return;

            var visual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(target);

            if (expanded)
            {
                // Fade in + scale spring (macOS spring response:0.38, dampingFraction:0.82)
                var easing = _compositor.CreateCubicBezierEasingFunction(
                    new System.Numerics.Vector2(0.2f, 0f), new System.Numerics.Vector2(0f, 1f));
                var opacityAnim = _compositor.CreateScalarKeyFrameAnimation();
                opacityAnim.InsertKeyFrame(0f, 0f);
                opacityAnim.InsertKeyFrame(1f, 1f, easing);
                opacityAnim.Duration = TimeSpan.FromMilliseconds(150);
                visual.StartAnimation("Opacity", opacityAnim);

                var scaleAnim = _compositor.CreateSpringVector3Animation();
                scaleAnim.DampingRatio = 0.82f;
                scaleAnim.Period = TimeSpan.FromMilliseconds(250);
                scaleAnim.FinalValue = new System.Numerics.Vector3(1f, 1f, 1f);
                visual.Scale = new System.Numerics.Vector3(0.97f, 0.97f, 1f);
                visual.CenterPoint = new System.Numerics.Vector3(
                    (float)(target.ActualWidth / 2), 0f, 0f);
                visual.StartAnimation("Scale", scaleAnim);
            }
            else
            {
                // Instant hide — content is already removed via Visibility=Collapsed binding
                // Just reset visual properties so next expand animates from clean state
                visual.Opacity = 1f;
                visual.Scale = new System.Numerics.Vector3(1f, 1f, 1f);
            }
        }
        catch { /* Animation is non-critical */ }
    }

    private void FollowUpBorder_Loaded(object sender, RoutedEventArgs e)
    {
        // macOS: silence coach fades in with .transition(.opacity.combined(with: .move(edge: .bottom)))
        AnimationHelper.FadeIn(FollowUpBorder, TimeSpan.FromMilliseconds(400), slideUpPx: 8);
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
        }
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
        if (MeetingButton is not null && MeetingButtonBg is not null)
        {
            MeetingButtonBg.Color = ViewModel.MeetingButtonIsListening
                ? Windows.UI.Color.FromArgb(255, 255, 95, 86)   // red (#FF5F56)
                : Windows.UI.Color.FromArgb(255, 246, 165, 13); // orange (#F6A50D)
        }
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
            _resizeStartSize = new Windows.Graphics.SizeInt32(size.Width, size.Height);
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
        var newWidth = Math.Max(540, Math.Min(1200, _resizeStartSize.Width + (int)deltaX));
        var newHeight = Math.Max(250, Math.Min(1000, _resizeStartSize.Height + (int)deltaY));

        this.AppWindow?.Resize(new Windows.Graphics.SizeInt32((int)newWidth, (int)newHeight));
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
            AppPreferences.Shared.OverlayWidth = appWindow.Size.Width;
            AppPreferences.Shared.OverlayHeight = appWindow.Size.Height;
        }
        e.Handled = true;
    }

    // ── Hover Animations ─────────────────────────────────────

    private void WireHoverAnimations()
    {
        // ControlBar buttons — matching macOS scaleEffect(1.02-1.04) spring interactions
        if (MeetingButton is not null)
            AnimationHelper.ApplyHoverScale(MeetingButton, hoverScale: 1.04f, pressScale: 0.95f);
        if (SignInButton is not null)
            AnimationHelper.ApplyHoverScale(SignInButton, hoverScale: 1.03f, pressScale: 0.95f);
        if (NewSessionButton is not null)
            AnimationHelper.ApplyHoverScale(NewSessionButton, hoverScale: 1.02f, pressScale: 0.95f);
        if (ShowHideButton is not null)
            AnimationHelper.ApplyHoverScale(ShowHideButton, hoverScale: 1.02f, pressScale: 0.95f);
        if (ProfileChipButton is not null)
            AnimationHelper.ApplyHoverScale(ProfileChipButton, hoverScale: 1.02f, pressScale: 0.97f);

        // Settings gear — rotation 45° + scale 1.15 on hover (macOS settingsGearButton)
        if (SettingsGearButton is not null)
            AnimationHelper.ApplyGearHoverAnimation(SettingsGearButton);

        // Minimize/collapse bar buttons
        if (MinimizeBarButton is not null)
            AnimationHelper.ApplyHoverScale(MinimizeBarButton, hoverScale: 1.05f, pressScale: 0.90f);
        if (CollapseBarButton is not null)
            AnimationHelper.ApplyHoverScale(CollapseBarButton, hoverScale: 1.05f, pressScale: 0.90f);

        // Overlay action buttons
        if (FocusBtn is not null)
            AnimationHelper.ApplyHoverScale(FocusBtn, hoverScale: 1.02f, pressScale: 0.95f);
    }

    // ── Cleanup ──────────────────────────────────────────────

    private void Window_Closed(object sender, WindowEventArgs args)
    {
        ViewModel.Dispose();
        ViewModel.PropertyChanged -= OnViewModelPropertyChanged;
        ViewModel.ExpansionChanged -= OnExpansionChanged;
        ViewModel.BarMinimizedChanged -= OnBarMinimizedChanged;
    }
}
