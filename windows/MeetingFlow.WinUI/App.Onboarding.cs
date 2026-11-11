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
}
