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

public sealed partial class App
{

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
        if (RuntimeLaunchOptions.LayoutStyleOverride is { } reviewStyle)
            AppPreferences.Shared.OverlayLayoutStyle = reviewStyle;
        if (RuntimeLaunchOptions.ThemeOverride is { } reviewTheme)
            AppPreferences.Shared.Theme = reviewTheme;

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
        else if (!AppPreferences.Shared.OnboardingComplete && !(RuntimeLaunchOptions.ReviewUI && (RuntimeLaunchOptions.ShowSettings || RuntimeLaunchOptions.OpenSettingsAfterMs.HasValue)))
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
        if (RuntimeLaunchOptions.AuthPreview) _dispatcherQueue?.TryEnqueue(ShowSignIn);
        if (RuntimeLaunchOptions.ShowSettings)
            _dispatcherQueue?.TryEnqueue(() => ShowSettingsWindow(RuntimeLaunchOptions.SettingsTab));
        if (RuntimeLaunchOptions.OpenSettingsAfterMs is { } delayMs && _dispatcherQueue?.CreateTimer() is { } openTimer)
        {
            _reviewOpenSettingsTimer = openTimer;   // keep a reference: an unrooted timer can be collected before it fires
            openTimer.Interval = TimeSpan.FromMilliseconds(delayMs);
            openTimer.IsRepeating = false;
            openTimer.Tick += (_, _) => ShowSettingsWindow(RuntimeLaunchOptions.SettingsTab);
            openTimer.Start();
        }
    }

    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _reviewOpenSettingsTimer;

    /// <summary>
    /// Shows what changed, once, the first time an updated version opens. macOS parity:
    /// <c>WhatsNewService.presentIfNeeded</c>. Never blocks startup: any failure is logged.
    /// </summary>
    private void ShowWhatsNewIfUpdated()
    {
        if (RuntimeLaunchOptions.ReviewUI) return;
        try
        {
            string current = AppSupport.CurrentVersion();
            var prefs = AppPreferences.Shared;
            var decision = WhatsNewPolicy.Decide(
                prefs.LastSeenAppVersion, current, ReleaseNotes.LoadBundled(), existingInstall: prefs.OnboardingComplete);
            if (decision.Record) prefs.LastSeenAppVersion = current;
            if (decision.Show is { } release) _dispatcherQueue?.TryEnqueue(() => WhatsNewWindow.Show(release));
        }
        catch (Exception ex) { AppLogger.Core.Warning($"What's New unavailable: {ex.Message}"); }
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

        ShowWhatsNewIfUpdated();

        // Phase 6B: Pre-warm Whisper 2 s after shell start (macOS parity — macOS pre-warms Neural Engine).
        _ = WarmUpWhisperAsync();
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
}
