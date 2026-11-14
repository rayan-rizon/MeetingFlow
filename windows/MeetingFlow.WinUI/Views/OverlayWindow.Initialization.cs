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
            SetLogicalWindowSize(CompactBarWidth, OverlayLayoutPolicy.CollapsedHeight(false, ViewModel.ShowBanner, IsRefinedLayout));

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

    private void ApplyInitialInteractionPreferences()
    {
        // ── Stealth mode ──
        if (AppPreferences.Shared.StealthMode && !RuntimeLaunchOptions.ReviewUI)
            WindowStealthManager.Apply(this, true);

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

    private void ConfigureLayoutPreview()
    {
        if (IsLayoutPreview)
        {
            Title = "Meeting Flow — layout preview";
            MainContainer.Loaded += (_, _) => DispatcherQueue.TryEnqueue(() =>
            {
                ViewModel.LoadLayoutPreview(RuntimeLaunchOptions.ReportPreview);
                if (RuntimeLaunchOptions.VerifyStealthPopovers) _ = VerifyStealthPopoversAsync();
                if (!RuntimeLaunchOptions.CapturePreview) return;
                CodePanel.SetAnalysis(new CodeAnalysisResult
                {
                    ContainsCode = true, WarrantsSolutionCall = true, ScreenKind = "code",
                    Headline = "Linear search", ProblemStatement = "Find the first matching item.",
                    Language = "Python", ExtractedCode = "items = [3, 5, 8]\ntarget = 5",
                });
                CodePanel.SetSolution("Linear search", "def find(items, target):\n    for index, item in enumerate(items):\n        if item == target:\n            return index\n    return -1", "Time: O(n)   Space: O(1)",
                    "Scan from left to right and return the first matching index. If no item matches, return -1.", "O(n)", "O(1)");
                ViewModel.ShowCodePanel = true;
            });
        }

    }
}
