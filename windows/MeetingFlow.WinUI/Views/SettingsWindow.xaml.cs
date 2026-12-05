using System.Threading;
using System.Threading.Tasks;
using System;
using System.ComponentModel;
using System.Linq;
using System.Text;
using UglyToad.PdfPig;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage.Pickers;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

/// <summary>
/// Settings window code-behind — sidebar navigation, Mica, theme.
/// </summary>
public sealed partial class SettingsWindow : Window
{
    private bool _animateNextSettingsTabChange;
    private bool _hasInitializedNavPill;
    private int _settingsNavigationVersion;
    private readonly WindowSizeConstraints _windowSizeConstraints;
    public SettingsViewModel ViewModel { get; }


    /// Set by the control bar's "New Profile…" before Settings opens; the
    /// window consumes it once its content can host a dialog.
    public static bool PendingNewProfile { get; set; }

    private bool? _lastSettingsStealthState;

    public SettingsWindow()
    {
        ViewModel = new SettingsViewModel();
        this.InitializeComponent();
        UiZoom.Attach(this); // the 125% look on low-density displays (UiZoomPolicy)
        // Cloak from the first moment there is a window handle: the resize/move/presenter changes below
        // can otherwise show a blank frame with the DWM open animation before XAML has rendered. The
        // opener (App.ShowSettingsWindow) uncloaks it once the first real frame is ready.
        WindowHelper.SetTransitionsDisabled(this, true);
        WindowHelper.SetCloaked(this, true);
        InitializeSettingsEventHandlers();

        Title = "Settings — Meeting Flow";

        // Picks up plan changes made on the website or another device, and refreshes live offers.
        Activated += async (_, e) =>
        {
            if (e.WindowActivationState == WindowActivationState.Deactivated) return;
            if (ViewModel.SelectedTabIndex == SettingsViewModel.AppearanceTabIndex && _recordingId is null)
                CheckShortcutConflicts();
            try { await SubscriptionService.Shared.RefreshIfStaleAsync(TimeSpan.FromSeconds(60)); }
            catch (Exception ex) { AppLogger.Net.Warning($"Activation refresh failed: {ex.Message}"); }
            try { await PromoOfferCenter.Shared.RefreshIfStaleAsync(TimeSpan.FromSeconds(60)); }
            catch (Exception ex) { AppLogger.Net.Warning($"Offers refresh failed: {ex.Message}"); }
        };
        ExtendsContentIntoTitleBar = true;
        WindowHelper.ApplyDarkWindowChrome(this);
        WindowStealthManager.Apply(this, AppPreferences.Shared.StealthMode);
        AppPreferences.Shared.PropertyChanged += OnAppPreferencesPropertyChanged;
        ThemeManager.Initialize(this);
        RootGrid.ActualThemeChanged += (_, _) => ApplyAdaptiveSettingsTheme();
        SideNav.Loaded += (_, _) =>
        {
            ApplySettingsNavigationTransitions();
            MoveSettingsSelection(animate: false);
        };
        SideNav.AddHandler(UIElement.PointerPressedEvent, new PointerEventHandler(SideNav_PointerPressed), true);
        SideNav.AddHandler(UIElement.PointerReleasedEvent, new PointerEventHandler(SideNav_PointerReleased), true);
        SideNav.AddHandler(UIElement.KeyDownEvent, new KeyEventHandler(SideNav_KeyDown), true);
        RootGrid.SizeChanged += (_, _) => MoveSettingsSelection(animate: false);

        // Current macOS reference: 980×740 logical points.
        var appWindow = Microsoft.UI.Windowing.AppWindow.GetFromWindowId(
            Microsoft.UI.Win32Interop.GetWindowIdFromWindow(
                WinRT.Interop.WindowNative.GetWindowHandle(this)));

        appWindow.TitleBar.ExtendsContentIntoTitleBar = true;
        appWindow.TitleBar.PreferredHeightOption = Microsoft.UI.Windowing.TitleBarHeightOption.Standard;
        appWindow.TitleBar.ButtonBackgroundColor = Microsoft.UI.Colors.Transparent;
        appWindow.TitleBar.ButtonForegroundColor = Color.FromArgb(230, 255, 255, 255);
        appWindow.TitleBar.ButtonHoverBackgroundColor = Color.FromArgb(31, 255, 255, 255);
        appWindow.TitleBar.ButtonHoverForegroundColor = Microsoft.UI.Colors.White;
        appWindow.TitleBar.ButtonPressedBackgroundColor = Color.FromArgb(46, 255, 255, 255);
        appWindow.TitleBar.ButtonPressedForegroundColor = Microsoft.UI.Colors.White;
        appWindow.TitleBar.ButtonInactiveBackgroundColor = Microsoft.UI.Colors.Transparent;
        appWindow.TitleBar.ButtonInactiveForegroundColor = Color.FromArgb(102, 255, 255, 255);

        SystemBackdrop = null;
        ApplyAdaptiveSettingsTheme();
        _meetingsPage = new Controls.MeetingsPage(SettingsBrush, () => WinRT.Interop.WindowNative.GetWindowHandle(this));
        MeetingsHost.Child = _meetingsPage;

        var scale = WindowHelper.GetRasterizationScale(this);
        var display = Microsoft.UI.Windowing.DisplayArea.GetFromWindowId(appWindow.Id,
            Microsoft.UI.Windowing.DisplayAreaFallback.Nearest);
        var workArea = display.WorkArea;
        // macOS: 980 x 740 pt of content under a 28 pt title bar, 768 pt in all. Windows draws the title
        // area inside the client rect, so the client is 980 x 768 and the invisible resize frame comes on top.
        const int TitleBand = 28;
        appWindow.Resize(new Windows.Graphics.SizeInt32((int)(980 * scale), (int)((740 + TitleBand) * scale)));
        int frameW = Math.Max(0, appWindow.Size.Width - appWindow.ClientSize.Width);
        int frameH = Math.Max(0, appWindow.Size.Height - appWindow.ClientSize.Height);
        int width = (int)Math.Min(980 * scale, Math.Max(320, workArea.Width - 40 - frameW)) + frameW;
        int height = (int)Math.Min((740 + TitleBand) * scale, Math.Max(320, workArea.Height - 40 - frameH)) + frameH;
        appWindow.Resize(new Windows.Graphics.SizeInt32(width, height));

        // Hide minimize/maximize, keep close (macOS settings window parity)
        if (appWindow.Presenter is Microsoft.UI.Windowing.OverlappedPresenter presenter)
        {
            presenter.IsMinimizable = false;
            presenter.IsMaximizable = false;
            presenter.IsResizable = true;
            // Match DesktopWindowLayout.settingsMinimum/settingsMaximum in macOS.
            int frameWidth = appWindow.Size.Width - appWindow.ClientSize.Width;
            int frameHeight = appWindow.Size.Height - appWindow.ClientSize.Height;
            presenter.PreferredMinimumWidth = (int)Math.Ceiling(920 * scale) + frameWidth;
            presenter.PreferredMinimumHeight = (int)Math.Ceiling((620 + TitleBand) * scale) + frameHeight;
            presenter.PreferredMaximumWidth = (int)Math.Ceiling(1100 * scale) + frameWidth;
            presenter.PreferredMaximumHeight = (int)Math.Ceiling((820 + TitleBand) * scale) + frameHeight;
        }

        _windowSizeConstraints = new WindowSizeConstraints(this, 920, 620 + TitleBand, 1100, 820 + TitleBand);

        // Center on screen
        appWindow.Move(new Windows.Graphics.PointInt32(workArea.X + (workArea.Width - width) / 2,
            workArea.Y + (workArea.Height - height) / 2));

        ViewModel.PropertyChanged += OnViewModelPropertyChanged;
        UpdateResumeHint();
        InitializeUpdateMotion();
        WireAppearanceSliders();
        InitializeSyncCard();
        InitializeShortcuts();
        InitializePromoOffers();
        this.Closed += Window_Closed;

        // Initialize ComboBox selections once the visual tree is ready. Persona/profile
        // dropdowns are driven via SelectionChanged (not TwoWay x:Bind) to avoid a
        // binding-engine re-entrancy crash when the setter mutates shared state and
        // re-notifies synchronously during SelectionChanged.
        if (this.Content is FrameworkElement root)
            root.Loaded += SettingsRoot_Loaded;
    }

    private bool _initializingSelections;

    public BasicSyncService Sync => BasicSyncService.Shared;

    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _appearancePoll;
    private bool _appearanceHeldByPointer;
    private long _appearanceLastChange;

    // ── Microphone test (macOS parity): a few seconds of level, then stop. ──
    private NAudio.CoreAudioApi.WasapiCapture? _micTest;
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _micTestTimer;
    private bool _micTestHeard;

    // ── Microphone picker ─────────────────────────────────────────────────

    private List<MicrophoneEndpoint> _micPickerDevices = new();
    private bool _fillingMicPicker;

    private MicrophoneRouteWatcher? _audioRouteWatcher;
    private int _audioRouteRefreshPending;

    // ── Speaker test ──────────────────────────────────────────────────────

    private NAudio.Wave.WasapiLoopbackCapture? _speakerTest;
    private NAudio.Wave.WasapiOut? _speakerTone;
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _speakerTestTimer;
    private bool _speakerTestHeard;

    private bool _resumeWindowClosed;

    /// <summary>macOS shows "Paste or upload a résumé to autofill." until there is a résumé to parse.</summary>
    private void UpdateResumeHint() =>
        ResumeHint.Visibility = ViewModel.CanParseProfile ? Visibility.Collapsed : Visibility.Visible;

    private void OnViewModelPropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        HandleUpdateMotion(e.PropertyName);
        if (e.PropertyName is nameof(SettingsViewModel.CanParseProfile) or nameof(SettingsViewModel.ResumeText) or null or "")
            UpdateResumeHint();
        if (e.PropertyName is nameof(SettingsViewModel.ModelOptionItems)
            or nameof(SettingsViewModel.SelectedModel))
        {
            // x:Bind may replace ItemsSource after this notification handler.
            // Select the canonical model after that replacement has completed.
            DispatcherQueue.TryEnqueue(() =>
            {
                _initializingSelections = true;
                try { SelectModelOption(); }
                finally { _initializingSelections = false; }
            });
        }

        if (e.PropertyName is nameof(SettingsViewModel.AnswerFormat) or nameof(SettingsViewModel.SelectedAnswerFormat))
            DispatcherQueue.TryEnqueue(() => AnimateAnswerFormatSelection(animate: true));

        if (e.PropertyName == nameof(SettingsViewModel.IsAnnualBilling))
            DispatcherQueue.TryEnqueue(() => AnimateBillingSelection(animate: true));

        if (e.PropertyName == nameof(SettingsViewModel.SelectedTabIndex))
        {
            // Capture input intent before dispatch. A pointer-up on the old item must
            // not turn a mouse selection into an immediate keyboard-style update.
            bool animatePointerSelection = _animateNextSettingsTabChange;
            int navigationVersion = ++_settingsNavigationVersion;
            DispatcherQueue.TryEnqueue(() =>
            {
                if (navigationVersion == _settingsNavigationVersion)
                    AnimateTabChange(animatePointerSelection);
            });

            // The page appears first; its data fills in on the next idle turn instead of holding the switch up.
            var selected = ViewModel.SelectedTabIndex;
            DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
            {
                if (navigationVersion != _settingsNavigationVersion) return;
                if (selected == SettingsViewModel.HistoryTabIndex) _meetingsPage.Refresh();
                else if (selected == SettingsViewModel.DataPrivacyTabIndex) ViewModel.LoadSessions();
                else if (selected == SettingsViewModel.SubscriptionTabIndex) ViewModel.RefreshSubscriptionCommand.Execute(null);
                else if (selected == SettingsViewModel.AppearanceTabIndex)
                {
                    if (_recordingId is null) CheckShortcutConflicts();
                    ConsumePendingShortcutsFocus();
                }
            });
        }

    }

    private readonly Controls.MeetingsPage _meetingsPage;

    private SolidColorBrush SettingsBrush(string key) =>
        RootGrid.Resources[key] as SolidColorBrush ?? new SolidColorBrush(Microsoft.UI.Colors.Gray);

    private void ApplyAdaptiveSettingsTheme()
    {
        var palette = new SettingsThemePalette(RootGrid.ActualTheme);
        bool isLight = palette.IsLight;
        // macOS SettingsView parity, measured from Mac snapshots. Dark: page #414141, sidebar ~#242426, cards
        // black@0.30. Light: page #EFEFEF, sidebar and 28 pt title band #F7F7F7, divider #E4E4E4, section cards
        // flat (no fill, rim or sheen), fields black@4%, option rows black@2%, ink text black@0.85/0.74.
        var windowBg = palette.Choose(Color.FromArgb(255, 239, 239, 239), Color.FromArgb(255, 65, 65, 65));
        SetSettingsBrush("Bg", windowBg);
        // The very first painted frame (before XAML renders) uses this, so it never flashes white.
        try { WindowHelper.SetFirstFrameBackground(this, windowBg.R, windowBg.G, windowBg.B); } catch { /* cosmetic */ }
        SetSettingsBrush("SidebarBg", palette.Choose(Color.FromArgb(255, 247, 247, 247), Color.FromArgb(255, 36, 36, 38)));
        SetSettingsBrush("CardBg", palette.Choose(Color.FromArgb(10, 0, 0, 0), Color.FromArgb(77, 0, 0, 0)));
        SetSettingsBrush("CardBorder", palette.Choose(Color.FromArgb(0, 0, 0, 0), Color.FromArgb(31, 255, 255, 255)));
        SetSettingsBrush("TextControlBorderBrush", palette.Choose(Color.FromArgb(30, 0, 0, 0), Color.FromArgb(36, 255, 255, 255)));
        SetSettingsBrush("TextControlBorderBrushPointerOver", palette.Choose(Color.FromArgb(46, 0, 0, 0), Color.FromArgb(51, 255, 255, 255)));
        SetSettingsBrush("TextControlBorderBrushFocused", palette.Choose(Color.FromArgb(90, 0, 0, 0), Color.FromArgb(71, 255, 255, 255)));
        SetSettingsBrush("TextControlBorderBrushDisabled", palette.Choose(Color.FromArgb(16, 0, 0, 0), Color.FromArgb(20, 255, 255, 255)));
        SetSettingsBrush("TextControlElevationBorderBrush", Color.FromArgb(0, 0, 0, 0));
        SetSettingsBrush("TextControlElevationBorderFocusedBrush", Color.FromArgb(0, 0, 0, 0));
        SetSettingsBrush("TextControlBackground", palette.Choose(Color.FromArgb(215, 255, 255, 255), Color.FromArgb(20, 255, 255, 255)));
        SetSettingsBrush("TextControlBackgroundPointerOver", palette.Choose(Color.FromArgb(235, 255, 255, 255), Color.FromArgb(26, 255, 255, 255)));
        SetSettingsBrush("TextControlBackgroundFocused", palette.Choose(Color.FromArgb(250, 255, 255, 255), Color.FromArgb(31, 255, 255, 255)));
        SetSettingsBrush("TextControlBackgroundDisabled", palette.Choose(Color.FromArgb(140, 255, 255, 255), Color.FromArgb(51, 0, 0, 0)));
        SetSettingsBrush("ControlElevationBorderBrush", palette.Choose(Color.FromArgb(26, 0, 0, 0), Color.FromArgb(36, 255, 255, 255)));
        SetSettingsBrush("CircleElevationBorderBrush", palette.Choose(Color.FromArgb(26, 0, 0, 0), Color.FromArgb(36, 255, 255, 255)));
        SetSettingsBrush("ComboBoxBorderBrush", palette.Choose(Color.FromArgb(30, 0, 0, 0), Color.FromArgb(36, 255, 255, 255)));
        SetSettingsBrush("ComboBoxBorderBrushPointerOver", palette.Choose(Color.FromArgb(46, 0, 0, 0), Color.FromArgb(51, 255, 255, 255)));
        SetSettingsBrush("ComboBoxBorderBrushPressed", palette.Choose(Color.FromArgb(70, 0, 0, 0), Color.FromArgb(71, 255, 255, 255)));
        SetSettingsBrush("TextPrimary", palette.Choose(Color.FromArgb(255, 36, 36, 36), Color.FromArgb(255, 245, 245, 247)));
        SetSettingsBrush("TextSecondary", palette.Choose(Color.FromArgb(255, 62, 62, 62), Color.FromArgb(191, 255, 255, 255)));
        SetSettingsBrush("TextMuted", palette.Choose(Color.FromArgb(255, 62, 62, 62), Color.FromArgb(189, 255, 255, 255)));
        SetSettingsBrush("TextDimmed", palette.Choose(Color.FromArgb(255, 150, 150, 150), Color.FromArgb(102, 255, 255, 255)));
        SetSettingsBrush("Divider", palette.Choose(Color.FromArgb(30, 0, 0, 0), Color.FromArgb(26, 255, 255, 255)));
        SetSettingsBrush("TitleBandBg", palette.Choose(Color.FromArgb(255, 247, 247, 247), Color.FromArgb(0, 0, 0, 0)));
        SetSettingsBrush("SidebarDivider", palette.Choose(Color.FromArgb(255, 228, 228, 228), Color.FromArgb(31, 255, 255, 255)));
        SetSettingsBrush("AccentRed", palette.Choose(Color.FromArgb(255, 209, 59, 47), Color.FromArgb(255, 248, 113, 113)));
        SetSettingsBrush("SubtleFill", palette.Choose(Color.FromArgb(8, 0, 0, 0), Color.FromArgb(10, 255, 255, 255)));
        SetSettingsBrush("SubtleStroke", palette.Choose(Color.FromArgb(22, 0, 0, 0), Color.FromArgb(20, 255, 255, 255)));
        SetSettingsBrush("PreviewCardBg", palette.Choose(Color.FromArgb(10, 0, 0, 0), Color.FromArgb(56, 0, 0, 0)));
        SetSettingsBrush("PreviewCardBorder", palette.Choose(Color.FromArgb(28, 0, 0, 0), Color.FromArgb(31, 255, 255, 255)));
        SetSettingsBrush("PreviewQuestionBg", palette.Choose(Color.FromArgb(215, 255, 255, 255), Color.FromArgb(23, 255, 255, 255)));
        SetSettingsBrush("PreviewAnswerBg", palette.Choose(Color.FromArgb(240, 255, 255, 255), Color.FromArgb(36, 255, 255, 255)));
        SetSettingsBrush("RowHoverFill", palette.Choose(Color.FromArgb(8, 0, 0, 0), Color.FromArgb(10, 255, 255, 255)));
        SetSettingsBrush("RowPressedFill", palette.Choose(Color.FromArgb(14, 0, 0, 0), Color.FromArgb(16, 255, 255, 255)));
        SetSettingsBrush("SidebarSelected", palette.Choose(Color.FromArgb(215, 255, 255, 255), Color.FromArgb(42, 255, 255, 255)));
        SetSettingsBrush("SidebarSelectedStroke", palette.Choose(Color.FromArgb(20, 0, 0, 0), Color.FromArgb(14, 255, 255, 255)));
        SetSettingsBrush("SidebarHoverFill", palette.Choose(Color.FromArgb(12, 0, 0, 0), Color.FromArgb(15, 255, 255, 255)));
        SetSettingsBrush("SidebarHoverStroke", palette.Choose(Color.FromArgb(18, 0, 0, 0), Color.FromArgb(22, 255, 255, 255)));
        SetSettingsBrush("SidebarFocus", palette.Choose(Color.FromArgb(255, 3, 105, 161), Color.FromArgb(255, 125, 211, 252)));
        ApplySidebarGradients(palette);
        SetSettingsBrush("SidebarAccent", palette.Choose(Color.FromArgb(32, 14, 116, 144), Color.FromArgb(22, 125, 211, 252)));
        SetSettingsBrush("GlassHighlight", palette.Choose(Color.FromArgb(0, 255, 255, 255), Color.FromArgb(38, 255, 255, 255)));
        // Both of these were added as fixed white values and so disappeared in light theme:
        // a white sidebar glyph on a light sidebar, and a white@8% badge on a white card.
        SetSettingsBrush("NavIcon", palette.Choose(Color.FromArgb(255, 98, 98, 98), Color.FromArgb(216, 255, 255, 255)));
        SetSettingsBrush("ValueBadgeBg", palette.Choose(Color.FromArgb(15, 0, 0, 0), Color.FromArgb(20, 255, 255, 255)));

        if (SideNav is not null)
        {
            SetSideNavBrush("ListBoxItemBackgroundSelected", palette.Choose(Color.FromArgb(32, 17, 24, 39), Color.FromArgb(61, 255, 255, 255)));
            SetSideNavBrush("ListBoxItemBackgroundPointerOver", palette.Choose(Color.FromArgb(16, 17, 24, 39), Color.FromArgb(26, 255, 255, 255)));
            SetSideNavBrush("ListBoxItemBackgroundSelectedPointerOver", palette.Choose(Color.FromArgb(42, 17, 24, 39), Color.FromArgb(77, 255, 255, 255)));
        }

        var appWindow = AppWindow;
        if (appWindow is not null)
        {
            Color foreground = palette.Choose(Color.FromArgb(230, 17, 24, 39), Color.FromArgb(230, 255, 255, 255));
            Color hoverBackground = palette.Choose(Color.FromArgb(18, 17, 24, 39), Color.FromArgb(31, 255, 255, 255));
            appWindow.TitleBar.ButtonForegroundColor = foreground;
            appWindow.TitleBar.ButtonHoverBackgroundColor = hoverBackground;
            appWindow.TitleBar.ButtonHoverForegroundColor = palette.Choose(Color.FromArgb(255, 17, 24, 39), Microsoft.UI.Colors.White);
            appWindow.TitleBar.ButtonPressedBackgroundColor = palette.Choose(Color.FromArgb(28, 17, 24, 39), Color.FromArgb(46, 255, 255, 255));
            appWindow.TitleBar.ButtonPressedForegroundColor = appWindow.TitleBar.ButtonHoverForegroundColor;
            appWindow.TitleBar.ButtonInactiveForegroundColor = palette.Choose(Color.FromArgb(128, 17, 24, 39), Color.FromArgb(102, 255, 255, 255));
        }

        WindowHelper.ApplyWindowChrome(this, !isLight);
        WindowHelper.UpdateBackdropTheme(!isLight);
        ViewModel?.RefreshThemePresentation();
        UpdateLayoutStyleCards();
        if (ShortcutsHost is not null && ShortcutsHost.Children.Count > 0)
            RebuildShortcuts();
    }

    private void SetSettingsBrush(string key, Color color)
    {
        if (RootGrid.Resources[key] is SolidColorBrush brush)
        {
            brush.Color = color;
        }
    }

    private void SetSideNavBrush(string key, Color color)
    {
        if (SideNav.Resources[key] is SolidColorBrush brush)
        {
            brush.Color = color;
        }
    }

    private void OnAppPreferencesPropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (_resumeWindowClosed) return;
        if (e.PropertyName is null or "" or nameof(AppPreferences.StealthMode))
        {
            DispatcherQueue.TryEnqueue(() =>
            {
                if (!_resumeWindowClosed)
                {
                    WindowStealthManager.Apply(this, AppPreferences.Shared.StealthMode);
                }
            });
        }
    }

    private void Window_Closed(object sender, WindowEventArgs args)
    {
        AppPreferences.Shared.PropertyChanged -= OnAppPreferencesPropertyChanged;
        _resumeWindowClosed = true;
        StopMicTest();
        EndAppearancePreview();
        DetachSyncCard();
        DetachPromoOffers();
        _windowSizeConstraints.Dispose();
        try
        {
            // Stop ThemeManager from touching this (now-closed) window later — accessing a
            // closed window's .Content throws and broke re-opening Settings.
            ThemeManager.Unregister(this);
            // Dispose the acrylic backdrop controller for this window — without this the
            // compositor target leaks and re-opening Settings shows a blank/no window.
            WindowHelper.DisposeBackdrop(this);
            ViewModel.PropertyChanged -= OnViewModelPropertyChanged;
            ViewModel.Dispose();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to dispose settings window", ex);
        }
    }
}
