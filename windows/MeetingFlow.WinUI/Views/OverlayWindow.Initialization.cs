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


public sealed partial class OverlayWindow
{
    private void InitializeOverlayControls()
    {
        // The ticker trims to its own width, so it re-fits when that changes.
        TranscriptTickerButton.SizeChanged += (_, _) => RenderTranscriptTicker();
        TranscriptTickerText.ActualThemeChanged += (_, _) => RenderTranscriptTicker();
        StyleComposerButtons();
        SetComposerFocused(false);
        MainContainer.SizeChanged += (_, _) =>
        {
            if (!_isAnimatingHeight && Math.Abs(MainContainer.ActualHeight - AppWindow.Size.Height / RasterizationScale) < SurfaceSettleTolerance)
                _animatedSurfaceHeight = null;
            ApplyPanelCornerRadius(CurrentCornerRadius);
        };
        RootGrid.DataContext = ViewModel;
        UpdateTranscriptLayoutButton();
        RenderTranscriptTicker();
        // Ctrl+N starts a new session while the overlay has focus. It used to be a global
        // hotkey, which took "New" away from every other app.
        var newSession = new KeyboardAccelerator { Key = Windows.System.VirtualKey.N, Modifiers = Windows.System.VirtualKeyModifiers.Control };
        newSession.Invoked += (_, args) =>
        {
            if (ViewModel.ClearHistoryCommand.CanExecute(null)) ViewModel.ClearHistoryCommand.Execute(null);
            args.Handled = true;
        };
        RootGrid.KeyboardAccelerators.Add(newSession);
        InitializeTranscriptSearchShortcut();
        EventBus.Shared.OnReplyRoutingNotice += OnReplyRoutingNotice;
        AppPreferences.Shared.PropertyChanged += OnReplyModePreferenceChanged;
        AreaCaptureService.Shared.Changed += OnAreaCaptureChanged;
        ApplyReplyMode();
        UpdateComposer();
        // Undo countdown: the bar drains over the same 5 s the view model keeps Undo alive.
        UndoToast.RegisterPropertyChangedCallback(UIElement.VisibilityProperty, (_, _) => StartUndoCountdown());
        SeparateToolbarFlyout(ProfileChipButton);
        SeparateToolbarFlyout(SettingsGearButton);
        // The capture options open from the header like the other toolbar popovers.
        SeparateToolbarFlyout(CaptureOptionsButton);
        StealthWindowSweeper.ProtectFlyout(QuickSettingsFlyout);

    }

    private void InitializeTranscriptSearchShortcut()
    {
        // Mac retains internal transcript search for verification, without a
        // public overlay search entry point. Keep this accelerator review-only.
        if (!RuntimeLaunchOptions.ReviewUI) return;
        var search = new KeyboardAccelerator
        {
            Key = Windows.System.VirtualKey.F,
            Modifiers = Windows.System.VirtualKeyModifiers.Control,
        };
        search.Invoked += (_, args) =>
        {
            if (!ViewModel.HasTranscriptContent) return;
            ViewModel.IsExpanded = true;
            ViewModel.ToggleSearchCommand.Execute(null);
            if (ViewModel.IsSearching)
                DispatcherQueue.TryEnqueue(() => SearchBox.Focus(FocusState.Keyboard));
            args.Handled = true;
        };
        RootGrid.KeyboardAccelerators.Add(search);
    }

    private void ObserveWindowActivation()
    {
        // Picks up plan changes made on the website or another device.
        Activated += async (_, e) =>
        {
            if (e.WindowActivationState == WindowActivationState.Deactivated) return;
            App.Current?.RefreshShortcutConflictsIfIdle();
            try { await SubscriptionService.Shared.RefreshIfStaleAsync(TimeSpan.FromSeconds(60)); }
            catch (Exception ex) { AppLogger.Net.Warning($"Activation refresh failed: {ex.Message}"); }
        };

    }

    private IntPtr ConfigureNativeWindow()
    {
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
        if (!RuntimeLaunchOptions.ReviewUI)
            WindowHelper.SetToolWindow(this);

        // ── Always on top (macOS .floating window level) ──
        WindowHelper.SetTopmost(this, true);

        // ── Strip ALL window chrome (macOS NSPanel.borderless parity) ──
        // OverlappedPresenter.SetBorderAndTitleBar leaves a 1–2 px DWM rectangle
        // around the rounded XAML pill. Converting the HWND to WS_POPUP removes
        // every pixel of OS chrome so the XAML Border alone defines the shape.
        WindowHelper.MakeBorderlessPopup(this);

        // WinUI owns the desktop-acrylic brush and its compositor lifecycle.
        // Native shaping confines the material to the source capsule bounds.
        _hasShapedBackdrop = WindowHelper.ApplyShapedAcrylicBackdrop(this, CurrentCornerRadius, ThemeManager.OverlayIsDark);
        _isSurfaceTransparent = WindowHelper.EnablePerPixelAlpha(this);
        if (_isSurfaceTransparent) WindowHelper.ClearWindowShapeToXaml(this);

        AppLogger.UI.Info(
            $"Overlay surface: transparent={_isSurfaceTransparent} acrylic={_hasShapedBackdrop} " +
            $"({WindowHelper.BackdropDiagnostic}); theme pref='{AppPreferences.Shared.Theme}' " +
            $"windowsDark={ThemeManager.IsWindowsDark} resolvedDark={ThemeManager.OverlayIsDark}");

        return hwnd;
    }

    private void RestoreInitialWindowState()
    {
        // ── Start compact: ControlBar only (~56px), minimum width 540 ──
        var savedHeight = ResolveExpandedHeight();
        if (ViewModel.IsBarMinimized && !ViewModel.IsExpanded)
            SetLogicalWindowSize(MinimizedBarWidth, MinimizedBarHeight);
        else if (ViewModel.IsExpanded)
            // One column is fixed at the macOS width whatever width the user saved for two columns.
            SetLogicalWindowSize(ExpandedTargetWidth, savedHeight);
        else
            SetLogicalWindowSize(CompactBarWidth, CollapsedBarHeight(false));

        // OverlayContentBorder visibility is code-driven (see OnExpansionChanged).
        OverlayContentBorder.Visibility = ViewModel.IsExpanded && !ViewModel.ShowMeetingReport
            ? Visibility.Visible
            : Visibility.Collapsed;

        // Position at top-center of the primary display (macOS:
        //   xPos = screenFrame.origin.x + (screenFrame.width - width) / 2
        //   yPos = screenFrame.maxY - height - 20
        // — the WinUI Y-axis is top-down so we just offset 20pt from the top).
        PositionWindowAtTopCenter();

        ApplyInitialInteractionPreferences();
    }

    private bool _initialStealthPending;

    private void ApplyInitialInteractionPreferences()
    {
        // Defer SetWindowDisplayAffinity until MainContainer.Loaded (after Activate + DWM blur
        // setup), keeping the window cloaked in the meantime so no frame leaks to screen shares
        // and DWM does not lock an opaque white surface onto the unactivated Win32 window.
        if (AppPreferences.Shared.StealthMode && !RuntimeLaunchOptions.ReviewUI)
        {
            _initialStealthPending = true;
            WindowHelper.SetCloaked(this, true);
        }

        // ── Click-through ──
        if (AppPreferences.Shared.ClickThrough)
            WindowHelper.SetClickThrough(this, true);

    }

    private void WireCapturePanel()
    {
        // ── Screen-capture → code panel wiring (macOS CodePanelView parity) ──
        // ScreenCaptureViewModel runs the capture→analyze→solve pipeline; mirror its
        // results into the overlay's CodePanelView and toggle ShowCodePanel.
        _screenCapture.PropertyChanged += OnScreenCapturePropertyChanged;
        _screenCapture.NoMeetingRefused += OnNoMeetingRefused;
        _screenCapture.FocusRequested += FocusCapturePanel;
        _screenCapture.TabCycleRequested += CycleCapturePanelTab;
        _screenCapture.ScrollRequested += ScrollCapturePanel;
        CodePanel.DismissRequested += (_, _) => _screenCapture.DismissCodePanel(announce: true);
        CodePanel.WantedHeightChanged += (_, _) => FitWindowToCodePanel();
        _screenCapture.ClosedWithReadingKept += () =>
            ViewModel.ShowShortcutFeedback($"{ShortcutCatalog.Label("lastCapture")} to reopen", "\uE8A7");
        CodePanel.RerunExamplesRequested += (_, _) => _ = _screenCapture.RerunExamplesAsync();
        CodePanel.RetryRequested += (_, _) => _ = _screenCapture.BeginCaptureAsync(stackOnly: false);
        CodePanel.RecaptureRequested += (_, _) => _ = _screenCapture.RecaptureLastAsync();
        CodePanel.RegenerateRequested += async (_, _) => await _screenCapture.RegenerateSolutionAsync();
        CodePanel.FollowUpRequested += (_, position) => _ = _screenCapture.RunFollowUpAsync(position);
        CodePanel.PreviousCaptureRequested += (_, _) => _screenCapture.ShowPreviousCapture();
        CodePanel.NextCaptureRequested += (_, _) => _screenCapture.ShowNextCapture();
        CodePanel.LanguageChosen += (_, language) => _ = _screenCapture.SetSolutionLanguageAsync(language);
        CodePanel.TypingModeToggled += (_, _) => _screenCapture.ToggleTypingMode();
        CodePanel.StopRequested += (_, _) => _screenCapture.CancelWork();
        CodePanel.ScrollStepRequested += (_, step) => _screenCapture.Scroll(step);
        CodePanel.KeyboardStateChanged += (_, hasKeyboard) => _screenCapture.PanelHasKeyboard = hasKeyboard;
        CodePanel.SetLanguageChoices(ScreenCaptureViewModel.LanguageChoices);
        // The panel only holds the keyboard while this window is active.
        Activated += (_, e) =>
        {
            if (e.WindowActivationState == WindowActivationState.Deactivated) CodePanel.DisarmKeyboard();
        };

    }

    private void WireResizeHandles()
    {
        // ── Resize handle cursor feedback ──
        ResizeHandle.PointerEntered += (_, _) => ResizeHandle.Opacity = 1.0;
        ResizeHandle.PointerExited += (_, _) => ResizeHandle.Opacity = 0.6;
        ResizeHandle.Opacity = 0.6;
        ResizeHandle.PointerPressed += ResizeHandle_PointerPressed;
        ResizeHandle.PointerMoved += ResizeHandle_PointerMoved;
        ResizeHandle.PointerReleased += ResizeHandle_PointerReleased;
        ResizeHandle.PointerCanceled += (s, e) => EndResize(ResizeHandle, e);
        ResizeEdgeLeft.PointerPressed += ResizeEdgeLeft_PointerPressed;
        ResizeEdgeLeft.PointerMoved += ResizeEdgeLeft_PointerMoved;
        ResizeEdgeLeft.PointerReleased += ResizeEdgeLeft_PointerReleased;
        ResizeEdgeLeft.PointerCanceled += (s, e) => EndResize(ResizeEdgeLeft, e);
        ResizeEdgeRight.PointerPressed += ResizeEdgeRight_PointerPressed;
        ResizeEdgeRight.PointerMoved += ResizeEdgeRight_PointerMoved;
        ResizeEdgeRight.PointerReleased += ResizeEdgeRight_PointerReleased;
        ResizeEdgeRight.PointerCanceled += (s, e) => EndResize(ResizeEdgeRight, e);
        UpdateResizeEdges();

    }

    private void WireWindowDragging()
    {
        // ── Register control bar as non-client draggable caption region ──
        // This uses InputNonClientPointerSource (WinAppSDK 1.3+) which is more
        // reliable than WM_NCLBUTTONDOWN especially with extended title bar.
        MainContainer.Loaded += (_, _) => RefreshDragRegion();
        // The capture panel's visibility is code-driven (it animates in and out); apply the starting state.
        SetPresenceInitial(CodePanelHost, ViewModel.ShowCodePanel);
        SetPresenceInitial(FeedbackBanners, ViewModel.ShowBanner);
        this.SizeChanged += (_, _) => RefreshDragRegion();
        ControlBarDragArea.PointerPressed += ControlBarDragArea_PointerPressed;
        ControlBarDragArea.PointerMoved += ControlBarDragArea_PointerMoved;
        ControlBarDragArea.PointerReleased += ControlBarDragArea_PointerReleased;
        ControlBarDragArea.PointerCanceled += ControlBarDragArea_PointerCanceled;
        ControlBarDragArea.PointerCaptureLost += ControlBarDragArea_PointerCaptureLost;
        // The transcript header is a title bar too: it drags the same window.
        TranscriptHeaderDragArea.PointerPressed += ControlBarDragArea_PointerPressed;
        TranscriptHeaderDragArea.PointerMoved += ControlBarDragArea_PointerMoved;
        TranscriptHeaderDragArea.PointerReleased += ControlBarDragArea_PointerReleased;
        TranscriptHeaderDragArea.PointerCanceled += ControlBarDragArea_PointerCanceled;
        TranscriptHeaderDragArea.PointerCaptureLost += ControlBarDragArea_PointerCaptureLost;
        // The answer card's header row drags the window too (empty space only: buttons keep their clicks).
        // The floating pill's blur mask follows the pill as it grows and shrinks with its buttons.
        ExpandedBar.SizeChanged += (_, _) => { if (_floatingPillApplied) UpdateFloatingBackdrop(true); };
        ResponseHeaderDragArea.PointerPressed += ControlBarDragArea_PointerPressed;
        ResponseHeaderDragArea.PointerMoved += ControlBarDragArea_PointerMoved;
        ResponseHeaderDragArea.PointerReleased += ControlBarDragArea_PointerReleased;
        ResponseHeaderDragArea.PointerCanceled += ControlBarDragArea_PointerCanceled;
        ResponseHeaderDragArea.PointerCaptureLost += ControlBarDragArea_PointerCaptureLost;

    }

    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _reviewCycleTimer;
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _reviewBannerTimer;

    /// <summary><c>--capture-state=capturing|reading|error|unreadable|empty|keys</c> (review builds): shows one transient panel state, for comparing with macOS.</summary>
    private void ApplyReviewCaptureState()
    {
        var arg = Environment.GetCommandLineArgs().FirstOrDefault(a => a.StartsWith("--capture-state=", StringComparison.OrdinalIgnoreCase));
        if (arg is null) return;
        switch (arg[16..].ToLowerInvariant())
        {
            case "capturing": CodePanel.Clear(); CodePanel.AnalysisStatusText = "Capturing…"; CodePanel.IsAnalyzing = true; break;
            case "reading": CodePanel.Clear(); CodePanel.AnalysisStatusText = "Reading the screen…"; CodePanel.IsAnalyzing = true; break;
            case "error": CodePanel.Clear(); CodePanel.SetError("The capture could not be read. Check that the window is visible and try again."); break;
            case "unreadable": CodePanel.Clear(); CodePanel.SetAnalysis(new CodeAnalysisResult { ScreenKind = "" }); break;
            case "empty": CodePanel.Clear(); break;
            case "keys": CodePanel.ArmKeyboard(); break;
            case "diagram":
                // The macOS `seed-capture?kind=diagram` sample, with its Poke holes note and a 3/3 pager.
                CodePanel.Clear();
                CodePanel.SetAnalysis(new CodeAnalysisResult
                {
                    ScreenKind = "diagram", Headline = "Checkout flow routes every order through Kafka",
                    KeyPoints = new[]
                    {
                        "API Gateway → Order Service: create order", "Order Service → Kafka: order.created event", "Kafka → Billing: charge the card",
                        "Billing → Postgres: write invoice", "Order Service → Redis: idempotency key",
                    },
                    Say = "Billing is asynchronous here — the order is accepted before the card is charged.",
                    Ask = "What does the customer see if Billing fails after the order is accepted?",
                    WatchOut = "No retry or dead-letter path is drawn for failed charges",
                });
                CodePanel.SetSource("Debug sample · diagram");
                CodePanel.SetNote(new ViewModels.CaptureNote("Poke holes", "- No dead-letter queue: a failed charge has nowhere to go.\n- Redis holds the idempotency key, but nothing says how long it lives.\n- Postgres is written only by Billing; refunds have no path.", false));
                CodePanel.SetFollowUps(new[] { "Likely follow-ups", "Explain simply", "Poke holes" });
                CodePanel.SetHistory("3/3", true, false);
                break;
            case "chart":
                CodePanel.Clear();
                CodePanel.SetAnalysis(new CodeAnalysisResult
                {
                    ScreenKind = "chart", Headline = "Weekly signups fell 31% after the pricing change",
                    KeyPoints = new[] { "Signups 1,240 in week 12, 860 in week 14", "Pricing change marked at week 13", "Paid conversion rose from 3.1% to 4.4%", "Lowest week: 812 (week 15)" },
                    Say = "Signups dropped about 31% after the price change, but conversion to paid went up from 3.1% to 4.4%.",
                    Ask = "Is revenue per new signup up enough to cover the 380 fewer signups a week?",
                    WatchOut = "Only five weeks after the change are shown",
                });
                CodePanel.SetSource("Debug sample · chart");
                CodePanel.SetNote(new ViewModels.CaptureNote("What to say", "- Signups fell from 1,240 to 860 a week, but paid conversion rose to 4.4%.\n- Net paid signups went from about 38 to 38 a week — flat, not down.\n- I'd want two more weeks before calling it a loss.", false));
                CodePanel.SetFollowUps(new[] { "What to say", "Questions to ask", "Poke holes" });
                break;
        }
    }

    private void ConfigureLayoutPreview()
    {
        if (IsLayoutPreview)
        {
            Title = "Meeting Flow — layout preview";
            MainContainer.Loaded += (_, _) => DispatcherQueue.TryEnqueue(() =>
            {
                ViewModel.LoadLayoutPreview(RuntimeLaunchOptions.ReportPreview);
                // Review builds: show a banner 4 s in and clear it 4 s later, so its arrival and departure can be sampled.
                if (Environment.GetCommandLineArgs().Contains("--cycle-banner", StringComparer.OrdinalIgnoreCase))
                {
                    var banner = _reviewBannerTimer = DispatcherQueue.CreateTimer();
                    banner.Interval = TimeSpan.FromSeconds(4);
                    banner.Tick += (_, _) => ViewModel.ErrorMessage = string.IsNullOrEmpty(ViewModel.ErrorMessage) ? "Preview banner: the answer service is unreachable." : string.Empty;
                    banner.Start();
                }
                if (RuntimeLaunchOptions.VerifyStealthPopovers) _ = VerifyStealthPopoversAsync();
                if (!RuntimeLaunchOptions.CapturePreview) return;
                // The same sample as macOS `meetingflow://debug/seed-capture` (DebugCaptureSamples.codeReading / codeSolution),
                // so the two panels can be compared screenshot to screenshot.
                CodePanel.SetAnalysis(new CodeAnalysisResult
                {
                    ContainsCode = true, WarrantsSolutionCall = true, ScreenKind = "code", ProblemType = CodeProblemType.Algorithm,
                    Headline = "Merge Intervals problem open in LeetCode",
                    KeyPoints = new[] { "Input is an array of [start, end] pairs", "Overlapping intervals must be merged", "1 <= intervals.length <= 10^4" },
                    Say = "I'd sort by start time, then sweep once and merge anything that overlaps the last kept interval.",
                    ProblemStatement = "Given an array of intervals, merge all overlapping intervals and return the non-overlapping intervals.",
                    Language = "Python", Constraints = "1 <= intervals.length <= 10^4, 0 <= start <= end <= 10^4",
                    Examples = "[[1,3],[2,6],[8,10],[15,18]] -> [[1,6],[8,10],[15,18]] | [[1,4],[4,5]] -> [[1,5]]",
                    ExtractedCode = "class Solution:\n    def merge(self, intervals: List[List[int]]) -> List[List[int]]:",
                });
                CodePanel.SetSolution(new CodeSolution
                {
                    Approach = "Sort the intervals by start, then walk them once: extend the last merged interval when the next one overlaps, otherwise start a new one.",
                    TimeComplexity = "O(n log n)", SpaceComplexity = "O(n)", Language = "Python",
                    Code = "class Solution:\n    def merge(self, intervals: List[List[int]]) -> List[List[int]]:\n        intervals.sort(key=lambda pair: pair[0])\n        merged = [intervals[0]]\n        for start, end in intervals[1:]:\n            if start <= merged[-1][1]:\n                # Touching ends count as overlapping.\n                merged[-1][1] = max(merged[-1][1], end)\n            else:\n                merged.append([start, end])\n        return merged",
                    Checks = new[] { "Example 1: [[1,3],[2,6],[8,10],[15,18]] → [[1,6],[8,10],[15,18]] (expected [[1,6],[8,10],[15,18]]) ✓", "Example 2: [[1,4],[4,5]] → [[1,5]] (expected [[1,5]]) ✓" },
                    PassingChecks = 2,
                    EdgeCases = new[] { "A single interval is returned as it is", "Touching ends like [1,4],[4,5] merge because of <=", "Unsorted input is handled by the sort" },
                    Explanation = "Sorting puts every overlap next to each other.\nOne pass then either extends the last interval or appends a new one.\nEach interval is visited once after the sort.",
                }, Array.Empty<int>(), selectTab: true, isStreaming: false);
                CodePanel.SetFollowUps(new[] { "Optimize", "Brute force first", "Dry run", "Edge cases" });
                ViewModel.ShowCodePanel = true;
                ApplyReviewCaptureState();
                // Review builds: close the panel 4 s in and reopen it 4 s later, so its exit and arrival can be sampled.
                if (Environment.GetCommandLineArgs().Contains("--cycle-capture", StringComparer.OrdinalIgnoreCase))
                {
                    var cycle = _reviewCycleTimer = DispatcherQueue.CreateTimer();
                    cycle.Interval = TimeSpan.FromSeconds(4);
                    cycle.Tick += (_, _) => ViewModel.ShowCodePanel = !ViewModel.ShowCodePanel;
                    cycle.Start();
                }
            });
        }

    }
}
