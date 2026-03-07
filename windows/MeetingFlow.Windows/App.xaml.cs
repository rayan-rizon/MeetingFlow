using System;
using System.Windows;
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
    private HotkeyService? _hotkeys;
    private System.Windows.Controls.MenuItem? _statsItem;
    private System.Windows.Controls.MenuItem? _toggleInterviewItem;

    private CredentialService? _credentials;
    private MeetingSessionService? _session;
    private OverlayViewModel? _overlayViewModel;
    private SettingsViewModel? _settingsViewModel;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);

        ShutdownMode = ShutdownMode.OnExplicitShutdown;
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

        if (_session is not null && !_session.HasApiKey())
        {
            OpenSettingsWindow(OnboardingViewModel.AiTabIndex);
        }
    }

    protected override void OnExit(ExitEventArgs e)
    {
        _settingsWindow?.Close();
        _overlayWindow?.Close();
        _overlayViewModel?.Dispose();
        _session?.Dispose();
        _hotkeys?.Dispose();
        _trayIcon?.Dispose();
        AppLogger.Shutdown();
        base.OnExit(e);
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
        _overlayWindow = new OverlayWindow(_overlayViewModel);
        _settingsWindow = new SettingsWindow(_settingsViewModel);

        EventBus.Shared.OnResponseComplete += _ => UpdateTrayStats();
        EventBus.Shared.OnSessionEvent += HandleSessionEvent;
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

    private void SetupTrayIcon()
    {
        _trayIcon = new TaskbarIcon
        {
            ToolTipText = "Meeting Flow",
        };

        var menu = new System.Windows.Controls.ContextMenu();

        _statsItem = new System.Windows.Controls.MenuItem
        {
            Header = "Questions: 0  Cost: $0.000",
            IsEnabled = false,
        };
        menu.Items.Add(_statsItem);
        menu.Items.Add(new System.Windows.Controls.Separator());

        _toggleInterviewItem = new System.Windows.Controls.MenuItem { Header = "Start Interview" };
        _toggleInterviewItem.Click += (_, _) => ToggleInterview();
        menu.Items.Add(_toggleInterviewItem);

        var showItem = new System.Windows.Controls.MenuItem { Header = "Show Overlay" };
        showItem.Click += (_, _) => ToggleOverlayWindow();
        menu.Items.Add(showItem);

        var settingsItem = new System.Windows.Controls.MenuItem { Header = "Settings..." };
        settingsItem.Click += (_, _) => OpenSettingsWindow();
        menu.Items.Add(settingsItem);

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
    }

    private async void ToggleInterview()
    {
        if (_session is null)
        {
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
            _toggleInterviewItem.Header = _session.IsSessionActive ? "Stop Interview" : "Start Interview";
        }
    }

    private void HandleSessionEvent(SessionEvent evt)
    {
        UpdateTrayStats();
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
}
