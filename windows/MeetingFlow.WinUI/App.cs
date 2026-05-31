using System;
using System.ComponentModel;
using System.Threading.Tasks;
using System.Web;
using CommunityToolkit.Mvvm.Input;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using MeetingFlow.WinUI.Views;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Windows.AppLifecycle;
using TaskbarIcon = H.NotifyIcon.TaskbarIcon;

namespace MeetingFlow.WinUI;

/// <summary>
/// WinUI 3 composition root and tray-first application shell.
/// Full parity with macOS AppDelegate: tray icon, hotkeys, overlay, settings, auth,
/// audio pipeline lifecycle, subscription sync, and scope transitions.
/// </summary>
public sealed partial class App : Application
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
    private MeetingSessionService? _session;
    private int _questionsAnswered;

    public App()
    {
        this.InitializeComponent();
    }

    public static new App? Current => (App?)Application.Current;

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        try { OnLaunchedCore(args); }
        catch (Exception ex)
        {
            try
            {
                AppLogger.Initialize();
                AppLogger.Core.Error("Failed during app launch", ex);
            }
            catch
            {
                System.Diagnostics.Debug.WriteLine(ex);
            }
        }
    }

    /// <summary>
    /// Phase 6: Handle meetingflow:// URL scheme activation.
    /// Wired via AppInstance.GetCurrent().Activated (WinUI 3 unpackaged protocol activation pattern).
    /// macOS parity: mirrors NSApplicationDelegate.application(_:open:) deep-link handling.
    /// </summary>
    private void OnAppInstanceActivated(object? sender, AppActivationArguments args)
    {
        if (args.Kind == ExtendedActivationKind.Protocol
            && args.Data is Windows.ApplicationModel.Activation.IProtocolActivatedEventArgs protocolArgs)
        {
            AppLogger.Core.Info($"URL scheme activated: {protocolArgs.Uri}");
            _dispatcherQueue?.TryEnqueue(() => HandleUrlActivation(protocolArgs.Uri));
        }
    }

    private void OnLaunchedCore(LaunchActivatedEventArgs args)
    {
        _dispatcherQueue = DispatcherQueue.GetForCurrentThread();

        // Initialize core systems
        EventBus.Initialize(_dispatcherQueue);
        AppLogger.Initialize();

        // Register meetingflow:// URL scheme so OAuth callbacks launch this app
        UrlSchemeRegistrar.RegisterIfNeeded();

        // Global exception handler
        UnhandledException += (_, e) =>
        {
            AppLogger.Core.Error("Unhandled exception", e.Exception);
            e.Handled = true;
        };

        // Compose services and windows
        ComposeRuntime();

        // Try restoring auth session
        _ = TryRestoreSessionAsync();

        // Show onboarding if first run
        if (!AppPreferences.Shared.OnboardingComplete)
        {
            try
            {
                var onboarding = new OnboardingWindow();
                onboarding.Closed += (_, _) =>
                {
                    if (!onboarding.Completed)
                    {
                        ShutdownApplication();
                        return;
                    }

                    StartPrimaryShell();
                };
                onboarding.Activate();
                return;
            }
            catch (Exception ex)
            {
                AppLogger.Core.Error("Failed to show onboarding window", ex);
            }
        }

        StartPrimaryShell();
    }

    private void StartPrimaryShell()
    {
        try { ShowOverlay(); }
        catch (Exception ex) { AppLogger.Core.Error("Failed to show overlay window", ex); }
        try { SetupTray(); }
        catch (Exception ex) { AppLogger.Core.Error("Failed to set up tray icon", ex); }

        // Create the meeting session orchestrator (owns capture pipeline + AI response
        // manager). Capture is NOT started here — it begins when the user presses
        // "Start Meeting" (macOS parity: AppDelegate starts the pipeline on toggle).
        EnsureSession();

        // Auto-start the companion (mobile sync) server if enabled — macOS AppDelegate
        // starts LocalWebServer on launch when companionModeEnabled is set.
        if (AppPreferences.Shared.CompanionModeEnabled)
        {
            try { LocalWebServer.Shared.Start(); }
            catch (Exception ex) { AppLogger.Core.Error("Failed to start companion server", ex); }
        }

        // Phase 6B: Pre-warm Whisper 2 s after shell start (macOS parity — macOS pre-warms Neural Engine).
        _ = WarmUpWhisperAsync();
    }

    // ── Meeting Session ─────────────────────────────────────────
    private MeetingSessionService EnsureSession()
    {
        if (_session is not null) return _session;
        _session = new MeetingSessionService();
        AppLogger.Core.Info("Meeting session service created");
        return _session;
    }

    private async Task StartMeetingAsync()
    {
        try
        {
            await EnsureSession().StartSessionAsync(AppPreferences.Shared.EnableSystemAudio);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to start meeting session", ex);
            EventBus.Shared.PublishSessionEvent(new SessionEvent(SessionEventType.Stopped));
        }
    }

    private void StopMeeting()
    {
        try { _session?.StopSession(); }
        catch (Exception ex) { AppLogger.Core.Error("Failed to stop meeting session", ex); }
    }

    // ── Composition ───────────────────────────────────────────
    private void ComposeRuntime()
    {
        _authViewModel = new AuthViewModel();
        _authViewModel.CloseRequested += () => _authWindow?.Close();

        // EventBus subscriptions
        EventBus.Shared.OnSessionEvent += HandleSessionEvent;
        EventBus.Shared.OnResponseComplete += HandleResponseComplete;
        EventBus.Shared.OnOpenAuthRequested += () => _dispatcherQueue?.TryEnqueue(ShowAuthWindow);
        EventBus.Shared.OnSettingsOpenRequested += tab =>
        {
            var tabIndex = tab?.ToLowerInvariant() switch
            {
                "profile" or "general" or "interview" => 0,
                "ai" or "model" or "audio" => 1,
                "appearance" => 2,
                "mobile" or "sync" => 3,
                "history" or "privacy" or "data" => 4,
                "subscription" or "billing" => 5,
                _ => 0
            };
            _dispatcherQueue?.TryEnqueue(() => ShowSettingsWindow(tabIndex));
        };
        EventBus.Shared.OnOverlayToggleRequested += ToggleOverlay;
        EventBus.Shared.OnNewSessionRequested += () => _dispatcherQueue?.TryEnqueue(() =>
        {
            _session?.ClearHistory();
            _overlayWindow?.ViewModel.ClearHistoryCommand.Execute(null);
        });

        // Start/Stop Meeting button → drive the real capture + AI pipeline.
        EventBus.Shared.OnMeetingToggleRequested += start =>
            _dispatcherQueue?.TryEnqueue(() =>
            {
                if (start) _ = StartMeetingAsync();
                else StopMeeting();
            });

        // Wire manual screen capture (hotkey / overlay button) to the capture pipeline.
        EventBus.Shared.OnScreenCaptureRequested += () =>
            _dispatcherQueue?.TryEnqueue(() => _ = ScreenCaptureViewModel.Shared.TriggerCaptureAsync());

        // Auth state transitions
        SupabaseService.Shared.PropertyChanged += HandleSupabaseStateChanged;

        // Phase 6: Wire URL scheme (protocol) activation handler for meetingflow:// deep links
        try { AppInstance.GetCurrent().Activated += OnAppInstanceActivated; }
        catch (Exception ex) { AppLogger.Core.Warning($"Protocol activation hook failed: {ex.Message}"); }

        // Stealth mode reactivity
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

        // Initialize memory pressure monitoring
        _ = MemoryPressureHandler.Shared;
    }

    // ── Auth Session Restore ───────────────────────────────────
    private async Task TryRestoreSessionAsync()
    {
        try
        {
            await SupabaseService.Shared.TryRestoreSessionAsync();
            if (SupabaseService.Shared.IsAuthenticated)
            {
                var userId = SupabaseService.Shared.CurrentUser?.Id;
                ProfileManager.Shared.ReloadForUser(userId);
                SessionStore.Shared.ReloadForUser(userId);
                await SubscriptionService.Shared.RefreshAsync();
                AppLogger.Core.Info($"Session restored for user: {userId}");
            }
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to restore session", ex);
        }
    }

    // ── Show Overlay ──────────────────────────────────────────
    private void ShowOverlay()
    {
        if (_overlayWindow is null)
        {
            _overlayWindow = new OverlayWindow();
            _overlayWindow.Closed += (_, _) =>
            {
                _hotkeys?.Dispose();
                _hotkeys = null;
                _overlayWindow = null;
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
            var appWindow = _overlayWindow.AppWindow;
            if (appWindow?.IsVisible == true)
                appWindow.Hide();
            else
                appWindow?.Show();
        });
    }

    // ── System Tray ─────────────────────────────────────────
    private void SetupTray()
    {
        _trayIcon = new TaskbarIcon
        {
            ToolTipText = "Meeting Flow",
            IconSource = new H.NotifyIcon.GeneratedIconSource
            {
                Text = "M",
                FontSize = 72,
                FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Segoe UI Variable Display"),
                Foreground = new Microsoft.UI.Xaml.Media.SolidColorBrush(Windows.UI.Color.FromArgb(255, 246, 165, 13)),
                Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(Windows.UI.Color.FromArgb(255, 17, 19, 24)),
                CornerRadius = new CornerRadius(24)
            }
        };

        var menu = new MenuFlyout();

        var statsItem = new MenuFlyoutItem { Text = "Questions: 0" };
        menu.Items.Add(statsItem);
        menu.Items.Add(new MenuFlyoutSeparator());

        var toggleItem = new MenuFlyoutItem { Text = "Show Overlay" };
        toggleItem.Click += (_, _) => ToggleOverlay();
        menu.Items.Add(toggleItem);

        var settingsItem = new MenuFlyoutItem { Text = "Settings..." };
        settingsItem.Click += (_, _) => _dispatcherQueue?.TryEnqueue(() => ShowSettingsWindow());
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
        quitItem.Click += (_, _) => _dispatcherQueue?.TryEnqueue(() => ShutdownApplication());
        menu.Items.Add(quitItem);

        _trayIcon.ContextFlyout = menu;
        _trayIcon.LeftClickCommand = new RelayCommand(ToggleOverlay);

        // Update stats when responses come in
        EventBus.Shared.OnResponseComplete += _ =>
            _dispatcherQueue?.TryEnqueue(() =>
                statsItem.Text = $"Questions: {_questionsAnswered}");

        // Update auth label on auth changes
        SupabaseService.Shared.PropertyChanged += (_, _) =>
            _dispatcherQueue?.TryEnqueue(() =>
                authItem.Text = SupabaseService.Shared.IsAuthenticated ? "Sign Out" : "Sign In...");
    }

    // ── Hotkeys ──────────────────────────────────────────────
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
        // Auth must appear above the always-on-top overlay
        WindowHelper.SetTopmost(_authWindow, true);
        _authWindow.Activate();
    }

    private void ToggleAuth()
    {
        if (SupabaseService.Shared.IsAuthenticated)
        {
            _ = SignOutAsync();
            return;
        }
        ShowAuthWindow();
    }

    private async Task SignOutAsync()
    {
        StopMeeting();
        await SupabaseService.Shared.SignOutAsync();
        _overlayWindow?.ViewModel.ClearHistoryCommand.Execute(null);
        ProfileManager.Shared.ReloadForUser(null);
        SessionStore.Shared.ReloadForUser(null);
        ConversationContextManager.Shared.Clear();
        // Capture is not auto-restarted — the user starts a new meeting via the button
        // (macOS parity: signing out stops the pipeline and waits for an explicit start).
    }

    // ── Settings ──────────────────────────────────────────────
    public void ShowSettingsWindow(int tabIndex = 0)
    {
        try
        {
            bool isNewWindow = false;
            if (_settingsWindow is null)
            {
                isNewWindow = true;
                _settingsWindow = new SettingsWindow();
                _settingsWindow.Closed += (_, _) =>
                {
                    _settingsWindow = null;
                    if (_overlayWindow is not null)
                        WindowHelper.SetTopmost(_overlayWindow, true);
                };
            }

            _settingsWindow.SelectTab(tabIndex);

            // Temporarily remove overlay topmost so settings can appear on top
            if (_overlayWindow is not null)
                WindowHelper.SetTopmost(_overlayWindow, false);

            if (isNewWindow)
            {
                _settingsWindow.Activate();
            }
            else
            {
                // Already open — just bring to front
                WindowHelper.BringToFront(_settingsWindow);
            }

            // Restore overlay topmost on next dispatcher tick so settings stays in front
            _dispatcherQueue?.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
            {
                if (_overlayWindow is not null)
                    WindowHelper.SetTopmost(_overlayWindow, true);
            });
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to open settings window", ex);
            try { _settingsWindow?.Close(); } catch { }
            _settingsWindow = null;
        }
    }

    // ── Event Handlers ──────────────────────────────────────────
    // ── URL Scheme Handler (Phase 6) ─────────────────────────

    /// <summary>
    /// Routes a meetingflow:// URI to the appropriate handler.
    ///
    /// Supported paths:
    ///   meetingflow://auth/callback   — Supabase OAuth redirect
    ///   meetingflow://subscription    — Opens subscription settings tab
    ///   meetingflow://settings        — Opens settings (optional deep-link)
    /// </summary>
    private void HandleUrlActivation(Uri uri)
    {
        if (uri.Host.Equals("auth", StringComparison.OrdinalIgnoreCase)
            || uri.AbsolutePath.StartsWith("/callback", StringComparison.OrdinalIgnoreCase))
        {
            // Forward the full URI to Supabase for token exchange
            AppLogger.Auth.Info($"Auth callback received: {uri}");
            _dispatcherQueue?.TryEnqueue(async () =>
            {
                try { await SupabaseService.Shared.HandleOAuthCallbackAsync(uri.ToString()); }
                catch (Exception ex) { AppLogger.Auth.Error("OAuth callback failed", ex); }
            });
            return;
        }

        if (uri.Host.Equals("subscription", StringComparison.OrdinalIgnoreCase)
            || uri.Host.Equals("billing", StringComparison.OrdinalIgnoreCase))
        {
            AppLogger.Core.Info("URL activation: opening subscription settings");
            _dispatcherQueue?.TryEnqueue(() => ShowSettingsWindow(tabIndex: 6));
            return;
        }

        if (uri.Host.Equals("settings", StringComparison.OrdinalIgnoreCase))
        {
            var tabParam = HttpUtility.ParseQueryString(uri.Query).Get("tab");
            _dispatcherQueue?.TryEnqueue(() => EventBus.Shared.PublishSettingsOpenRequested(tabParam));
            return;
        }

        AppLogger.Core.Info($"Unhandled meetingflow:// path: {uri}");
    }

    // ── Whisper Warm-up (Phase 6B) ───────────────────────────

    /// <summary>
    /// Pre-warms the Whisper model 2 seconds after shell start so the first
    /// real transcription turn doesn't pay the cold-start penalty.
    /// macOS parity: macOS pre-warms the Neural Engine/CoreML model at launch.
    /// </summary>
    private async Task WarmUpWhisperAsync()
    {
        try
        {
            await Task.Delay(TimeSpan.FromSeconds(2));
            if (_session is null) return;
            await _session.WarmUpAsync();
            AppLogger.Core.Info("Whisper warm-up complete");
        }
        catch (Exception ex)
        {
            // Non-fatal — first real turn will still work, just slightly slower
            AppLogger.Core.Warning($"Whisper warm-up failed (non-fatal): {ex.Message}");
        }
    }

    private void HandleSessionEvent(SessionEvent evt)
    {
        AppLogger.Core.Info($"Session event: {evt.Type}");
    }

    private void HandleResponseComplete(ResponseCompleteEvent evt)
    {
        _questionsAnswered++;
    }

    private async void HandleSupabaseStateChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (!string.IsNullOrEmpty(e.PropertyName) &&
            e.PropertyName != nameof(SupabaseService.IsAuthenticated) &&
            e.PropertyName != nameof(SupabaseService.CurrentUser))
            return;

        if (SupabaseService.Shared.IsAuthenticated)
        {
            var userId = SupabaseService.Shared.CurrentUser?.Id;
            ProfileManager.Shared.ReloadForUser(userId);
            SessionStore.Shared.ReloadForUser(userId);

            try { await SubscriptionService.Shared.RefreshAsync(); }
            catch (Exception ex) { AppLogger.Core.Error("Failed to refresh subscription", ex); }

            _dispatcherQueue?.TryEnqueue(() => _authWindow?.Close());
        }
    }

    // ── Cleanup ──────────────────────────────────────────────
    private void ShutdownApplication()
    {
        EventBus.Shared.PublishAppWillTerminate();
        ProfileManager.Shared.FlushPendingSave();
        StopMeeting();
        _session?.Dispose();
        _session = null;
        try { LocalWebServer.Shared.Stop(); } catch { /* best-effort */ }
        MemoryPressureHandler.Shared.Dispose();
        _hotkeys?.Dispose();
        _trayIcon?.Dispose();
        _overlayWindow?.Close();
        _settingsWindow?.Close();
        _authWindow?.Close();
        AppLogger.Shutdown();
        Environment.Exit(0);
    }
}
