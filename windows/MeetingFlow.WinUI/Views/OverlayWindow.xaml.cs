using System;
using System.ComponentModel;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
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
    private ScalarKeyFrameAnimation? _orbBreathAnim;

    // Orb colors per state
    private static readonly Color OrbIdle = Color.FromArgb(255, 160, 160, 160);
    private static readonly Color OrbListening = Color.FromArgb(255, 50, 230, 115);
    private static readonly Color OrbProcessing = Color.FromArgb(255, 77, 128, 255);
    private static readonly Color OrbOffline = Color.FromArgb(255, 166, 158, 148);
    private static readonly Color OrbError = Color.FromArgb(255, 255, 95, 86);

    public OverlayWindow()
    {
        ViewModel = new OverlayViewModel();
        this.InitializeComponent();

        Title = "Meeting Flow";
        ExtendsContentIntoTitleBar = true;

        // Apply DWM rounded corners + dark title bar
        WindowHelper.ApplyModernWindowStyle(this, isTransient: true);

        // Apply real background blur (macOS .thinMaterial parity)
        bool isDark = ThemeManager.IsDark;
        WindowHelper.ApplyAcrylicBackdrop(this, isDark);

        // Non-activating tool window (macOS NSPanel: nonactivatingPanel + utilityWindow)
        WindowHelper.SetToolWindow(this);

        // Always on top (macOS .floating window level)
        WindowHelper.SetTopmost(this, true);

        // Start compact: ControlBar only (~56px tall), matching macOS initial state
        var savedWidth = Math.Max(540, (int)AppPreferences.Shared.OverlayWidth);
        WindowHelper.SetWindowSize(this, savedWidth, 56);

        // Stealth mode
        if (AppPreferences.Shared.StealthMode)
            WindowStealthManager.Apply(this, true);

        // Theme
        ThemeManager.Initialize(this);

        // Persist size changes
        this.SizeChanged += OnSizeChanged;

        // ViewModel bindings
        ViewModel.ExpansionChanged += OnExpansionChanged;
        ViewModel.PropertyChanged += OnViewModelPropertyChanged;

        // Get compositor for animations
        _compositor = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(MainContainer).Compositor;

        // Wire resize handle cursor
        ResizeHandle.PointerEntered += (_, _) => ResizeHandle.Opacity = 1.0;
        ResizeHandle.PointerExited += (_, _) => ResizeHandle.Opacity = 0.6;
        ResizeHandle.Opacity = 0.6;

        // Wire ControlBar drag-by-background (macOS isMovableByWindowBackground = true)
        if (ControlBarDragArea is not null)
        {
            ControlBarDragArea.PointerPressed += (_, _) => WindowHelper.DragWindow(this);
        }

        // Wire hover animations (macOS scaleEffect + spring parity)
        WireHoverAnimations();

        // Wire report panel dismiss (macOS MeetingReportView dismiss button)
        if (ReportPanel is not null)
        {
            ReportPanel.Dismissed += (_, _) => ViewModel.DismissReport();
            ReportPanel.WindowHandle = WinRT.Interop.WindowNative.GetWindowHandle(this);
        }

        UpdateOrbVisuals();
    }

    // ── Size Persistence ──────────────────────────────────────

    private void OnSizeChanged(object sender, WindowSizeChangedEventArgs args)
    {
        if (!_isResizing)
        {
            AppPreferences.Shared.OverlayWidth = args.Size.Width;
            AppPreferences.Shared.OverlayHeight = args.Size.Height;
        }
    }

    private void OnExpansionChanged(bool expanded)
    {
        // Match macOS UnifiedView: compact = ControlBar only (56px), expanded = saved height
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
    }
}
