using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Threading.Tasks;
using System.Windows;
using Microsoft.Win32;
using Hardcodet.Wpf.TaskbarNotification;
using MeetingFlow.Windows.Services;
using MeetingFlow.Windows.ViewModels;
using MeetingFlow.Windows.Views;

namespace MeetingFlow.Windows;

/// <summary>
/// Windows composition root and tray-first application shell.
/// </summary>
public partial class App : Application
{
    private TaskbarIcon? _trayIcon;
    private OverlayWindow? _overlayWindow;
    private SettingsWindow? _settingsWindow;
    private AuthWindow? _authWindow;
    private HotkeyService? _hotkeys;
    private System.Windows.Controls.MenuItem? _statsItem;
    private System.Windows.Controls.MenuItem? _toggleInterviewItem;
    private System.Windows.Controls.MenuItem? _authItem;

    private CredentialService? _credentials;
    private MeetingSessionService? _session;
    private OverlayViewModel? _overlayViewModel;
    private SettingsViewModel? _settingsViewModel;
    private AuthViewModel? _authViewModel;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);

        ShutdownMode = ShutdownMode.OnExplicitShutdown;
        ThemeManager.ApplyCurrentTheme(Resources);
        SystemEvents.UserPreferenceChanged += HandleUserPreferenceChanged;
        AppLogger.Initialize();
        ComposeRuntime();

        DispatcherUnhandledException += (_, args) => LogCrash(args.Exception);
        AppDomain.CurrentDomain.UnhandledException += (_, args) => LogCrash(args.ExceptionObject as Exception);

        if (!AppPreferences.Shared.OnboardingComplete)
        {
            var onboarding = new OnboardingWindow(new OnboardingViewModel(_session!));
            bool? completed = onboarding.ShowDialog();
            if (completed != true)
            {
                Shutdown();
                return;
            }
        }

        SetupTrayIcon();
        if (_overlayWindow!.IsLoaded)
        {
            SetupHotkeys();
        }
        else
        {
            _overlayWindow.Loaded += (_, _) => SetupHotkeys();
        }

        ShowOverlay();

        if ((AppPreferences.Shared.CompanionModeEnabled || AppPreferences.Shared.MobileSyncEnabled) &&
            SupabaseService.Shared.IsAuthenticated)
        {
            LocalWebServer.Shared.Start();
        }

        if (SupabaseService.Shared.IsAuthenticated)
        {
            _ = SubscriptionService.Shared.RefreshAsync();
        }

        if (e.Args.Length > 0)
        {
            _ = HandleProtocolActivationAsync(e.Args[0]);
        }
    }

    protected override void OnExit(ExitEventArgs e)
    {
        SystemEvents.UserPreferenceChanged -= HandleUserPreferenceChanged;
        SupabaseService.Shared.PropertyChanged -= HandleSupabaseStateChanged;
        _settingsWindow?.Close();
        _authWindow?.Close();
        _overlayWindow?.Close();
        _overlayViewModel?.Dispose();
        _session?.Dispose();
        _hotkeys?.Dispose();
        _trayIcon?.Dispose();
        LocalWebServer.Shared.Dispose();
        AppLogger.Shutdown();
        base.OnExit(e);
    }

    private void HandleUserPreferenceChanged(object? sender, UserPreferenceChangedEventArgs e)
    {
        if (e.Category is not (UserPreferenceCategory.Color or UserPreferenceCategory.General))
        {
            return;
        }

        Dispatcher.Invoke(() => ThemeManager.ApplyCurrentTheme(Resources));
    }

    private void ComposeRuntime()
    {
        _credentials = new CredentialService();
        _session = new MeetingSessionService(
            new AudioCaptureService(),
            new SystemAudioService(),
            new WhisperService(),
            _credentials,
            NetworkMonitor.Shared);
        _overlayViewModel = new OverlayViewModel(_session);
        _settingsViewModel = new SettingsViewModel(_credentials, _session);
        _authViewModel = new AuthViewModel();
        _authViewModel.CloseRequested += () => _authWindow?.Hide();
        _overlayWindow = new OverlayWindow(_overlayViewModel);
        _settingsWindow = new SettingsWindow(_settingsViewModel);

        EventBus.Shared.OnResponseComplete += _ => UpdateTrayStats();
        EventBus.Shared.OnSessionEvent += HandleSessionEvent;
        SupabaseService.Shared.PropertyChanged += HandleSupabaseStateChanged;

        // Reactively apply stealth mode to all windows when the preference changes
        AppPreferences.Shared.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(AppPreferences.StealthMode))
            {
                Dispatcher.InvokeAsync(() => WindowStealthManager.ApplyToAll());
            }
        };
    }

    private void ShowOverlay()
    {
        if (_overlayWindow is null)
        {
            return;
        }

        _overlayWindow.Show();
        _overlayWindow.Activate();
        UpdateTrayStats();
    }

    public void ShowAuthWindow()
    {
        if (_authViewModel is null || _overlayWindow is null)
        {
            return;
        }

        if (_authWindow is null)
        {
            _authWindow = new AuthWindow(_authViewModel)
            {
                Owner = _overlayWindow
            };
        }

        _authWindow.Show();
        _authWindow.Activate();
    }

    private void SetupTrayIcon()
    {
        _trayIcon = new TaskbarIcon
        {
            ToolTipText = "Meeting Flow"
        };

        var menu = new System.Windows.Controls.ContextMenu();

        _statsItem = new System.Windows.Controls.MenuItem
        {
            Header = "Questions: 0  Cost: $0.000",
            IsEnabled = false
        };
        menu.Items.Add(_statsItem);
        menu.Items.Add(new System.Windows.Controls.Separator());

        _toggleInterviewItem = new System.Windows.Controls.MenuItem { Header = "Start Meeting" };
        _toggleInterviewItem.Click += (_, _) => ToggleInterview();
        menu.Items.Add(_toggleInterviewItem);

        var newSessionItem = new System.Windows.Controls.MenuItem { Header = "New Session" };
        newSessionItem.Click += (_, _) => _session?.ClearHistory();
        menu.Items.Add(newSessionItem);

        var showItem = new System.Windows.Controls.MenuItem { Header = "Show Overlay" };
        showItem.Click += (_, _) => ToggleOverlayWindow();
        menu.Items.Add(showItem);

        var settingsItem = new System.Windows.Controls.MenuItem { Header = "Settings..." };
        settingsItem.Click += (_, _) => OpenSettingsWindow();
        menu.Items.Add(settingsItem);

        menu.Items.Add(new System.Windows.Controls.Separator());

        _authItem = new System.Windows.Controls.MenuItem();
        _authItem.Click += (_, _) => ToggleAuth();
        menu.Items.Add(_authItem);
        UpdateAuthMenu();

        menu.Items.Add(new System.Windows.Controls.Separator());

        var quitItem = new System.Windows.Controls.MenuItem { Header = "Quit Meeting Flow" };
        quitItem.Click += (_, _) => Shutdown();
        menu.Items.Add(quitItem);

        _trayIcon.ContextMenu = menu;
        _trayIcon.TrayLeftMouseDown += (_, _) => ToggleOverlayWindow();
    }

    private void SetupHotkeys()
    {
        if (_overlayWindow is null || _hotkeys is not null)
        {
            return;
        }

        _hotkeys = new HotkeyService(_overlayWindow);
        _hotkeys.Initialize();
        _hotkeys.OnToggleOverlay += ToggleOverlayWindow;
        _hotkeys.OnStopCapture += () => _session?.StopSession();
        _hotkeys.OnMoveOverlay += MoveOverlayWindow;
        _hotkeys.OnNextResponse += () => _overlayViewModel?.NextResponseCommand.Execute(null);
        _hotkeys.OnPrevResponse += () => _overlayViewModel?.PrevResponseCommand.Execute(null);
        _hotkeys.OnNewSession += () => _overlayViewModel?.ClearHistoryCommand.Execute(null);
        _hotkeys.OnCaptureScreen += () =>
        {
            EventBus.Shared.PublishScreenCaptureRequested();
            _ = ViewModels.ScreenCaptureViewModel.Shared.TriggerCaptureAsync();
        };
    }

    private void MoveOverlayWindow(int direction)
    {
        if (_overlayWindow is null) return;

        double step = 40.0;
        switch (direction)
        {
            case HotkeyService.HotkeyMoveLeft:  _overlayWindow.Left -= step; break;
            case HotkeyService.HotkeyMoveRight: _overlayWindow.Left += step; break;
            case HotkeyService.HotkeyMoveUp:    _overlayWindow.Top  -= step; break;
            case HotkeyService.HotkeyMoveDown:  _overlayWindow.Top  += step; break;
        }
    }

    private async void ToggleInterview()
    {
        if (_session is null)
        {
            return;
        }

        if (!SupabaseService.Shared.IsAuthenticated)
        {
            ShowAuthWindow();
            return;
        }

        if (_session.IsSessionActive)
        {
            _session.StopSession();
        }
        else
        {
            await _session.StartSessionAsync(AppPreferences.Shared.EnableSystemAudio);
        }

        UpdateTrayStats();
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

    private void ToggleOverlayWindow()
    {
        if (_overlayWindow is null)
        {
            return;
        }

        if (_overlayWindow.IsVisible)
        {
            _overlayWindow.Hide();
            return;
        }

        _overlayWindow.Show();
        _overlayWindow.Activate();
    }

    public void OpenSettingsWindow(int tabIndex = 0)
    {
        if (_settingsWindow is null || _overlayWindow is null)
        {
            return;
        }

        _settingsWindow.Owner = _overlayWindow;
        _settingsWindow.SelectTab(tabIndex);
        _settingsWindow.Show();
        _settingsWindow.Activate();
    }

    private void UpdateTrayStats()
    {
        if (_statsItem is not null && _session is not null)
        {
            _statsItem.Header = $"Questions: {_session.QuestionsAnswered}  Cost: ${_session.SessionCost:F3}";
        }

        if (_toggleInterviewItem is not null && _session is not null)
        {
            _toggleInterviewItem.Header = _session.IsSessionActive ? "Stop Meeting" : "Start Meeting";
        }
    }

    private void UpdateAuthMenu()
    {
        if (_authItem is not null)
        {
            _authItem.Header = SupabaseService.Shared.IsAuthenticated ? "Sign Out" : "Sign In...";
        }
    }

    private void HandleSessionEvent(SessionEvent evt)
    {
        _ = evt;
        UpdateTrayStats();
    }

    private async void HandleSupabaseStateChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (!string.IsNullOrEmpty(e.PropertyName) &&
            e.PropertyName != nameof(SupabaseService.IsAuthenticated) &&
            e.PropertyName != nameof(SupabaseService.CurrentUser))
        {
            return;
        }

        await Dispatcher.InvokeAsync(() =>
        {
            UpdateAuthMenu();
            ApplyLocalScopeFromAuth();
        });

        if (SupabaseService.Shared.IsAuthenticated)
        {
            await Dispatcher.InvokeAsync(() => _authWindow?.Hide());
            await SubscriptionService.Shared.RefreshAsync();

            await Dispatcher.InvokeAsync(() =>
            {
                if (AppPreferences.Shared.CompanionModeEnabled || AppPreferences.Shared.MobileSyncEnabled)
                {
                    LocalWebServer.Shared.Stop();
                    LocalWebServer.Shared.Start();
                }
            });
            return;
        }

        await Dispatcher.InvokeAsync(() =>
        {
            SubscriptionService.Shared.Reset();
            _session?.StopSession();
            LocalWebServer.Shared.Stop();
        });
    }

    private async Task HandleProtocolActivationAsync(string arg)
    {
        if (!arg.StartsWith("meetingflow://", StringComparison.OrdinalIgnoreCase))
        {
            return;
        }

        try
        {
            if (arg.StartsWith("meetingflow://auth/callback", StringComparison.OrdinalIgnoreCase))
            {
                await SupabaseService.Shared.HandleOAuthCallbackAsync(arg);
                return;
            }

            if (arg.StartsWith("meetingflow://subscription", StringComparison.OrdinalIgnoreCase))
            {
                OpenSettingsWindow(SettingsViewModel.SubscriptionTabIndex);
                return;
            }

            if (arg.StartsWith("meetingflow://settings", StringComparison.OrdinalIgnoreCase))
            {
                OpenSettingsWindow();
            }
        }
        catch (Exception ex)
        {
            AppLogger.UI.Error("Protocol activation failed", ex);
            ShowAuthWindow();
        }
    }

    private void LogCrash(Exception? ex)
    {
        if (ex is null)
        {
            return;
        }

        AppLogger.Core.Error("Unhandled exception", ex);
        MessageBox.Show(
            $"The application encountered a fatal error:\n{ex.Message}",
            "Meeting Flow - Fatal Error",
            MessageBoxButton.OK,
            MessageBoxImage.Error);
    }

    private static void ApplyLocalScopeFromAuth()
    {
        var userId = SupabaseService.Shared.IsAuthenticated ? SupabaseService.Shared.CurrentUser?.Id : null;
        ProfileManager.Shared.ReloadForUser(userId);
        SessionStore.Shared.ReloadForUser(userId);
        ResponseCache.Shared.SwitchScope(userId);
    }
}


