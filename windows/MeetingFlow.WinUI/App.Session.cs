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

    // ── Meeting Session ─────────────────────────────────────────
    public Task RetryOfflineModelAsync(bool repairDownload = false) => EnsureSession().RetryOfflineModelAsync(repairDownload);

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
        if (_settingsWindow is not null)
        {
            _settingsWindow.Close();
            _settingsWindow = null;
        }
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
        RefreshShortcutConflicts();
        return _overlayWindow.ShowInterviewPreflightAsync(InterviewPreflightService.Current());
    }

    private async Task StopMeetingAsync(bool showReportNotice = false)
    {
        try
        {
            if (_session is not null)
            {
                var notice = await _session.StopSessionAsync().ConfigureAwait(false);
                if (showReportNotice && notice is not null)
                    _dispatcherQueue?.TryEnqueue(() =>
                    {
                        if (_overlayWindow?.ViewModel is { IsListening: false } model)
                            model.ShowCompactNotice(notice, TimeSpan.FromSeconds(4));
                    });
            }
        }
        catch (Exception ex) { AppLogger.Core.Error("Failed to stop meeting session", ex); }
    }

    private void StopMeeting() => StopMeetingAsync().GetAwaiter().GetResult();
}
