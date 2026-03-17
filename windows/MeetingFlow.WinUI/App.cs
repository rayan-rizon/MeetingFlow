using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using MeetingFlow.WinUI.Views;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using TaskbarIcon = H.NotifyIcon.TaskbarIcon;

namespace MeetingFlow.WinUI;

/// <summary>
/// WinUI 3 composition root and tray-first application shell.
/// Full parity with WPF App.xaml.cs: tray icon, hotkeys, overlay, settings, auth.
/// </summary>
public sealed class App : Application
{
    // ── Windows ──────────────────────────────────────────────
    private OverlayWindow? _overlayWindow;
    private SettingsWindow? _settingsWindow;
    private AuthWindow? _authWindow;

    // ── ViewModels ────────────────────────────────────────────
    private AuthViewModel? _authViewModel;

    // ── Services ──────────────────────────────────────────────
    private HotkeyService? _hotkeys;
    private TaskbarIcon? _trayIcon;
    private DispatcherQueue? _dispatcherQueue;

    public App()
    {
        // Required for pure C# WinUI 3 without App.xaml
        this.Resources.MergedDictionaries.Add(new Microsoft.UI.Xaml.Controls.XamlControlsResources());
    }

    public static App? Current => (App?)Application.Current;

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        _dispatcherQueue = DispatcherQueue.GetForCurrentThread();

        // Initialize logger
        AppLogger.Initialize();

        // Wire global exception handler
        UnhandledException += (_, e) =>
        {
            AppLogger.Core.Error("Unhandled exception", e.Exception);
            e.Handled = true;
        };

        // Compose services and windows
        ComposeRuntime();

        // Show onboarding if first run
        if (!AppPreferences.Shared.OnboardingComplete)
        {
            var onboarding = new OnboardingWindow();
            onboarding.Activate();
            onboarding.Closed += (_, _) =>
            {
                AppPreferences.Shared.OnboardingComplete = true;
                ShowOverlay();
                SetupTray();
                SetupHotkeys();
            };
            return;
        }

        ShowOverlay();
        SetupTray();
    }

    // ── Composition ───────────────────────────────────────────
    private void ComposeRuntime()
    {
        _authViewModel = new AuthViewModel();
        _authViewModel.CloseRequested += () => _authWindow?.Close();

        EventBus.Shared.OnSessionEvent += HandleSessionEvent;
        SupabaseService.Shared.PropertyChanged += HandleSupabaseStateChanged;

        AppPreferences.Shared.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(AppPreferences.StealthMode))
            {
                _dispatcherQueue?.TryEnqueue(() =>
                {
                    if (_overlayWindow is not null)
                        WindowStealthManager.Apply(_overlayWindow, AppPreferences.Shared.StealthMode);
                });
            }
        };

        // Subscribe to auth open events from settings/elsewhere
        EventBus.Shared.OnOpenAuthRequested += () => _dispatcherQueue?.TryEnqueue(ShowAuthWindow);
    }

    // ── Show Overlay ──────────────────────────────────────────
    private void ShowOverlay()
    {
        if (_overlayWindow is null)
        {
            _overlayWindow = new OverlayWindow();
            _overlayWindow.Closed += (_, _) =>
            {
                _overlayWindow = null;
                SetupHotkeys(); // re-register is a no-op if null
            };
            _overlayWindow.Activate();
        }
        else
        {
            _overlayWindow.Activate();
        }

        SetupHotkeys();
    }

    private void ToggleOverlay()
    {
        _dispatcherQueue?.TryEnqueue(() =>
        {
            if (_overlayWindow is null)
            {
                ShowOverlay();
                return;
            }

            // WinUI 3 doesn't support Hide/Show on Window directly — use AppWindow
            var appWindow = _overlayWindow.AppWindow;
            if (appWindow?.IsVisible == true)
                appWindow.Hide();
            else
                appWindow?.Show();
        });
    }

    // ── System Tray (H.NotifyIcon.WinUI) ─────────────────────
    private void SetupTray()
    {
        _trayIcon = new TaskbarIcon
        {
            ToolTipText = "Meeting Flow",
            IconSource = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage(
                new Uri("ms-appx:///Assets/AppIcon.ico"))
        };

        // Build tray context menu as WinUI MenuFlyout
        var menu = new MenuFlyout();

        var statsItem = new MenuFlyoutItem { Text = "Questions: 0" };
        menu.Items.Add(statsItem);
        menu.Items.Add(new MenuFlyoutSeparator());

        var toggleItem = new MenuFlyoutItem { Text = "Show Overlay" };
        toggleItem.Click += (_, _) => ToggleOverlay();
        menu.Items.Add(toggleItem);

        var settingsItem = new MenuFlyoutItem { Text = "Settings..." };
        settingsItem.Click += (_, _) => _dispatcherQueue?.TryEnqueue(ShowSettingsWindow);
        menu.Items.Add(settingsItem);

        menu.Items.Add(new MenuFlyoutSeparator());

        var authItem = new MenuFlyoutItem
        {
            Text = SupabaseService.Shared.IsAuthenticated ? "Sign Out" : "Sign In..."
        };
        authItem.Click += (_, _) => _dispatcherQueue?.TryEnqueue(ToggleAuth);
        menu.Items.Add(authItem);

        menu.Items.Add(new MenuFlyoutSeparator());

        var quitItem = new MenuFlyoutItem { Text = "Quit Meeting Flow" };
        quitItem.Click += (_, _) => _dispatcherQueue?.TryEnqueue(() => Exit());
        menu.Items.Add(quitItem);

        _trayIcon.ContextMenuMode = H.NotifyIcon.ContextMenuMode.PopupMenu;
        _trayIcon.TrayPopup = menu;

        // Left-click toggles overlay
        _trayIcon.TrayLeftMouseDown += (_, _) => ToggleOverlay();

        // Update stats when responses come in
        EventBus.Shared.OnResponseComplete += _ =>
            _dispatcherQueue?.TryEnqueue(() => statsItem.Text = $"Questions answered this session");

        // Update auth label on auth changes
        SupabaseService.Shared.PropertyChanged += (_, _) =>
            _dispatcherQueue?.TryEnqueue(() =>
                authItem.Text = SupabaseService.Shared.IsAuthenticated ? "Sign Out" : "Sign In...");
    }

    // ── Hotkeys ───────────────────────────────────────────────
    private void SetupHotkeys()
    {
        if (_overlayWindow is null || _hotkeys is not null) return;

        _hotkeys = new HotkeyService();
        _hotkeys.Initialize(_overlayWindow);
        _hotkeys.OnToggleOverlay += ToggleOverlay;
        _hotkeys.OnMoveOverlay += dir =>
            _dispatcherQueue?.TryEnqueue(() => MoveOverlay(dir));
        _hotkeys.OnNextResponse += () =>
            _dispatcherQueue?.TryEnqueue(() =>
                _overlayWindow?.ViewModel.NextResponseCommand.Execute(null));
        _hotkeys.OnPrevResponse += () =>
            _dispatcherQueue?.TryEnqueue(() =>
                _overlayWindow?.ViewModel.PrevResponseCommand.Execute(null));
        _hotkeys.OnNewSession += () =>
            _dispatcherQueue?.TryEnqueue(() =>
                _overlayWindow?.ViewModel.ClearHistoryCommand.Execute(null));
        _hotkeys.OnCaptureScreen += () =>
            _dispatcherQueue?.TryEnqueue(() =>
                EventBus.Shared.PublishScreenCaptureRequested());
    }

    private void MoveOverlay(int direction)
    {
        if (_overlayWindow is null) return;
        const double step = 40.0;
        var appWindow = _overlayWindow.AppWindow;
        if (appWindow is null) return;

        var pos = appWindow.Position;
        var (x, y) = (pos.X, pos.Y);
        switch (direction)
        {
            case HotkeyService.HotkeyMoveLeft:  x -= (int)step; break;
            case HotkeyService.HotkeyMoveRight: x += (int)step; break;
            case HotkeyService.HotkeyMoveUp:    y -= (int)step; break;
            case HotkeyService.HotkeyMoveDown:  y += (int)step; break;
        }
        appWindow.Move(new Windows.Graphics.PointInt32(x, y));
    }

    // ── Auth ──────────────────────────────────────────────────
    public void ShowAuthWindow()
    {
        if (_authWindow is null)
        {
            _authWindow = new AuthWindow();
            _authWindow.Closed += (_, _) => _authWindow = null;
        }
        _authWindow.Activate();
    }

    private void ToggleAuth()
    {
        if (SupabaseService.Shared.IsAuthenticated)
        {
            _ = SupabaseService.Shared.SignOutAsync();
            return;
        }
        ShowAuthWindow();
    }

    // ── Settings ──────────────────────────────────────────────
    public void ShowSettingsWindow(int tabIndex = 0)
    {
        if (_settingsWindow is null)
        {
            _settingsWindow = new SettingsWindow();
            _settingsWindow.Closed += (_, _) => _settingsWindow = null;
        }
        _settingsWindow.SelectTab(tabIndex);
        _settingsWindow.Activate();
    }

    // ── Event Handlers ────────────────────────────────────────
    private void HandleSessionEvent(MeetingFlow.WinUI.Services.SessionEvent evt)
    {
        AppLogger.Core.Info($"Session event: {evt.Type}");
    }

    private async void HandleSupabaseStateChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (!string.IsNullOrEmpty(e.PropertyName) &&
            e.PropertyName != nameof(SupabaseService.IsAuthenticated) &&
            e.PropertyName != nameof(SupabaseService.CurrentUser))
            return;

        await Task.CompletedTask; // Placeholder — refresh subscription in future

        if (SupabaseService.Shared.IsAuthenticated)
        {
            _dispatcherQueue?.TryEnqueue(() => _authWindow?.Close());
        }
    }

    // ── Cleanup ───────────────────────────────────────────────
    private void Exit()
    {
        _hotkeys?.Dispose();
        _trayIcon?.Dispose();
        _overlayWindow?.Close();
        _settingsWindow?.Close();
        _authWindow?.Close();
        AppLogger.Shutdown();
        Environment.Exit(0);
    }
}
