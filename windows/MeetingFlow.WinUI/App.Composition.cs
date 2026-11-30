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

    // ── Composition ───────────────────────────────────────────
    private void ComposeRuntime()
    {
        // EventBus subscriptions
        EventBus.Shared.OnSessionEvent += HandleSessionEvent;
        EventBus.Shared.OnResponseComplete += HandleResponseComplete;
        EventBus.Shared.OnOpenAuthRequested += () => _dispatcherQueue?.TryEnqueue(ShowSignIn);
        EventBus.Shared.OnSettingsOpenRequested += tab =>
        {
            int? tabIndex = ResolveSettingsTab(tab);
            if (string.Equals(tab, "profile-new", StringComparison.OrdinalIgnoreCase))
                Views.SettingsWindow.PendingNewProfile = true;
            else if (tab?.ToLowerInvariant() is "shortcuts" or "hotkeys" or "keybindings")
                Views.SettingsWindow.RequestShortcutsFocus();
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
                else _ = StopMeetingAsync(showReportNotice: true);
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
        SupabaseService.Shared.GoogleSignInCompleted += HandleGoogleSignInCompleted;

        // Phase 6: Wire URL scheme (protocol) activation handler for meetingflow:// deep links
        try { AppInstance.GetCurrent().Activated += OnAppInstanceActivated; }
        catch (Exception ex) { AppLogger.Core.Warning($"Protocol activation hook failed: {ex.Message}"); }

        InitializeStealthPolicy();

        // Initialize memory pressure monitoring
        _ = MemoryPressureHandler.Shared;
        MemoryPressureResponder.Shared.Start();
    }
    private static int? ResolveSettingsTab(string? tab) => ResolvePrimarySettingsTab(tab) ?? ResolveSecondarySettingsTab(tab);

    private static int? ResolvePrimarySettingsTab(string? tab) => tab?.ToLowerInvariant() switch
            {
                // The first name in each group is the macOS SettingsTab raw value, so
                // meetingflow://settings/<Tab> lands on the same destination.
                "interview setup" or "profile" or "profile-new" or "general" or "interview" => SettingsViewModel.ProfileTabIndex,
                "audio & models" or "ai" or "model" or "audio" => SettingsViewModel.AudioTabIndex,
                "appearance" or "overlay & assistance" or "shortcuts" or "hotkeys" or "keybindings" => SettingsViewModel.AppearanceTabIndex,
                "mobile sync" or "mobile" or "sync" or "phone companion" => SettingsViewModel.MobileSyncTabIndex,
                _ => null
            };

    private static int? ResolveSecondarySettingsTab(string? tab) => tab?.ToLowerInvariant() switch
    {
                "history & data" or "history" or "meetings" => SettingsViewModel.HistoryTabIndex,
                "subscription" or "billing" or "plan & billing" => SettingsViewModel.SubscriptionTabIndex,
                "data & privacy" or "privacy" or "data" => SettingsViewModel.DataPrivacyTabIndex,
                "about & support" or "about" or "support" or "help" or "updates" => SettingsViewModel.AboutTabIndex,
        _ => null
    };
}
