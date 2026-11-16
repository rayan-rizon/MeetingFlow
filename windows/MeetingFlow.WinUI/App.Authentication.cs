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

    // ── Auth ──────────────────────────────────────────────────
    /// <summary>There is one sign-in screen: the account step of setup. Open it, or bring the
    /// open setup window forward. Someone who already finished setup is only signing back in,
    /// so the window closes once they are.</summary>
    public void ShowSignIn()
    {
        if (_onboardingWindow is { } open)
        {
            open.Activate();
            return;
        }
        TryShowOnboarding(startAtAccount: true, closeAfterSignIn: AppPreferences.Shared.OnboardingComplete);
    }

    private void ToggleAuth()
    {
        if (SupabaseService.Shared.IsAuthenticated)
        {
            _ = SignOutAsync();
            return;
        }
        ShowSignIn();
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
                    // The reset marks setup as not done. With the microphone already allowed
                    // there is nothing to set up: go straight to sign-in and keep setup marked
                    // done, so the app shows once they are back. Otherwise setup shows what is
                    // missing. Detach the old window first: its Closed handler runs later and
                    // must not clear the new window's reference.
                    var stale = _onboardingWindow;
                    _onboardingWindow = null;
                    stale?.Close();
                    if (IsMicrophoneAllowed())
                    {
                        AppPreferences.Shared.OnboardingComplete = true;
                        ShowSignIn();
                    }
                    else
                    {
                        TryShowOnboarding();
                    }
                });
            }
        }
    }
}
