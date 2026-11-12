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
    private double? _lastNavigationY;
    private int _settingsNavigationVersion;
    private readonly WindowSizeConstraints _windowSizeConstraints;
    public SettingsViewModel ViewModel { get; }


    /// Set by the control bar's "New Profile…" before Settings opens; the
    /// window consumes it once its content can host a dialog.
    public static bool PendingNewProfile { get; set; }

    private bool? _lastSettingsStealthState;

    private bool _entrancePlayed;

    public SettingsWindow()
    {
        ViewModel = new SettingsViewModel();
        this.InitializeComponent();
        InitializeSettingsEventHandlers();

        Title = "Settings — Meeting Flow";

        // Picks up plan changes made on the website or another device.
        Activated += async (_, e) =>
        {
            if (e.WindowActivationState == WindowActivationState.Deactivated) return;
            try { await SubscriptionService.Shared.RefreshIfStaleAsync(TimeSpan.FromSeconds(60)); }
            catch (Exception ex) { AppLogger.Net.Warning($"Activation refresh failed: {ex.Message}"); }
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
        int width = (int)Math.Min(980 * scale, Math.Max(320, workArea.Width - 40));
        int height = (int)Math.Min(740 * scale, Math.Max(320, workArea.Height - 40));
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
            presenter.PreferredMinimumHeight = (int)Math.Ceiling(620 * scale) + frameHeight;
            presenter.PreferredMaximumWidth = (int)Math.Ceiling(1100 * scale) + frameWidth;
            presenter.PreferredMaximumHeight = (int)Math.Ceiling(820 * scale) + frameHeight;
        }

        _windowSizeConstraints = new WindowSizeConstraints(this, 920, 620, 1100, 820);

        // Center on screen
        appWindow.Move(new Windows.Graphics.PointInt32(workArea.X + (workArea.Width - width) / 2,
            workArea.Y + (workArea.Height - height) / 2));

        ViewModel.PropertyChanged += OnViewModelPropertyChanged;
        UpdateResumeHint();
        InitializeUpdateMotion();
        WireAppearanceSliders();
        InitializeSyncCard();
        InitializeShortcuts();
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

        if (e.PropertyName == nameof(SettingsViewModel.IsAnnualBilling))
            DispatcherQueue.TryEnqueue(AnimateBillingSelection);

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
        // macOS SettingsView + ModernSettingsSection parity: deep obsidian window (#111216) +
        // subtle elevated sidebar (#16171C) + recessed dark cards (black@0.35) in dark mode;
        // crisp macOS light window (#F5F5F7) + sidebar (#EBEBEF) + white@0.90 cards in light mode.
        SetSettingsBrush("Bg", palette.Choose(Color.FromArgb(255, 245, 245, 247), Color.FromArgb(245, 17, 18, 22)));
        SetSettingsBrush("SidebarBg", palette.Choose(Color.FromArgb(255, 235, 235, 239), Color.FromArgb(250, 22, 23, 28)));
        SetSettingsBrush("CardBg", palette.Choose(Color.FromArgb(230, 255, 255, 255), Color.FromArgb(89, 0, 0, 0)));
        SetSettingsBrush("CardBorder", palette.Choose(Color.FromArgb(24, 17, 24, 39), Color.FromArgb(31, 255, 255, 255)));
        SetSettingsBrush("TextControlBorderBrush", palette.Choose(Color.FromArgb(31, 17, 24, 39), Color.FromArgb(36, 255, 255, 255)));
        SetSettingsBrush("TextControlBorderBrushPointerOver", palette.Choose(Color.FromArgb(46, 17, 24, 39), Color.FromArgb(51, 255, 255, 255)));
        SetSettingsBrush("TextControlBorderBrushFocused", palette.Choose(Color.FromArgb(66, 17, 24, 39), Color.FromArgb(71, 255, 255, 255)));
        SetSettingsBrush("TextControlBorderBrushDisabled", palette.Choose(Color.FromArgb(18, 17, 24, 39), Color.FromArgb(20, 255, 255, 255)));
        SetSettingsBrush("TextControlElevationBorderBrush", Color.FromArgb(0, 0, 0, 0));
        SetSettingsBrush("TextControlElevationBorderFocusedBrush", Color.FromArgb(0, 0, 0, 0));
        SetSettingsBrush("TextControlBackground", palette.Choose(Color.FromArgb(230, 255, 255, 255), Color.FromArgb(89, 0, 0, 0)));
        SetSettingsBrush("TextControlBackgroundPointerOver", palette.Choose(Color.FromArgb(242, 255, 255, 255), Color.FromArgb(72, 0, 0, 0)));
        SetSettingsBrush("TextControlBackgroundFocused", palette.Choose(Color.FromArgb(250, 255, 255, 255), Color.FromArgb(64, 0, 0, 0)));
        SetSettingsBrush("TextControlBackgroundDisabled", palette.Choose(Color.FromArgb(160, 255, 255, 255), Color.FromArgb(51, 0, 0, 0)));
        SetSettingsBrush("ControlElevationBorderBrush", palette.Choose(Color.FromArgb(31, 17, 24, 39), Color.FromArgb(36, 255, 255, 255)));
        SetSettingsBrush("CircleElevationBorderBrush", palette.Choose(Color.FromArgb(31, 17, 24, 39), Color.FromArgb(36, 255, 255, 255)));
        SetSettingsBrush("ComboBoxBorderBrush", palette.Choose(Color.FromArgb(31, 17, 24, 39), Color.FromArgb(36, 255, 255, 255)));
        SetSettingsBrush("ComboBoxBorderBrushPointerOver", palette.Choose(Color.FromArgb(46, 17, 24, 39), Color.FromArgb(51, 255, 255, 255)));
        SetSettingsBrush("ComboBoxBorderBrushPressed", palette.Choose(Color.FromArgb(66, 17, 24, 39), Color.FromArgb(71, 255, 255, 255)));
        SetSettingsBrush("TextPrimary", palette.Choose(Color.FromArgb(255, 17, 24, 39), Color.FromArgb(255, 245, 245, 247)));
        SetSettingsBrush("TextSecondary", palette.Choose(Color.FromArgb(255, 75, 85, 99), Color.FromArgb(191, 255, 255, 255)));
        SetSettingsBrush("TextMuted", palette.Choose(Color.FromArgb(255, 107, 114, 128), Color.FromArgb(140, 255, 255, 255)));
        SetSettingsBrush("TextDimmed", palette.Choose(Color.FromArgb(255, 107, 114, 128), Color.FromArgb(102, 255, 255, 255)));
        SetSettingsBrush("Divider", palette.Choose(Color.FromArgb(18, 17, 24, 39), Color.FromArgb(26, 255, 255, 255)));
        SetSettingsBrush("SidebarSelected", palette.Choose(Color.FromArgb(24, 17, 24, 39), Color.FromArgb(45, 255, 255, 255)));
        SetSettingsBrush("SidebarSelectedStroke", palette.Choose(Color.FromArgb(10, 17, 24, 39), Color.FromArgb(10, 255, 255, 255)));
        SetSettingsBrush("SidebarHoverFill", palette.Choose(Color.FromArgb(11, 17, 24, 39), Color.FromArgb(11, 255, 255, 255)));
        SetSettingsBrush("SidebarHoverStroke", palette.Choose(Color.FromArgb(18, 17, 24, 39), Color.FromArgb(18, 255, 255, 255)));
        SetSettingsBrush("SidebarFocus", palette.Choose(Color.FromArgb(255, 3, 105, 161), Color.FromArgb(255, 125, 211, 252)));
        ApplySidebarGradients(palette);
        SetSettingsBrush("SidebarAccent", palette.Choose(Color.FromArgb(32, 14, 116, 144), Color.FromArgb(22, 125, 211, 252)));
        SetSettingsBrush("GlassHighlight", palette.Choose(Color.FromArgb(85, 255, 255, 255), Color.FromArgb(38, 255, 255, 255)));
        // Both of these were added as fixed white values and so disappeared in light theme:
        // a white sidebar glyph on a light sidebar, and a white@8% badge on a white card.
        SetSettingsBrush("NavIcon", palette.Choose(Color.FromArgb(230, 55, 65, 81), Color.FromArgb(216, 255, 255, 255)));
        SetSettingsBrush("ValueBadgeBg", palette.Choose(Color.FromArgb(20, 17, 24, 39), Color.FromArgb(20, 255, 255, 255)));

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
