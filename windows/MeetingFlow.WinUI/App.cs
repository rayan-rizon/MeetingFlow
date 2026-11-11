using System;
using System.Collections.Generic;
using System.Linq;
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
    private bool? _lastObservedAuthentication;
    private AuthWindow? _authWindow;
    private OnboardingWindow? _onboardingWindow;

    // ── ViewModels ────────────────────────────────────────────
    private AuthViewModel? _authViewModel;

    // ── Services ──────────────────────────────────────────────
    private HotkeyService? _hotkeys;
    private TaskbarIcon? _trayIcon;
    private System.Drawing.Icon? _trayNativeIcon;
    private DispatcherQueue? _dispatcherQueue;
    private MeetingSessionService? _session;
    private int _questionsAnswered;
    private AutoUpdateService? _updates;
    internal AutoUpdateService? Updates => _updates;

    public App()
    {
        this.InitializeComponent();
        // The user's keys and their own shortcuts live in preferences. Wired before anything asks the catalog
        // for a label, so tooltips never show a key that has since moved.
        ShortcutCatalog.LegacyOverlayShortcutId = AppPreferences.Shared.OverlayShortcutId;
        ShortcutBindingStore.Current = new ShortcutBindingStore(
            () => AppPreferences.Shared.ShortcutBindingsJson,
            json => AppPreferences.Shared.ShortcutBindingsJson = json);
    }

    public static new App? Current => (App?)Application.Current;
    public bool IsMicrophoneCapturing => _session?.IsMicrophoneCapturing == true;
    public bool IsSystemAudioCapturing => _session?.IsSystemAudioCapturing == true;
    public bool IsSystemAudioReconnecting => _session?.IsSystemAudioReconnecting == true;
    public bool IsSessionRunning => _session?.IsRunning == true;

    public Task SetSystemAudioEnabledAsync(bool enabled) =>
        _session?.SetSystemAudioEnabledAsync(enabled) ?? Task.CompletedTask;

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        try { OnLaunchedCore(args); }
        catch (Exception ex)
        {
            CrashReporter.Capture(ex);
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
        var uri = TryExtractActivationUri(args);
        if (uri is not null)
        {
            AppLogger.Core.Info($"URL scheme activated: {uri}");
            _dispatcherQueue?.TryEnqueue(() => HandleUrlActivation(uri));
        }
    }

    /// <summary>
    /// Extracts a meetingflow:// URI from an activation. Handles both a proper Protocol
    /// activation and a Launch activation whose command-line carries the URI as argv — the
    /// latter is what our manual HKCU registry (UrlSchemeRegistrar, "%1") produces.
    /// </summary>
    internal static Uri? TryExtractActivationUri(AppActivationArguments args)
    {
        try
        {
            if (args.Kind == ExtendedActivationKind.Protocol
                && args.Data is Windows.ApplicationModel.Activation.IProtocolActivatedEventArgs p)
                return p.Uri;

            if (args.Kind == ExtendedActivationKind.Launch
                && args.Data is Windows.ApplicationModel.Activation.ILaunchActivatedEventArgs l)
                return ExtractSchemeUri(l.Arguments);
        }
        catch { /* malformed activation — ignore */ }
        return null;
    }

    /// <summary>Finds a meetingflow:// token inside a command-line string.</summary>
    internal static Uri? ExtractSchemeUri(string? commandLine)
    {
        if (string.IsNullOrWhiteSpace(commandLine)) return null;
        foreach (var token in commandLine.Split(new[] { ' ', '\t' }, StringSplitOptions.RemoveEmptyEntries))
        {
            var trimmed = token.Trim('"');
            if (trimmed.StartsWith("meetingflow:", StringComparison.OrdinalIgnoreCase)
                && Uri.TryCreate(trimmed, UriKind.Absolute, out var uri))
                return uri;
        }
        return null;
    }

    private void OnLaunchedCore(LaunchActivatedEventArgs args)
    {
        _dispatcherQueue = DispatcherQueue.GetForCurrentThread();

        // Initialize core systems
        EventBus.Initialize(_dispatcherQueue);
        WhisperState.Initialize(_dispatcherQueue);
        // Captures the UI dispatcher for PropertyChanged marshalling. Without
        // it, SubscriptionService falls back to DispatcherQueue.GetForCurrentThread()
        // at notification time — which returns null on the worker thread that
        // RefreshAsync/SyncSubscriptionAsync run on — and then raises
        // PropertyChanged directly on that thread, which surfaces to bound XAML
        // as "the application called an interface that was marshalled for a
        // different thread".
        SubscriptionService.Shared.InitializeDispatcher();
        AppLogger.Initialize();

        if (!RuntimeLaunchOptions.ReviewUI)
        {
            try
            {
                _updates = new AutoUpdateService(new VelopackUpdateBackend(), message => AppLogger.Core.Warning(message));
                _updates.Start();
            }
            catch (Exception ex) { AppLogger.Core.Warning($"Updates unavailable: {ex.Message}"); }
        }

        // Register meetingflow:// URL scheme so OAuth callbacks launch this app
        UrlSchemeRegistrar.RegisterIfNeeded();

        // Global exception handler
        UnhandledException += (_, e) =>
        {
            CrashReporter.Capture(e.Exception);
            AppLogger.Core.Error("Unhandled exception", e.Exception);
            e.Handled = true;
        };

        // Compose services and windows
        ComposeRuntime();

        // Try restoring auth session
        _ = TryRestoreSessionAsync();

        // Cold-start protocol activation: app wasn't running when meetingflow:// fired.
        // AppInstance redirects handle the hot path (app already running); this covers the
        // cold path where this process IS the primary but was launched via URI scheme.
        // The manual HKCU registry passes the URI as a plain argv, so check both the
        // activation args and the raw command line.
        try
        {
            var coldUri = TryExtractActivationUri(AppInstance.GetCurrent().GetActivatedEventArgs())
                          ?? ExtractSchemeUri(Environment.CommandLine);
            if (coldUri is not null)
            {
                AppLogger.Auth.Info($"Cold-start activation: {coldUri}");
                _dispatcherQueue?.TryEnqueue(() => HandleUrlActivation(coldUri));
            }
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Cold-start protocol check failed (non-fatal): {ex.Message}");
        }

        // Show onboarding if first run. A returning user (signed in, microphone already
        // allowed) has nothing left to set up, so the decision waits for the stored
        // session to be read. macOS parity: AppDelegate.routeFirstRunAfterSessionRestore.
        if (RuntimeLaunchOptions.ShowOnboarding)
        {
            if (TryShowOnboarding()) return;
        }
        else if (!AppPreferences.Shared.OnboardingComplete && !(RuntimeLaunchOptions.ReviewUI && RuntimeLaunchOptions.ShowSettings))
        {
            // UI review builds never restore a session, so they show the wizard directly.
            if (RuntimeLaunchOptions.ReviewUI)
            {
                if (TryShowOnboarding()) return;
            }
            else
            {
                RouteFirstRunAfterSessionRestore();
                return;
            }
        }

        StartPrimaryShell();
        if (RuntimeLaunchOptions.AuthPreview) _dispatcherQueue?.TryEnqueue(ShowAuthWindow);
        if (RuntimeLaunchOptions.ShowSettings)
            _dispatcherQueue?.TryEnqueue(() => ShowSettingsWindow(RuntimeLaunchOptions.SettingsTab));
    }

    private void StartPrimaryShell()
    {
        if (RuntimeLaunchOptions.ReviewUI)
        {
            DebugSettings.IsXamlResourceReferenceTracingEnabled = true;
            DebugSettings.XamlResourceReferenceFailed += (_, args) => AppLogger.UI.Error(args.Message);
        }
        try { ShowOverlay(); }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to show overlay window", ex);
            if (RuntimeLaunchOptions.ReviewUI) AppLogger.UI.Error(ex.ToString());
        }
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
    public Task RetryOfflineModelAsync(bool repairDownload = false) => EnsureSession().RetryOfflineModelAsync(repairDownload);

    private MeetingDetectionService? _meetingDetection;

    /// <summary>Under the control bar when the overlay is up; a floating card otherwise.</summary>
    private void ShowCallPrompt(uniffi.meeting_flow_core.DetectedMeeting meeting)
    {
        void Start()
        {
            _meetingDetection?.Answered();
            EventBus.Shared.PublishCalendarMeetingStartRequested();
        }
        void NotNow() => _meetingDetection?.Answered();
        if (_overlayWindow?.AppWindow?.IsVisible == true) CallDetectionCenter.Shared.Present(meeting, Start, NotNow);
        else Views.MeetingDetectedPromptWindow.Show(meeting, Start, NotNow);
    }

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
            if (!await ShowInterviewPreflightAsync())
            {
                // Cancelling the preflight has to end the transition, not just skip the start.
                //
                // OverlayViewModel sets _isMeetingTransitioning when the button is pressed and
                // clears it only on a SessionEvent. Returning silently here left that flag stuck
                // on, so CanToggleMeeting stayed false and Start Meeting was dead for the rest of
                // the session — one cancelled preflight disabled the app's primary action until
                // restart.
                EventBus.Shared.PublishSessionEvent(new SessionEvent(SessionEventType.Stopped));
                return;
            }

            await EnsureSession().StartSessionAsync(AppPreferences.Shared.EnableSystemAudio);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to start meeting session", ex);
            EventBus.Shared.PublishSessionEvent(new SessionEvent(SessionEventType.Stopped));
        }
    }

    private async Task StartCalendarMeetingAsync()
    {
        var wasHidden = _overlayWindow?.AppWindow?.IsVisible != true;
        if (_overlayWindow is null) ShowOverlay();
        else if (wasHidden) _overlayWindow.AppWindow?.Show();

        var viewModel = _overlayWindow?.ViewModel;
        if (viewModel is null || viewModel.IsListening) return;

        // The pre-start check hangs off the full bar's Start button.
        var wasMinimized = viewModel.IsBarMinimized;
        if (wasMinimized) viewModel.IsBarMinimized = false;
        // The popover anchors to the button, so let the window and bar finish laying out first.
        if (wasHidden || wasMinimized) await Task.Delay(350);
        viewModel.ToggleListeningCommand.Execute(null);
    }

    /// <summary>
    /// Show the pre-interview check and wait for the user to start or cancel.
    /// </summary>
    /// <remarks>
    /// This was a <see cref="ContentDialog"/> parented to the overlay's XamlRoot. A ContentDialog
    /// lays out inside its root's bounds, and the overlay is a 44px-tall control bar when the
    /// transcript is hidden — so the dialog was crushed into that strip and rendered as a single
    /// clipped line of text smeared across the bar. macOS presents this as a popover anchored
    /// under the Start Meeting button, which floats free of the panel; the overlay window already
    /// does exactly that for its profile and settings popovers, so the preflight now uses the
    /// same mechanism.
    /// </remarks>
    private Task<bool> ShowInterviewPreflightAsync()
    {
        if (_overlayWindow is null) return Task.FromResult(true);
        return _overlayWindow.ShowInterviewPreflightAsync(InterviewPreflightService.Current());
    }

    private async Task StopMeetingAsync()
    {
        try
        {
            if (_session is not null)
            {
                await _session.StopSessionAsync().ConfigureAwait(false);
            }
        }
        catch (Exception ex) { AppLogger.Core.Error("Failed to stop meeting session", ex); }
    }

    private void StopMeeting() => StopMeetingAsync().GetAwaiter().GetResult();

    // ── Composition ───────────────────────────────────────────
    private void ComposeRuntime()
    {
        _authViewModel = new AuthViewModel();
        _authViewModel.CloseRequested += () => _authWindow?.ShowSignedInAndClose();

        // EventBus subscriptions
        EventBus.Shared.OnSessionEvent += HandleSessionEvent;
        EventBus.Shared.OnResponseComplete += HandleResponseComplete;
        EventBus.Shared.OnOpenAuthRequested += () => _dispatcherQueue?.TryEnqueue(ShowAuthWindow);
        EventBus.Shared.OnSettingsOpenRequested += tab =>
        {
            int? tabIndex = tab?.ToLowerInvariant() switch
            {
                // The first name in each group is the macOS SettingsTab raw value, so
                // meetingflow://settings/<Tab> lands on the same destination.
                "interview setup" or "profile" or "profile-new" or "general" or "interview" => SettingsViewModel.ProfileTabIndex,
                "audio & models" or "ai" or "model" or "audio" => SettingsViewModel.AudioTabIndex,
                "appearance" or "overlay & assistance" => SettingsViewModel.AppearanceTabIndex,
                "mobile sync" or "mobile" or "sync" or "phone companion" => SettingsViewModel.MobileSyncTabIndex,
                "history & data" or "history" or "meetings" => SettingsViewModel.HistoryTabIndex,
                "subscription" or "billing" or "plan & billing" => SettingsViewModel.SubscriptionTabIndex,
                "data & privacy" or "privacy" or "data" => SettingsViewModel.DataPrivacyTabIndex,
                "about & support" or "about" or "support" or "help" or "updates" => SettingsViewModel.AboutTabIndex,
                _ => null
            };
            if (string.Equals(tab, "profile-new", StringComparison.OrdinalIgnoreCase))
                Views.SettingsWindow.PendingNewProfile = true;
            _dispatcherQueue?.TryEnqueue(() => ShowSettingsWindow(tabIndex));
        };
        EventBus.Shared.OnOverlayToggleRequested += ToggleOverlay;
        EventBus.Shared.OnNewSessionRequested += () => _dispatcherQueue?.TryEnqueue(() =>
        {
            _overlayWindow?.ViewModel.ClearHistoryCommand.Execute(null);
        });

        // Start/Stop Meeting button → drive the real capture + AI pipeline.
        EventBus.Shared.OnMeetingToggleRequested += start =>
            _dispatcherQueue?.TryEnqueue(() =>
            {
                if (start) _ = StartMeetingAsync();
                else _ = StopMeetingAsync();
            });

        // Start on a calendar event or reminder: bring the control bar back, then press its Start
        // button, so sign-in, the "Starting…" guard and the pre-start check all behave as they do
        // for the button (macOS ControlBarView .startMeetingRequested).
        EventBus.Shared.OnCalendarMeetingStartRequested += () =>
            _dispatcherQueue?.TryEnqueue(async () =>
            {
                try { await StartCalendarMeetingAsync(); }
                catch (Exception ex) { AppLogger.Core.Error("Calendar start failed", ex); }
            });

        // A call starting offers to start Meeting Flow; a running meeting closes the
        // microphone lane while the input device is muted (macOS MeetingDetectionService).
        _meetingDetection = new MeetingDetectionService(
            meetingRunning: () => _session?.IsRunning == true,
            speakerLaneRunning: () => _session?.IsSystemAudioCapturing == true,
            setMicMuted: muted => _session?.SetMicrophoneMutedInCall(muted),
            showPrompt: meeting => _dispatcherQueue?.TryEnqueue(() => ShowCallPrompt(meeting)),
            hidePrompt: () => _dispatcherQueue?.TryEnqueue(() =>
            {
                CallDetectionCenter.Shared.Clear();
                Views.MeetingDetectedPromptWindow.Dismiss();
            }));
        _meetingDetection.Start();

        // Follow-up emails draft through the session's metered ai-proxy call.
        FollowUpEmailService.Shared.Generate = (prompt, token) => EnsureSession().GenerateFollowUpEmailAsync(prompt, token);

        // Wire manual screen capture (hotkey / overlay button) to the capture pipeline.
        EventBus.Shared.OnMeetingPauseRequested += () =>
            _dispatcherQueue?.TryEnqueue(() => { if (_session is not null) _ = _session.TogglePauseAsync(); });

        EventBus.Shared.OnScreenCaptureRequested += () =>
            _dispatcherQueue?.TryEnqueue(() => _ = ScreenCaptureViewModel.Shared.BeginCaptureAsync(stackOnly: false));

        // Auth state transitions
        SupabaseService.Shared.PropertyChanged += HandleSupabaseStateChanged;

        // Phase 6: Wire URL scheme (protocol) activation handler for meetingflow:// deep links
        try { AppInstance.GetCurrent().Activated += OnAppInstanceActivated; }
        catch (Exception ex) { AppLogger.Core.Warning($"Protocol activation hook failed: {ex.Message}"); }

        // Stealth mode reactivity
        StealthWindowSweeper.SetActive(AppPreferences.Shared.StealthMode && !RuntimeLaunchOptions.ReviewUI);
        AppPreferences.Shared.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(AppPreferences.StealthMode))
            {
                // Windows the framework opens for us (pickers, message boxes, popups).
                StealthWindowSweeper.SetActive(AppPreferences.Shared.StealthMode && !RuntimeLaunchOptions.ReviewUI);
                _dispatcherQueue?.TryEnqueue(() =>
                {
                    ApplyTrayStealth();
                    if (_overlayWindow is not null)
                        WindowStealthManager.Apply(_overlayWindow, AppPreferences.Shared.StealthMode);
                    if (_authWindow is not null)
                        WindowStealthManager.Apply(_authWindow, AppPreferences.Shared.StealthMode && !RuntimeLaunchOptions.ReviewUI);
                    if (_settingsWindow is not null)
                    {
                        ApplyTaskbarPresence(_settingsWindow);
                        // Settings is a window of its own, so the overlay's capture exclusion
                        // never covered it; follow the toggle live, like the overlay does.
                        WindowStealthManager.Apply(_settingsWindow, AppPreferences.Shared.StealthMode && !RuntimeLaunchOptions.ReviewUI);
                    }
                });
            }
            else if (e.PropertyName == nameof(AppPreferences.ClickThrough))
            {
                _dispatcherQueue?.TryEnqueue(() =>
                {
                    if (_overlayWindow is not null)
                        WindowHelper.SetClickThrough(_overlayWindow, AppPreferences.Shared.ClickThrough);
                });
            }
        };

        // Initialize memory pressure monitoring
        _ = MemoryPressureHandler.Shared;
        MemoryPressureResponder.Shared.Start();
    }

    // ── Auth Session Restore ───────────────────────────────────
    private bool TryShowOnboarding()
    {
        try
        {
            var onboarding = _onboardingWindow = new OnboardingWindow();
            onboarding.Closed += (_, _) =>
            {
                _onboardingWindow = null;
                // Closing the wizard while signed in is a deliberate "skip", but only once a use
                // case was chosen. Otherwise the assistant would stay on the default profile, so
                // the wizard resumes at the saved step on the next launch.
                if (!onboarding.Completed && !RuntimeLaunchOptions.ReviewUI
                    && OnboardingState.CloseCountsAsSkip(SupabaseService.Shared.IsAuthenticated, OnboardingState.IsPersonalized(AppPreferences.Shared.OnboardingUseCase), IsMicrophoneAllowed()))
                {
                    // Commit the chosen profile first, so "complete" never means "unapplied".
                    onboarding.CommitProfile();
                    AppPreferences.Shared.OnboardingComplete = true;
                }
                StartPrimaryShell();
                // Finishing setup lands on the Profile tab: the profile still needs its details.
                if (onboarding.Completed && !RuntimeLaunchOptions.ReviewUI)
                    _dispatcherQueue?.TryEnqueue(() => ShowSettingsWindow(SettingsViewModel.ProfileTabIndex));
                if (!SupabaseService.Shared.IsAuthenticated && !RuntimeLaunchOptions.ReviewUI)
                    ShowAuthWindow();
            };
            onboarding.Activate();
            return true;
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to show onboarding window", ex);
            return false;
        }
    }

    /// <summary><c>IsLoading</c> is true for everyone until the stored session has been read, so it
    /// cannot say who is returning. Decide once the restore has resolved.</summary>
    private void RouteFirstRunAfterSessionRestore()
    {
        var decided = 0;
        void Decide()
        {
            if (System.Threading.Interlocked.Exchange(ref decided, 1) == 1) return;
            if (OnboardingState.IsReturningUser(SupabaseService.Shared.IsAuthenticated, IsMicrophoneAllowed(),
                    OnboardingState.IsPersonalized(AppPreferences.Shared.OnboardingUseCase)))
            {
                AppPreferences.Shared.OnboardingComplete = true;
                AppLogger.Core.Info("Onboarding skipped: signed in, microphone allowed, use case chosen");
                StartPrimaryShell();
            }
            else if (!TryShowOnboarding())
            {
                StartPrimaryShell();
            }
        }

        System.ComponentModel.PropertyChangedEventHandler? handler = null;
        handler = (_, e) =>
        {
            if (e.PropertyName != nameof(SupabaseService.IsLoading) || SupabaseService.Shared.IsLoading) return;
            SupabaseService.Shared.PropertyChanged -= handler;
            if (_dispatcherQueue is null || !_dispatcherQueue.TryEnqueue(Decide)) Decide();
        };
        SupabaseService.Shared.PropertyChanged += handler;
        // The restore may have finished between the caller's check and the subscription.
        if (!SupabaseService.Shared.IsLoading)
        {
            SupabaseService.Shared.PropertyChanged -= handler;
            Decide();
        }
    }

    private static bool IsMicrophoneAllowed()
    {
        try
        {
            return Windows.Devices.Enumeration.DeviceAccessInformation
                .CreateFromDeviceClass(Windows.Devices.Enumeration.DeviceClass.AudioCapture)
                .CurrentStatus == Windows.Devices.Enumeration.DeviceAccessStatus.Allowed;
        }
        catch { return false; }
    }

    private async Task TryRestoreSessionAsync()
    {
        try
        {
            await SupabaseService.Shared.TryRestoreSessionAsync();
            if (SupabaseService.Shared.IsAuthenticated)
                AppLogger.Core.Info($"Session restored for user: {SupabaseService.Shared.CurrentUser?.Id}");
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
            _overlayWindow.ViewModel.ClearSessionWithUndo = () => _session?.ClearHistoryWithUndo();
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

    private bool _appHiddenByUser;
    private bool _settingsWasOpenWhenHidden;
    private MenuFlyoutItem? _appVisibilityTrayItem;

    /// <summary>
    /// Hides or shows all of Meeting Flow — the control bar, the transcript and the Settings
    /// window — without touching a running meeting (macOS <c>toggleAppVisibility</c>).
    /// </summary>
    private void ToggleAppVisibility()
    {
        try
        {
            if (_appHiddenByUser)
            {
                _appHiddenByUser = false;
                if (_settingsWasOpenWhenHidden && _settingsWindow?.AppWindow is { } settings)
                {
                    settings.Show();
                    WindowHelper.BringToFront(_settingsWindow);
                }
                else
                {
                    RevealOverlay();
                }
                _settingsWasOpenWhenHidden = false;
            }
            else
            {
                _settingsWasOpenWhenHidden = _settingsWindow?.AppWindow?.IsVisible == true;
                _settingsWindow?.AppWindow?.Hide();
                _overlayWindow?.AppWindow?.Hide();
                _appHiddenByUser = true;
            }
            if (_appVisibilityTrayItem is not null)
                _appVisibilityTrayItem.Text = _appHiddenByUser ? "Show Meeting Flow" : "Hide Meeting Flow";
            RefreshOnScreenShortcuts();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Toggling app visibility failed: {ex.Message}");
        }
    }

    /// <summary>Opening Settings or the overlay by any route counts as showing the app again.</summary>
    private void ClearHiddenByUser()
    {
        if (!_appHiddenByUser) return;
        _appHiddenByUser = false;
        _settingsWasOpenWhenHidden = false;
        if (_appVisibilityTrayItem is not null) _appVisibilityTrayItem.Text = "Hide Meeting Flow";
        RefreshOnScreenShortcuts();
    }

    /// <summary>
    /// Ctrl+Alt+S, R, P and Arrows act on the overlay: held while Meeting Flow is on screen or a meeting runs,
    /// given back to other apps while it is hidden (macOS wantsOnScreenHotkeys).
    /// </summary>
    private void RefreshOnScreenShortcuts(bool? meetingRunning = null) =>
        _hotkeys?.SetOnScreenShortcutsEnabled(!_appHiddenByUser || (meetingRunning ?? IsSessionRunning));

    private void ToggleOverlay()
    {
        // During setup the shortcut drives the onboarding preview instead of an overlay that
        // is not allowed to show yet (macOS parity: UnifiedWindowController.perform).
        if (!AppPreferences.Shared.OnboardingComplete && _onboardingWindow is not null)
        {
            _dispatcherQueue?.TryEnqueue(OnboardingSignals.RaiseShortcutPressed);
            return;
        }
        _dispatcherQueue?.TryEnqueue(() =>
        {
            if (_appHiddenByUser) { ToggleAppVisibility(); return; }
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
    /// <summary>
    /// macOS StatusBarController.applyStealth parity: the icon is visible to anyone watching a
    /// shared screen, so stealth hides it. The menu's actions stay reachable from the overlay
    /// and the shortcuts.
    /// </summary>
    private void ApplyTrayStealth()
    {
        if (_trayIcon is null) return;
        _trayIcon.Visibility = AppPreferences.Shared.StealthMode && !RuntimeLaunchOptions.ReviewUI
            ? Visibility.Collapsed
            : Visibility.Visible;
    }

    private void SetupTray()
    {
        _trayNativeIcon = new System.Drawing.Icon(System.IO.Path.Combine(AppContext.BaseDirectory, "Assets", "AppIcon.ico"));
        _trayIcon = new TaskbarIcon
        {
            ToolTipText = "Meeting Flow",
            // Load the native ICO directly. The ImageSource/OLE conversion of
            // a PNG can throw asynchronously and leave the tray unavailable.
            Icon = _trayNativeIcon
        };

        var menu = new MenuFlyout();

        var statsItem = new MenuFlyoutItem { Text = "Questions: 0" };
        menu.Items.Add(statsItem);
        menu.Items.Add(new MenuFlyoutSeparator());

        var toggleItem = new MenuFlyoutItem { Text = "Show Overlay" };
        toggleItem.Click += (_, _) => ToggleOverlay();
        menu.Items.Add(toggleItem);

        var appItem = new MenuFlyoutItem { Text = "Hide Meeting Flow" };
        appItem.Click += (_, _) => _dispatcherQueue?.TryEnqueue(ToggleAppVisibility);
        _appVisibilityTrayItem = appItem;
        menu.Items.Add(appItem);

        var settingsItem = new MenuFlyoutItem { Text = "Settings" };
        settingsItem.Click += (_, _) => _dispatcherQueue?.TryEnqueue(() => ShowSettingsWindow());
        menu.Items.Add(settingsItem);

        // Updates, support and Sign Out live in Settings; the tray keeps only
        // what is needed while the overlay is hidden.
        menu.Items.Add(new MenuFlyoutSeparator());

        var authItem = new MenuFlyoutItem
        {
            Text = "Sign In...",
            Visibility = SupabaseService.Shared.IsAuthenticated ? Visibility.Collapsed : Visibility.Visible
        };
        authItem.Click += (_, _) => _dispatcherQueue?.TryEnqueue(ToggleAuth);
        menu.Items.Add(authItem);

        var quitItem = new MenuFlyoutItem { Text = "Quit Meeting Flow" };
        quitItem.Click += (_, _) => _dispatcherQueue?.TryEnqueue(QuitFromUser);
        menu.Items.Add(quitItem);

        _trayIcon.ContextFlyout = menu;
        _trayIcon.LeftClickCommand = new RelayCommand(ToggleOverlay);
        ApplyTrayStealth();

        // Update stats when responses come in
        EventBus.Shared.OnResponseComplete += _ =>
            _dispatcherQueue?.TryEnqueue(() =>
                statsItem.Text = $"Questions: {_questionsAnswered}");

        // Update auth label on auth changes
        SupabaseService.Shared.PropertyChanged += (_, _) =>
            _dispatcherQueue?.TryEnqueue(() =>
                authItem.Visibility = SupabaseService.Shared.IsAuthenticated ? Visibility.Collapsed : Visibility.Visible);
    }

    // ── Hotkeys ──────────────────────────────────────────────
    private void SetupHotkeys()
    {
        if (_overlayWindow is null || _hotkeys is not null) return;

        _hotkeys = new HotkeyService();
        // Before any key is registered: on AltGr layouts Ctrl+Alt + a letter types a character.
        AltGrGuard.Probe = KeyboardLayoutProbe.TypedWithAltGr;
        _hotkeys.Initialize(_overlayWindow);
        _hotkeys.OnToggleOverlay += ToggleOverlay;
        _hotkeys.OnToggleAppShortcut += () => _dispatcherQueue?.TryEnqueue(ToggleAppVisibility);
        _hotkeys.OnStartStopShortcut += () => _dispatcherQueue?.TryEnqueue(StartOrStopMeetingFromShortcut);
        _hotkeys.OnCheatSheetShortcut += () => _dispatcherQueue?.TryEnqueue(ToggleShortcutCheatSheet);
        _hotkeys.OnCopyAnswerShortcut += () => _dispatcherQueue?.TryEnqueue(() => _overlayWindow?.ViewModel.CopyAnswerFromShortcut());
        _hotkeys.OnPauseShortcut += () => _dispatcherQueue?.TryEnqueue(() => _overlayWindow?.ViewModel.TogglePauseFromShortcut());
        _hotkeys.OnGlanceShortcut += () => _dispatcherQueue?.TryEnqueue(() => _overlayWindow?.ViewModel.ToggleGlanceFromShortcut());
        _hotkeys.OnMoveOverlay += dir =>
            _dispatcherQueue?.TryEnqueue(() => MoveOverlay(dir));
        _hotkeys.OnCaptureScreen += () =>
            _dispatcherQueue?.TryEnqueue(() =>
                EventBus.Shared.PublishScreenCaptureRequested());
        _hotkeys.OnToggleClickThrough += () =>
            _dispatcherQueue?.TryEnqueue(() =>
                AppPreferences.Shared.ClickThrough = !AppPreferences.Shared.ClickThrough);
        _hotkeys.OnRefineShortcut += index =>
            _dispatcherQueue?.TryEnqueue(() => _overlayWindow?.ViewModel.RunMeetingAction(index));
        _hotkeys.OnAnswerNoteShortcut += () =>
            _dispatcherQueue?.TryEnqueue(() => _overlayWindow?.FocusAnswerNote());
        // With screenshots waiting in the stack, "go" means read them (macOS ⌥⌘↩).
        _hotkeys.OnAnswerNowShortcut += () => _dispatcherQueue?.TryEnqueue(() =>
        {
            if (AreaCaptureService.Shared.Attachments.Count > 0) _ = ScreenCaptureViewModel.Shared.AnalyzeStackAsync();
            else EventBus.Shared.PublishExplicitReplyRequested(null);
        });
        _hotkeys.OnSelectAreaShortcut += () => _dispatcherQueue?.TryEnqueue(() => AreaCaptureService.Shared.SelectArea());
        _hotkeys.OnRecaptureShortcut += () => _dispatcherQueue?.TryEnqueue(() => _ = ScreenCaptureViewModel.Shared.RecaptureLastAsync());
        _hotkeys.OnLastCaptureShortcut += () => _dispatcherQueue?.TryEnqueue(() => ScreenCaptureViewModel.Shared.ToggleLastReading());
        // Ctrl+Alt+J / K: the capture panel takes them while it is open; otherwise they page the answer.
        _hotkeys.OnScrollShortcut += step => _dispatcherQueue?.TryEnqueue(() =>
        {
            if (ScreenCaptureViewModel.Shared.IsCodePanelVisible) ScreenCaptureViewModel.Shared.Scroll(step);
            else _overlayWindow?.ScrollAnswer(step);
        });
        _hotkeys.OnBrowseAnswerShortcut += step => _dispatcherQueue?.TryEnqueue(() => _overlayWindow?.BrowseAnswer(step));
        _hotkeys.OnStopAnswerShortcut += () => _dispatcherQueue?.TryEnqueue(() => _overlayWindow?.ViewModel.StopAnswerFromShortcut());
        _hotkeys.OnAlternatesShortcut += () => _dispatcherQueue?.TryEnqueue(() => _overlayWindow?.ViewModel.AlternatesFromShortcut());
        // Esc exists only for the seconds an answer is being written.
        _overlayWindow.ViewModel.PropertyChanged += (_, e) =>
        {
            if (_overlayWindow?.ViewModel is not { } vm) return;
            if (e.PropertyName is nameof(OverlayViewModel.IsGenerating) or nameof(OverlayViewModel.IsGeneratingIntent))
                _hotkeys?.SetAnswerWritingShortcutsEnabled(vm.IsGenerating || vm.IsGeneratingIntent);
            // Alt+Down / Up scroll the answer only while it is on screen.
            else if (e.PropertyName is nameof(OverlayViewModel.IsExpanded))
                _hotkeys?.SetAnswerVisible(vm.IsExpanded);
        };
        RefreshOnScreenShortcuts();
        _hotkeys.SetAnswerVisible(_overlayWindow.ViewModel.IsExpanded);
        StartShortcutHintPolling();
        _hotkeys.OnCapturePanelTab += () => _dispatcherQueue?.TryEnqueue(() => ScreenCaptureViewModel.Shared.CycleTab());
        _hotkeys.OnCustomShortcut += slot => _dispatcherQueue?.TryEnqueue(() => RunCustomShortcut(slot));
        // A key was rebound, reset, made or switched off in Settings: register again from the new choices.
        ShortcutBindingStore.Current.Changed += () => _dispatcherQueue?.TryEnqueue(() => _hotkeys?.RefreshBindings());
        ScreenCaptureViewModel.Shared.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(ScreenCaptureViewModel.IsCodePanelVisible))
                _hotkeys?.SetCapturePanelShortcutsEnabled(ScreenCaptureViewModel.Shared.IsCodePanelVisible);
        };
        WireCompanionPhone();
        // A captured area (or why it failed) belongs in the composer: bring it up,
        // also when Ctrl+Alt+A was pressed with the overlay out of the way.
        AreaCaptureService.Shared.Changed += () => _dispatcherQueue?.TryEnqueue(() =>
        {
            var area = AreaCaptureService.Shared;
            if (area.AttachmentBase64 is not null || area.ErrorMessage is not null) _overlayWindow?.FocusAnswerNote();
        });
    }

    // ── Key hints (hold Ctrl+Alt) ────────────────────────────

    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _hintTimer;
    private DateTime? _hintChordSince;

    /// <summary>
    /// Holding Ctrl+Alt for a moment lists the overlay's keys (macOS ShortcutHintState). The key state is
    /// polled rather than hooked: a low-level keyboard hook sees every key typed in every app.
    /// </summary>
    private void StartShortcutHintPolling()
    {
        if (_hintTimer is not null || _dispatcherQueue is null) return;
        _hintTimer = _dispatcherQueue.CreateTimer();
        _hintTimer.Interval = TimeSpan.FromMilliseconds(100);
        _hintTimer.Tick += (_, _) => TickShortcutHints();
        _hintTimer.Start();
    }

    private void TickShortcutHints()
    {
        if (_overlayWindow?.ViewModel is not { } vm) return;
        static bool Down(int vk) => (NativeKeyState.GetAsyncKeyState(vk) & 0x8000) != 0;
        var held = !_appHiddenByUser && ShortcutBindingStore.Current.IsEnabled
            && ShortcutCatalog.IsHintChord(Down(0x11), Down(0x12), Down(0x10), Down(0x5B) || Down(0x5C));
        if (!held)
        {
            _hintChordSince = null;
            vm.IsShortcutHintVisible = false;
            return;
        }
        _hintChordSince ??= DateTime.UtcNow;
        vm.IsShortcutHintVisible = DateTime.UtcNow - _hintChordSince.Value >= ShortcutCatalog.HintHoldDelay;
    }

    private static class NativeKeyState
    {
        [System.Runtime.InteropServices.DllImport("user32.dll")]
        internal static extern short GetAsyncKeyState(int vKey);
    }

    /// <summary>
    /// A second Ctrl+Alt+G inside this window ends the meeting. Ending by accident throws away the
    /// live session, so the first press only asks (macOS UnifiedWindowController.stopConfirmDeadline).
    /// </summary>

    /// <summary>
    /// Ctrl+Alt+G. Not in a meeting: opens the start check, and a second press starts it. In a
    /// meeting: asks to end it, and a second press inside three seconds does.
    /// </summary>
    private void StartOrStopMeetingFromShortcut()
    {
        var viewModel = _overlayWindow?.ViewModel;
        if (viewModel is null || !viewModel.IsListening)
        {
            viewModel?.DisarmStop();
            if (_overlayWindow?.TryStartFromOpenPreflight() == true) return;
            _ = StartMeetingFromShortcutAsync();
            return;
        }

        if (!viewModel.CanToggleMeeting) return;
        if (viewModel.ConfirmStop(TimeSpan.Zero))
        {
            viewModel.ShowShortcutFeedback("Meeting ended", "\uE71A");
            viewModel.EndMeetingConfirmed();
            return;
        }

        // The question is drawn in the overlay, so it has to be on screen.
        RevealOverlay();
        viewModel.ShowShortcutFeedback(
            $"Press {ShortcutCatalog.Label("startStop")} again to end the meeting", "\uE71A", OverlayViewModel.StopConfirmWindow.TotalSeconds);
    }

    private async Task StartMeetingFromShortcutAsync()
    {
        try { await StartCalendarMeetingAsync(); }
        catch (Exception ex) { AppLogger.Core.Error("Start from shortcut failed", ex); }
    }

    /// <summary>Ctrl+Alt+/: the cheat sheet is part of the overlay, so the overlay has to be showing.</summary>
    private void ToggleShortcutCheatSheet()
    {
        if (_overlayWindow is null) ShowOverlay();
        RevealOverlay();
        _overlayWindow?.ViewModel.ToggleCheatSheet();
    }

    /// <summary>Brings the overlay back if Ctrl+Shift+Space (or the tray) hid it.</summary>
    private void RevealOverlay()
    {
        if (_overlayWindow is null) { ShowOverlay(); return; }
        if (_overlayWindow.AppWindow?.IsVisible != true) _overlayWindow.AppWindow?.Show();
    }

    /// <summary>
    /// macOS DockPresence parity: with stealth on, Settings stays out of the taskbar and
    /// Alt+Tab, where a shared screen would show it. The overlay is a tool window already.
    /// </summary>
    private static void ApplyTaskbarPresence(Microsoft.UI.Xaml.Window window)
    {
        try { window.AppWindow.IsShownInSwitchers = !AppPreferences.Shared.StealthMode; }
        catch (Exception ex) { AppLogger.Core.Warning($"Taskbar presence update failed: {ex.Message}"); }
    }

    /// <summary>
    /// The capture panel for the phone's Screen tab (macOS LocalWebServer.screenState):
    /// the reading, and for a problem the solution, checks and follow-ups.
    /// </summary>
    private static Dictionary<string, object?>? ScreenStateForPhone(ScreenCaptureViewModel capture)
    {
        if (capture.RecordCount == 0) return null;
        var analysis = capture.AnalysisResult;
        var screen = new Dictionary<string, object?>
        {
            ["id"] = $"{capture.CurrentIndex}:{capture.RecordCount}",
            ["source"] = capture.SourceName,
            ["busy"] = capture.IsBusyOnCurrent,
            ["status"] = capture.StatusText,
            ["position"] = capture.RecordCount > 1 ? $"{capture.CurrentIndex + 1} of {capture.RecordCount}" : "",
            ["reading"] = analysis is not null,
            ["kind"] = analysis?.ScreenKind is { Length: > 0 } kind ? kind : "Screen",
        };
        if (analysis is not null)
        {
            screen["headline"] = analysis.HasInsight ? analysis.Headline : "Couldn't read that";
            screen["say"] = analysis.Say;
            screen["points"] = analysis.KeyPoints.ToArray();
            screen["ask"] = analysis.Ask;
            screen["watch"] = analysis.WatchOut;
            screen["problem"] = analysis.ProblemStatement;
            screen["examples"] = analysis.Examples;
            screen["debugging"] = capture.IsDebugging;
            screen["followUps"] = capture.FollowUpLabels.ToArray();
        }
        if (capture.CodeSolution is { } solution)
        {
            screen["solution"] = new Dictionary<string, object?>
            {
                ["approach"] = solution.Approach,
                ["language"] = solution.Language,
                ["time"] = solution.TimeComplexity,
                ["space"] = solution.SpaceComplexity,
                ["code"] = solution.Code,
                ["changes"] = solution.Changes,
                ["checks"] = solution.Checks.ToArray(),
                ["passing"] = solution.PassingChecks,
                ["edgeCases"] = solution.EdgeCases.ToArray(),
                ["explanation"] = solution.Explanation,
                ["changedLines"] = capture.ChangedSolutionLines.ToArray(),
            };
        }
        if (capture.Note is { } note)
            screen["note"] = new Dictionary<string, object?> { ["label"] = note.Label, ["text"] = note.Text, ["streaming"] = note.IsStreaming };
        return screen;
    }

    private long _meetingStartedAtMs;
    private string? _replyNotice;

    /// <summary>
    /// The phone companion (macOS LocalWebServer.pushState / handleCommandText): what the
    /// phone shows, and what each verified phone command does.
    /// </summary>
    private void WireCompanionPhone()
    {
        var server = LocalWebServer.Shared;
        server.StateProvider = () =>
        {
            var vm = _overlayWindow?.ViewModel;
            var area = AreaCaptureService.Shared;
            var prefs = AppPreferences.Shared;
            var listening = vm?.IsListening ?? false;
            return new Dictionary<string, object?>
            {
                ["meeting"] = listening,
                ["paused"] = false,
                ["startedAt"] = listening ? _meetingStartedAtMs : 0,
                ["mode"] = ReplyModePolicy.Title(ReplyModePolicy.Parse(prefs.ReplyMode)),
                ["chips"] = vm?.MeetingActionChips.Select(chip => chip.Label).ToArray() ?? Array.Empty<string>(),
                ["generating"] = vm?.IsGenerating ?? false,
                ["canAnswer"] = ConversationContextManager.Shared.History.Any(turn => turn.Speaker == "interviewer"),
                ["stealth"] = prefs.StealthMode,
                ["capturing"] = area.IsSelecting,
                ["notice"] = _replyNotice,
                ["error"] = area.ErrorMessage,
                ["attachment"] = area.AttachmentJpeg is { } latest ? Convert.ToBase64String(latest) : null,
                ["attachments"] = area.Attachments.Select(Convert.ToBase64String).ToArray(),
                ["canAddAttachment"] = area.CanAddAttachment,
                ["screen"] = ScreenStateForPhone(ScreenCaptureViewModel.Shared),
            };
        };
        server.HistoryProvider = () => (_overlayWindow?.ViewModel.RecentAnswers ?? Array.Empty<ResponseHistoryItem>())
            .Select(item => new Dictionary<string, object?>
            {
                ["id"] = Guid.NewGuid().ToString(),
                ["text"] = item.Text,
                ["question"] = item.Question,
                ["category"] = item.Category,
            })
            .ToList();
        server.CommandReceived += command => _dispatcherQueue?.TryEnqueue(() =>
        {
            var vm = _overlayWindow?.ViewModel;
            var area = AreaCaptureService.Shared;
            // The phone cannot capture or ask with no meeting running (macOS requiresMeeting).
            if (command is not (CompanionCommand.AnswerNow or CompanionCommand.Refine or CompanionCommand.ClearAttachment)
                && vm is not null && !vm.IsListening)
            {
                area.Report(AreaCaptureService.NoMeetingReason);
                return;
            }
            switch (command)
            {
                case CompanionCommand.AnswerNow:
                    EventBus.Shared.PublishExplicitReplyRequested(null);
                    break;
                case CompanionCommand.Refine refine:
                    vm?.RunMeetingAction(refine.Index);
                    break;
                case CompanionCommand.Ask ask when vm is not null && vm.CanSendNote:
                    if (area.AttachmentBase64 is { } image)
                    {
                        vm.AskAboutImage(ask.Text, image);
                        area.Clear();
                    }
                    else if (!string.IsNullOrWhiteSpace(ask.Text))
                    {
                        vm.SendNote(ask.Text);
                    }
                    break;
                case CompanionCommand.CaptureScreen:
                    area.CaptureFullScreen();
                    break;
                case CompanionCommand.ClearAttachment:
                    area.Clear();
                    break;
                case CompanionCommand.ReadStack:
                    _ = ScreenCaptureViewModel.Shared.AnalyzeStackAsync();
                    break;
                case CompanionCommand.CaptureFollowUp followUp:
                    _ = ScreenCaptureViewModel.Shared.RunFollowUpAsync(followUp.Index);
                    break;
            }
        });
        AreaCaptureService.Shared.Changed += server.NotifyStateChanged;
        // The phone's Screen tab follows the capture panel, including a streaming solution.
        // One update of the panel raises many property changes; they are coalesced into
        // one push per ~120 ms (macOS scheduleStatePush), or every token would resend the state.
        var screenPushPending = false;
        ScreenCaptureViewModel.Shared.PropertyChanged += (_, _) =>
        {
            if (screenPushPending) return;
            screenPushPending = true;
            _dispatcherQueue?.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, async () =>
            {
                await Task.Delay(120);
                screenPushPending = false;
                server.NotifyStateChanged();
            });
        };
        EventBus.Shared.OnReplyRoutingNotice += notice => { _replyNotice = notice; server.NotifyStateChanged(); };
        EventBus.Shared.OnIntentGenerationStateChanged += _ => server.NotifyStateChanged();
        EventBus.Shared.OnSessionEvent += evt =>
        {
            if (evt.Type == SessionEventType.Started) _meetingStartedAtMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
            server.NotifyStateChanged();
        };
        AppPreferences.Shared.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName is nameof(AppPreferences.ReplyMode) or nameof(AppPreferences.StealthMode)) server.NotifyStateChanged();
        };
    }

    /// <summary>While Settings records a new key every hotkey is released, so pressing the key being replaced records it.</summary>
    public void SetShortcutRecording(bool recording) => _hotkeys?.SetRecording(recording);

    /// <summary>
    /// A shortcut the user made: sends its prompt as a private note, which steers the answer on screen or asks a
    /// new question (macOS runCustomShortcut).
    /// </summary>
    private void RunCustomShortcut(int slot)
    {
        var custom = ShortcutBindingStore.Current.Custom;
        if (slot < 0 || slot >= custom.Count) return;
        var shortcut = custom[slot];
        var viewModel = _overlayWindow?.ViewModel;
        if (viewModel is null) return;
        if (!viewModel.CanSendNote)
        {
            RevealOverlay();
            viewModel.ShowShortcutFeedback($"“{shortcut.Name}” can’t run right now", "\uE783");
            return;
        }
        RevealOverlay();
        viewModel.SendNote(shortcut.Prompt);
        viewModel.ShowShortcutFeedback(shortcut.Name, "\uE945");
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
            // Sign-in is a window of its own, so the overlay's capture exclusion never covered it.
            WindowStealthManager.Apply(_authWindow, AppPreferences.Shared.StealthMode && !RuntimeLaunchOptions.ReviewUI);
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
        await StopMeetingAsync();
        await SupabaseService.Shared.SignOutAsync();
        _overlayWindow?.ViewModel.ResetForAccountChange();
        ProfileManager.Shared.ReloadForUser(null);
        SessionStore.Shared.ReloadForUser(null);
        ConversationContextManager.Shared.Clear();
        // Capture is not auto-restarted — the user starts a new meeting via the button
        // (macOS parity: signing out stops the pipeline and waits for an explicit start).
    }

    // ── Settings ──────────────────────────────────────────────
    public void ShowSettingsWindow(int? tabIndex = null)
    {
        ClearHiddenByUser();
        // Keep the live window's size, draft text and selected section, as Mac does.
        // Activate only a newly-created window; use native foregrounding for reuse.
        if (TryFocusSettingsWindow(tabIndex)) return;
        AppLogger.Core.Info($"ShowSettingsWindow(tab={tabIndex}); existingRef={_settingsWindow is not null}");
        try
        {
            if (_settingsWindow is not null)
            {
                var stale = _settingsWindow;
                _settingsWindow = null;
                try { stale.Close(); }
                catch (Exception ex) { AppLogger.Core.Warning($"Closing stale settings window failed: {ex.Message}"); }
            }

            var window = new SettingsWindow();
            _settingsWindow = window;
            ApplyTaskbarPresence(window);
            WindowStealthManager.Apply(window, AppPreferences.Shared.StealthMode && !RuntimeLaunchOptions.ReviewUI);

            // Only clear the field if THIS window is still the current one (guards against a
            // late Closed event from a window we already replaced).
            window.Closed += (_, _) =>
            {
                AppLogger.Core.Info("Settings window Closed");
                if (!ReferenceEquals(_settingsWindow, window)) return;
                _settingsWindow = null;

                // Bring the control bar back exactly as it was before Settings opened.
                RestoreOverlayAfterSettings();
            };

            if (tabIndex is { } requestedTab) window.SelectTab(requestedTab);

            // macOS hides the floating control bar while Settings is open: the bar is an
            // always-on-top panel, so leaving it up means it hovers over the very window the
            // user just asked to look at. Hiding it (rather than only dropping topmost) is what
            // the Mac does, and it also removes the topmost tug-of-war this code used to run.
            HideOverlayForSettings();

            WindowFader.SetAlpha(window, 0);    // the entrance fades it up (SettingsWindow.PlayEntrance)
            window.Activate();                 // exactly once, on a fresh window
            WindowHelper.BringToFront(window);  // Win32 — safe, ensures foreground
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to open settings window", ex);
            _settingsWindow = null;
            RestoreOverlayAfterSettings();
        }
    }

    private bool TryFocusSettingsWindow(int? tabIndex)
    {
        if (_settingsWindow is not { } window) return false;
        try
        {
            // A closed WinUI window cannot be reactivated; its Content access throws.
            if (window.Content is null) return false;
            if (tabIndex is { } requestedTab) window.SelectTab(requestedTab);
            HideOverlayForSettings();
            WindowHelper.BringToFront(window);
            return true;
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Existing settings window could not be focused: {ex.Message}");
            return false;
        }
    }

    /// <summary>Whether the control bar was on screen when Settings took over.</summary>
    private bool _overlayHiddenBySettings;

    /// <summary>
    /// Hide the always-on-top control bar for the duration of the Settings window, matching
    /// macOS. Remembers whether it was actually visible so closing Settings does not summon a
    /// bar the user had deliberately dismissed.
    /// </summary>
    private void HideOverlayForSettings()
    {
        if (_overlayWindow is null) return;
        try
        {
            var appWindow = _overlayWindow.AppWindow;
            // Refocusing Settings must not forget that it originally hid the bar.
            if (appWindow?.IsVisible != true) return;
            _overlayHiddenBySettings = true;
            appWindow.Hide();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Hiding overlay for settings failed: {ex.Message}");
            _overlayHiddenBySettings = false;
        }
    }

    private bool _appearancePreviewActive;
    private const int AppearanceFadeMs = 150;

    /// <summary>
    /// "Hold the slider to preview" (macOS <c>AppearancePreviewController.begin</c>): Settings fades out and
    /// the overlay shows a sample conversation at the live opacity and text size. The slider keeps tracking
    /// the drag while Settings is invisible. Fades follow the macOS 0.15 s.
    /// </summary>
    public void BeginAppearancePreview()
    {
        if (_overlayWindow is null || _settingsWindow is null) return;
        if (_appearancePreviewActive) { _overlayWindow.UpdateAppearanceDemo(); return; }
        _appearancePreviewActive = true;
        try
        {
            // Appear transparent, then fade: the panel must never flash in at full strength.
            WindowFader.SetAlpha(_overlayWindow, 0);
            _overlayWindow.BeginAppearanceDemo();
            if (_overlayWindow.AppWindow?.IsVisible != true) _overlayWindow.AppWindow?.Show(false);
            WindowHelper.SetTopmost(_overlayWindow, true);
            WindowFader.Fade(_overlayWindow, 0, 255, AppearanceFadeMs);
            WindowFader.Fade(_settingsWindow, 255, 0, AppearanceFadeMs);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Appearance preview failed: {ex.Message}");
            EndAppearancePreview(immediate: true);
        }
    }

    /// <summary>The slider moved: redraw the sample at its values.</summary>
    public void UpdateAppearancePreview(double? opacity = null, double? fontSize = null) =>
        _overlayWindow?.UpdateAppearanceDemo(opacity, fontSize);

    /// <summary>The slider was let go (or Settings closed): the sample fades away and Settings comes back.</summary>
    public void EndAppearancePreview(bool immediate = false)
    {
        if (!_appearancePreviewActive) return;
        _appearancePreviewActive = false;
        var overlay = _overlayWindow;
        var settings = _settingsWindow;
        var ms = immediate ? 0 : AppearanceFadeMs;
        try
        {
            if (settings is not null) WindowFader.Fade(settings, 0, 255, ms);
            if (overlay is null) return;
            void Finish()
            {
                overlay.EndAppearanceDemo();
                // Settings keeps the overlay out of the way while it is open, so put it back there.
                if (_overlayHiddenBySettings) { try { overlay.AppWindow?.Hide(); } catch { } }
                WindowFader.SetAlpha(overlay, 255);
            }
            if (overlay.AppWindow?.IsVisible == true) WindowFader.Fade(overlay, 255, 0, ms, Finish);
            else Finish();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Ending appearance preview failed: {ex.Message}");
        }
    }
    private void RestoreOverlayAfterSettings()
    {
        // Closing Settings mid-preview must not strand an invisible window or a half-sized overlay.
        EndAppearancePreview(immediate: true);
        if (_overlayWindow is null || !_overlayHiddenBySettings) return;
        _overlayHiddenBySettings = false;
        try
        {
            _overlayWindow.ApplyPreferredWidth();
            _overlayWindow.AppWindow?.Show();
            WindowHelper.SetTopmost(_overlayWindow, true);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Restoring overlay after settings failed: {ex.Message}");
        }
    }

    // ── Event Handlers ──────────────────────────────────────────
    // ── URL Scheme Handler (Phase 6) ─────────────────────────

    /// <summary>
    /// Routes a meetingflow:// URI to the appropriate handler.
    ///
    /// Supported paths:
    ///   meetingflow://auth/callback   — Supabase OAuth redirect
    ///   meetingflow://calendar        — Google / Outlook calendar sign-in result
    ///   meetingflow://subscription    — Opens subscription settings tab
    ///   meetingflow://settings        — Opens settings (optional deep-link)
    /// </summary>
    private void HandleUrlActivation(Uri uri)
    {
        if (uri.Scheme.Equals("meetingflow", StringComparison.OrdinalIgnoreCase)
            && uri.Host.Equals("auth", StringComparison.OrdinalIgnoreCase)
            && string.IsNullOrEmpty(uri.UserInfo)
            && uri.IsDefaultPort
            && uri.AbsolutePath.Equals("/callback", StringComparison.Ordinal))
        {
            // Forward the full URI to Supabase for token exchange
            AppLogger.Auth.Info($"Auth callback received: host={uri.Host} path={uri.AbsolutePath}");
            _dispatcherQueue?.TryEnqueue(async () =>
            {
                try { await SupabaseService.Shared.HandleOAuthCallbackAsync(uri.ToString()); }
                catch (Exception ex) { AppLogger.Auth.Error("OAuth callback failed", ex); }
            });
            return;
        }

        // meetingflow://calendar?status=connected — the calendar-oauth function sends the browser here
        // after a Google / Outlook sign-in. It carries a result word only, never a token.
        if (uri.Host.Equals("calendar", StringComparison.OrdinalIgnoreCase))
        {
            AppLogger.Core.Info("URL activation: calendar sign-in returned");
            _dispatcherQueue?.TryEnqueue(async () =>
            {
                try
                {
                    await CloudCalendarService.Shared.HandleCallbackAsync(uri);
                    ShowSettingsWindow(tabIndex: SettingsViewModel.HistoryTabIndex);
                }
                catch (Exception ex) { AppLogger.Net.Warning($"Calendar callback failed: {ex.GetType().Name}"); }
            });
            return;
        }

        if (uri.Host.Equals("signin", StringComparison.OrdinalIgnoreCase))
        {
            AppLogger.Auth.Info("URL activation: starting Google sign-in");
            _dispatcherQueue?.TryEnqueue(async () =>
            {
                try { await SupabaseService.Shared.SignInWithGoogleAsync(); }
                catch (Exception ex) { AppLogger.Auth.Error("Deep-link sign-in failed", ex); }
            });
            return;
        }

        if (uri.Host.Equals("subscription", StringComparison.OrdinalIgnoreCase)
            || uri.Host.Equals("billing", StringComparison.OrdinalIgnoreCase))
        {
            AppLogger.Core.Info("URL activation: opening subscription settings");

            // A cancelled checkout changed nothing: just return to the plans
            // (macOS handleSubscriptionURL does not sync on /cancel).
            if (uri.AbsolutePath.StartsWith("/cancel", StringComparison.OrdinalIgnoreCase))
            {
                _dispatcherQueue?.TryEnqueue(() => ShowSettingsWindow(tabIndex: SettingsViewModel.SubscriptionTabIndex));
                return;
            }

            _dispatcherQueue?.TryEnqueue(async () =>
            {
                try
                {
                    await SubscriptionService.Shared.SyncSubscriptionAsync();
                    await SubscriptionService.Shared.RefreshAsync();
                }
                catch (Exception ex)
                {
                    AppLogger.Net.Warning($"Post-checkout subscription sync failed: {ex.Message}");
                }
                ShowSettingsWindow(tabIndex: SettingsViewModel.SubscriptionTabIndex);
                // A credit pack is granted by the webhook, not the sync, and can
                // land a few seconds after the browser returns.
                foreach (var delay in new[] { 3, 6 })
                {
                    await Task.Delay(TimeSpan.FromSeconds(delay));
                    try { await SubscriptionService.Shared.RefreshAsync(); }
                    catch (Exception ex) { AppLogger.Net.Warning($"Post-checkout refresh failed: {ex.Message}"); }
                }
            });
            return;
        }

        if (uri.Host.Equals("settings", StringComparison.OrdinalIgnoreCase))
        {
            // macOS routes meetingflow://settings/<tab>; the query form stays supported.
            var tabParam = HttpUtility.ParseQueryString(uri.Query).Get("tab");
            if (string.IsNullOrWhiteSpace(tabParam))
            {
                var pathTab = Uri.UnescapeDataString(uri.AbsolutePath).Replace("/", string.Empty).Trim();
                tabParam = pathTab.Length == 0 ? null : pathTab;
            }
            _dispatcherQueue?.TryEnqueue(async () =>
            {
                EventBus.Shared.PublishSettingsOpenRequested(tabParam);
                // The billing portal returns here: a plan change, cancellation
                // or card update made there must show without waiting for a poll.
                try { await SubscriptionService.Shared.RefreshIfStaleAsync(TimeSpan.Zero); await BasicSyncService.Shared.SyncAsync(); }
                catch (Exception ex) { AppLogger.Net.Warning($"Post-portal refresh failed: {ex.Message}"); }
            });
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
            if (string.Equals(
                    AppPreferences.Shared.TranscriptionRoutingMode,
                    "cloud_quality",
                    StringComparison.OrdinalIgnoreCase))
                return;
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
        // RegisterHotKey belongs to the thread that owns the overlay window.
        if (evt.Type is SessionEventType.Started or SessionEventType.Stopped)
        {
            var running = evt.Type == SessionEventType.Started;
            _dispatcherQueue?.TryEnqueue(() =>
            {
                _hotkeys?.SetMeetingShortcutsEnabled(running);
                RefreshOnScreenShortcuts(running);
            });
        }
    }

    private void HandleResponseComplete(ResponseCompleteEvent evt)
    {
        if (!evt.IsRefinement) _questionsAnswered++;
    }

    private async void HandleSupabaseStateChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName != nameof(SupabaseService.IsAuthenticated))
            return;

        var previousAuthentication = _lastObservedAuthentication;
        _lastObservedAuthentication = SupabaseService.Shared.IsAuthenticated;

        if (SupabaseService.Shared.IsAuthenticated)
        {
            var userId = SupabaseService.Shared.CurrentUser?.Id;
            ProfileManager.Shared.ReloadForUser(userId);
            SessionStore.Shared.ReloadForUser(userId);

            try { await SubscriptionService.Shared.RefreshAsync(); }
            catch (Exception ex) { AppLogger.Core.Error("Failed to refresh subscription", ex); }

            await BasicSyncService.Shared.StartAsync(userId, _dispatcherQueue);

            if (!RuntimeLaunchOptions.AuthPreview) _dispatcherQueue?.TryEnqueue(() => _authWindow?.ShowSignedInAndClose());
        }
        else
        {
            await BasicSyncService.Shared.StartAsync(null);
            await StopMeetingAsync();
            _overlayWindow?.ViewModel.ResetForAccountChange();
            ProfileManager.Shared.ReloadForUser(null);
            SessionStore.Shared.ReloadForUser(null);
            ConversationContextManager.Shared.Clear();

            // A real sign-out clears persistent settings, as on macOS. A session restore
            // also starts from "signed out" and must not.
            if (AppPreferences.ShouldResetOnSignOut(previousAuthentication, false))
            {
                AppPreferences.Shared.ResetForSignOut();
                _dispatcherQueue?.TryEnqueue(() =>
                {
                    _settingsWindow?.Close();
                    _onboardingWindow?.Close();
                });
            }
        }
    }

    // ── Cleanup ──────────────────────────────────────────────
    /// <summary>
    /// Restarts into a downloaded update. Never interrupts a live meeting: the
    /// update then installs when the app quits afterwards. Returns whether it restarted.
    /// </summary>
    internal bool RestartToApplyUpdate()
    {
        if (_updates is not { HasPendingUpdate: true } || IsSessionRunning) return false;
        ShutdownApplication(restartForUpdate: true);
        return true;
    }

    /// <summary>A user-chosen quit: confirm first while a meeting is live.</summary>
    private void QuitFromUser()
    {
        if (IsSessionRunning && !WindowHelper.ConfirmQuitDuringMeeting()) return;
        ShutdownApplication();
    }

    private void ShutdownApplication(bool restartForUpdate = false)
    {
        EventBus.Shared.PublishAppWillTerminate();
        ProfileManager.Shared.FlushPendingSave();
        StopMeeting();
        _session?.Dispose();
        _session = null;
        try { LocalWebServer.Shared.Stop(); } catch { /* best-effort */ }
        MemoryPressureResponder.Shared.Stop();
        MemoryPressureHandler.Shared.Dispose();
        _hotkeys?.Dispose();
        _trayIcon?.Dispose();
        _trayNativeIcon?.Dispose();
        _overlayWindow?.Close();
        _settingsWindow?.Close();
        _authWindow?.Close();
        _updates?.ApplyOnExit(restartForUpdate);
        AppLogger.Shutdown();
        Environment.Exit(0);
    }
}
