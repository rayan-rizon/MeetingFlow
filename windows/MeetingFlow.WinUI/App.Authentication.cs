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
}
