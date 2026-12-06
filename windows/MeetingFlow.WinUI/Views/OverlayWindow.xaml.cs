using System;
using System.Collections.Generic;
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

    private bool _hasReplyNotice;

    // ── Answer controls (macOS AnswerControls.swift parity) ──────

    private string _questionBeforeCorrection = string.Empty;

    private bool _hadAttachment;

    /// <summary>
    /// The stack count on the options button. A new shot pops the badge and sends a
    /// ring out of the button — the micro-animation that replaced the status text.
    /// </summary>
    private Microsoft.UI.Xaml.Media.Brush? _restingCaptureGlyphBrush;

    private int _attachmentCount;

    /// <summary>The composer lifts and takes the accent line while it is being typed in (macOS AnswerComposer).</summary>
    private bool _isComposerFocused;

    private bool _isComposerHovered;

    private double? _horizontalCenterPhysical;
    /// <summary>
    /// The size preset in force (Settings, Overlay size): the stored choice, or compact on a 100% display
    /// and standard elsewhere when none was ever made.
    /// </summary>
    private string SizePreset => OverlayLayoutPolicy.ResolvePreset(AppPreferences.Shared.OverlaySizePreset, RasterizationScale);

    /// <summary>
    /// The bar alone keeps the overlay's width, so showing or hiding the answer never moves its buttons: the preset's width
    /// in one column, the two-column width in two.
    /// </summary>
    private int CompactBarWidth => ClassicBarHugWidth ?? LegacyCompactBarWidth;

    /// <summary>
    /// Classic with the transcript hidden: the bar is as wide as its buttons (user decision 2026-12-06, Mac and
    /// Windows). At the overlay's width (880 in two columns) Start, Screen and Show stretched across ~190 DIPs of
    /// spare room. Null until the bar has been measured, and in Refined (its floating pill already hugs).
    /// </summary>
    private int? ClassicBarHugWidth => !IsRefinedLayout && _classicBarNeed > 0
        ? OverlayLayoutPolicy.ClassicBarHugWidth(_classicBarNeed, LegacyCompactBarWidth)
        : null;

    private double _classicBarNeed;

    private int LegacyCompactBarWidth => UsesSingleColumn
        ? (IsRefinedLayout
            // Refined's width is the user's: the bar alone keeps the answer's width too, so Hide never moves it.
            ? Math.Max(ExpandedTargetWidth, ViewModel.IsListening ? OverlayLayoutPolicy.LiveBarOnlyWidth(SizePreset) : OverlayLayoutPolicy.BarOnlyWidth(SizePreset))
            : (ViewModel.IsListening ? OverlayLayoutPolicy.LiveBarOnlyWidth(SizePreset) : OverlayLayoutPolicy.BarOnlyWidth(SizePreset)))
        : ExpandedTargetWidth;

    /// <summary>The transcript folded to a ticker above a full-width answer (macOS overlayTranscriptMode).</summary>
    // Layout previews always use the macOS default, whatever the saved preference is, so captures compare.
    private bool UsesSingleColumn => ViewModel.UsesSingleColumnLayout;

    /// <summary>One column: the size preset's width. Two columns: the user's saved width (880 to 1040).</summary>
    private int ExpandedTargetWidth => UsesSingleColumn
        ? (IsRefinedLayout
            ? OverlayLayoutPolicy.RefinedSingleWidth(AppPreferences.Shared.OverlaySingleWidth, SingleColumnPresetWidth)
            : SingleColumnPresetWidth)
        : (int)OverlayLayoutPolicy.PreferredWidth(AppPreferences.Shared.OverlayWidth);

    /// <summary>The size preset's single-column width: Classic's fixed width, and Refined's narrowest.</summary>
    private int SingleColumnPresetWidth => OverlayLayoutPolicy.SingleColumnWidth(SizePreset);
    private const int MinExpandedWidth = OverlayLayoutPolicy.MinWidth;
    private const int MinimizedBarWidthIdle = OverlayLayoutPolicy.MinimizedWidth;
    private const int MinimizedBarWidthListening = OverlayLayoutPolicy.MinimizedLiveWidth;

    private int MinimizedBarWidth =>
        ViewModel.IsListening ? MinimizedBarWidthListening : MinimizedBarWidthIdle;
    private const int CompactBarHeight = OverlayLayoutPolicy.BarHeight;
    private const int MinimizedBarHeight = OverlayLayoutPolicy.MinimizedBarHeight;
    /// <summary>macOS OverlayWindowLayout.minHeight — the floor a user may drag down to.</summary>
    private int MinExpandedHeight => UsesSingleColumn ? OverlayLayoutPolicy.SingleColumnContentFloor : OverlayLayoutPolicy.MinHeight;

    /// <summary>
    /// macOS OverlayWindowLayout.defaultHeight — what the overlay opens at when nothing has
    /// been saved. The old code reused the 240pt idle floor as the default, so the panel always
    /// opened at its smallest possible size and every session started with clipped content.
    /// </summary>
    private const int DefaultExpandedHeight = OverlayLayoutPolicy.DefaultHeight;
    private const int MinReportHeight = (int)ReportWindowLayout.PreferredHeight;

    // ── Canonical corner radii (single source of truth) ──
    // These MUST stay ≤ half the corresponding bar height, otherwise the GDI
    // window region (CreateRoundRectRgn) degenerates and clips the top/bottom
    // edge, exposing the bare black HWND surface as a "black border". The XAML
    // CornerRadius and the GDI region radius are always driven from these values
    // so the visible pill shape and the physical clip stay pixel-aligned.
    //   Compact bar  = 40px tall → 20 max
    //   Minimized    = 32px tall → 16 max
    //   Expanded     = tall card → 22 (matches macOS large container)
    private const int CompactBarRadius = OverlayLayoutPolicy.BarHeight / 2;
    private const int MinimizedBarRadius = MinimizedBarHeight / 2;
    private const int ExpandedRadius = OverlayLayoutPolicy.ExpandedRadius;

    private int _automaticExpandedHeight;
    private bool _contentSizingQueued;
    private bool _closed;
    private double _responseExtentAtResize;
    private double _transcriptExtentAtResize;

    /// <summary>The corner radius that matches the current bar state.</summary>
    private int CurrentCornerRadius =>
        _appearanceDemoActive || ViewModel.IsExpanded ? ExpandedRadius
        : ViewModel.IsBarMinimized ? MinimizedBarRadius
        : CompactBarRadius;

    public OverlayViewModel ViewModel { get; }

    // Screen-capture pipeline VM (capture → analyze → solve) mirrored into the code panel.
    private readonly ScreenCaptureViewModel _screenCapture;

    // Resize state
    private bool _isResizing;
    private Windows.Graphics.SizeInt32 _resizeStartSize;

    // Manual drag state. Native caption dragging is disabled so the window can be borderless.
    private bool _isDraggingWindow;
    private UIElement? _dragSource;
    private PointInt32 _lastDragCursor;
    private PointInt32 _dragStartWindowPos;

    // Composition for orb animations
    private Compositor? _compositor;

    // True when the window got real acrylic behind it; drives how heavy the XAML scrim needs
    // to be for the panel to stay legible.
    private bool _hasShapedBackdrop;

    // True when the window surface itself is per-pixel transparent, so XAML owns the shape.
    // False means the surface is opaque and the shape must be cut with a GDI region.
    private bool _isSurfaceTransparent;

    // ── Height animation (macOS spring(0.4, 0.8) parity) ──
    // We animate the WINDOW height ourselves because SetWindowPos is instant.
    // Without this, expanding the overlay snaps the window to its target height
    // in a single frame while the content slides in over 280ms — that mismatch
    // is what reads as "the overlay is growing" to the user.
    private DispatcherTimer? _teleprompterTimer;
    private double _heightAnimStart;
    private double _heightAnimTarget;
    private int _heightAnimWidth;
    // The same tween can carry the width too (pill <-> bar <-> overlay), so one surface morphs as macOS does.
    private int _heightAnimWidthStart;
    private int _heightAnimWidthTarget;
    private int _heightAnimViewport;
    private System.Diagnostics.Stopwatch? _heightAnimClock;
    private TimeSpan _heightAnimDuration;
    private Action? _heightAnimCompleted;
    private bool _isAnimatingHeight;
    private bool _isMeetingButtonHovered;
    private bool _isLivePauseHovered;
    private bool _isLiveAnswerHovered;
    private WindowGeometry? _frameBeforeReport;
    private WindowGeometry? _reportTargetFrame;
    private bool _wasExpandedBeforeReport;

    // Orb colors per state
    private static readonly Color OrbIdle = Color.FromArgb(255, 160, 160, 160);
    private static readonly Color OrbListening = Color.FromArgb(255, 16, 185, 129);  // macOS #10B981
    private static readonly Color OrbProcessing = Color.FromArgb(255, 246, 165, 13);  // macOS orange processing
    private static readonly Color OrbOffline = Color.FromArgb(255, 166, 158, 148);
    private static readonly Color OrbError = Color.FromArgb(255, 255, 95, 86);

    public OverlayWindow()
    {
        ViewModel = new OverlayViewModel();
        _screenCapture = ScreenCaptureViewModel.Shared;
        this.InitializeComponent();
        // Low-density displays get the 125% look (UiZoomPolicy); before any sizing reads the scale.
        UiZoom.Attach(this);
        // Moved to a display with another density: the same DIP layout now needs a different pixel size.
        UiZoom.ZoomChanged += window => { if (ReferenceEquals(window, this)) ScheduleContentSizing(); };
        InitializeOverlayControls();

        Title = "Meeting Flow";

        ObserveWindowActivation();

        var hwnd = ConfigureNativeWindow();

        RestoreInitialWindowState();

        // ── Theme ──
        ThemeManager.Initialize(this, () => OverlayIsDark);
        ApplyAdaptiveThemeResources();
        // Apply the active layout style (Classic or Refined) from frame 1 so the bar height and
        // stretched action capsules match before and after the first Hide/Show toggle.
        ApplyLayoutStyle();
        // "Match system": a Windows theme change repaints the overlay's brushes; "dark" never changes, so it is a no-op.
        RootGrid.ActualThemeChanged += (_, _) => ApplyAdaptiveThemeResources();

        // ── Persist size changes; enforce minimum window size ──
        this.SizeChanged += OnSizeChanged;
        OverlayContentBorder.LayoutUpdated += (_, _) => ScheduleContentSizing();

        // ── ViewModel bindings ──
        ViewModel.ExpansionChanged += OnExpansionChanged;
        ViewModel.PropertyChanged += OnViewModelPropertyChanged;

        WireCapturePanel();

        // ── Get compositor for animations ──
        _compositor = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(MainContainer).Compositor;
        InitializeBarPresence();

        WireResizeHandles();

        WireWindowDragging();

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

        ConfigureLayoutPreview();

        // ── Set initial pill shape, no border ──
        // Radius is derived from CurrentCornerRadius so the XAML CornerRadius and
        // code-behind region stay in sync from frame one.
        MainContainer.Loaded += async (_, _) =>
        {
            UpdateContainerShape(
                cornerRadius: CurrentCornerRadius,
                showBorder: ViewModel.IsExpanded);
            if (_initialStealthPending)
            {
                _initialStealthPending = false;
                if (AppPreferences.Shared.StealthMode && !RuntimeLaunchOptions.ReviewUI)
                    await WindowStealthManager.ApplyAsync(this, true);
                if (!_closed) WindowHelper.SetCloaked(this, false);
            }
        };
    }

    // ── Size Persistence ──────────────────────────────────────

    /// <summary>x:Bind helper — returns Collapsed when value is true, Visible when false.</summary>
    public Visibility InverseVisibility(bool value) =>
        value ? Visibility.Collapsed : Visibility.Visible;

    /// <summary>
    /// The bar during a meeting (macOS liveBarContent): status capsule, Answer, Screen, Hide,
    /// "···" (settings) and a small red stop. The profile, New Session and the big Stop wait
    /// until the meeting ends.
    /// </summary>
    private (bool Live, bool SignedIn)? _liveBarState;
    private (bool Amber, bool Paused, bool IsDark, bool IsRefined, bool Hovered, int Tightness)? _liveStatusAppearanceState;

    /// <summary>
    /// Updates container corner radius and border to match macOS UnifiedView dynamic styling.
    /// Pill bar (collapsed): 28pt. Expanded overlay: 22pt. Minimized mini-pill: 18pt.
    /// DWM is set to DWMWCP_DONOTROUND so these XAML radii are never clipped by the OS.
    /// Border: only visible when transcript is open (dark specular gradient).
    /// </summary>
    private bool? _lastStealthRimState;

    // Display scale x the app's zoom (UiZoom): physical pixels per DIP of the overlay's own layout.
    private double RasterizationScale => WindowHelper.GetRasterizationScale(this);

    // ── ViewModel Property Changes ────────────────────────────

    /// <summary>
    /// Present the pre-interview check as a popover anchored under the meeting button, and
    /// resolve true when the user starts the interview.
    /// </summary>
    /// <remarks>
    /// Anchored to <c>MeetingButton</c> with <c>ShouldConstrainToRootBounds = false</c>, exactly
    /// like the profile and settings popovers on this bar. That is what lets it draw outside the
    /// 44px control bar; hosted as a dialog inside the window it was clipped to a single line.
    /// Mirrors macOS InterviewPreflightView: 288pt wide, header with a tinted state badge, one
    /// row per check, and a trailing brand-orange "Start interview".
    /// </remarks>
    private Action? _startFromPreflight;

    // ── Screen-capture results → CodePanelView (macOS parity) ──

    // What the panel currently shows, so a streamed token or a note does not
    // reset the panel (SetAnalysis clears it and returns to the Screen tab).
    private CodeAnalysisResult? _shownAnalysis;
    private CodeSolution? _shownSolution;

    private readonly System.Collections.Generic.Dictionary<Button, FlyoutBase> _toolbarFlyouts = new();
    private readonly System.Collections.Generic.HashSet<TranscriptItem> _revealedTranscriptRows = new();
    private bool _responseWasVisible;
    private bool _speakerBubbleWasVisible;
    private bool _candidateBubbleWasVisible;

    private bool _isTranscriptLayoutHovered;

    private ResizeGrip _resizeGrip;
    private Windows.Graphics.PointInt32 _resizeStartCursor;
    private bool _resizeAnchorCenter;

    private Microsoft.UI.Xaml.Media.Animation.Storyboard? _meetingHaloStoryboard;

    /// <summary>
    /// The idle invitation (macOS <c>StartMeetingHalo</c>): only before a meeting starts,
    /// never while hovered, and never under reduced motion.
    /// </summary>
    private Microsoft.UI.Xaml.Media.Animation.Storyboard? _stopCountdownStoryboard;
    private DispatcherTimer? _stopRingTimer;
    private System.Diagnostics.Stopwatch? _stopRingStopwatch;

    // ── Cleanup ──────────────────────────────────────────────

    private void Window_Closed(object sender, WindowEventArgs args)
    {
        _closed = true;
        EventBus.Shared.OnReplyRoutingNotice -= OnReplyRoutingNotice;
        AppPreferences.Shared.PropertyChanged -= OnReplyModePreferenceChanged;
        AreaCaptureService.Shared.Changed -= OnAreaCaptureChanged;
        StopHeightAnimation();
        StopTranscriptLayoutMotion();
        _teleprompterTimer?.Stop();
        _teleprompterTimer = null;

        ViewModel.Dispose();
        ViewModel.PropertyChanged -= OnViewModelPropertyChanged;
        ViewModel.ExpansionChanged -= OnExpansionChanged;
        _screenCapture.PropertyChanged -= OnScreenCapturePropertyChanged;
        _screenCapture.NoMeetingRefused -= OnNoMeetingRefused;
        _screenCapture.FocusRequested -= FocusCapturePanel;
        _screenCapture.TabCycleRequested -= CycleCapturePanelTab;
        _screenCapture.ScrollRequested -= ScrollCapturePanel;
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
            case nameof(AppPreferences.OverlayAppearance):
                ApplyOverlayAppearance();
                break;
            case nameof(AppPreferences.OverlayLayoutStyle):
                ApplyLayoutStyle();
                break;
            case nameof(AppPreferences.OverlaySizePreset):
                ApplyPreferredWidth();
                UpdateControlBarDensity();
                break;
            case nameof(AppPreferences.StealthMode):
                // Apply stealth (hide from screen capture) live as the user toggles in Settings.
                WindowStealthManager.Apply(this, AppPreferences.Shared.StealthMode && !RuntimeLaunchOptions.ReviewUI);
                ApplyStealthRim();
                break;
            case nameof(AppPreferences.TeleprompterMode):
                UpdateTeleprompterTimer();
                break;
        }
    }

    /// <summary>
    /// Keep every rounded glass layer on the same radius as the window's current shape.
    /// The blur pane is a composition visual, so it needs its radius set explicitly rather
    /// than inheriting a XAML CornerRadius.
    /// </summary>
    /// <summary>
    /// The radius DWM rounds an opaque window to. Not configurable by any API, so it is
    /// mirrored here as a constant; the XAML scrim must agree with it or the acrylic shows
    /// through as untinted wedges in the corners.
    /// </summary>
    private const int DwmShellCornerRadius = 8;

    private static bool IsLayoutPreview => RuntimeLaunchOptions.LayoutPreview || RuntimeLaunchOptions.ReportPreview || RuntimeLaunchOptions.CapturePreview;
}
