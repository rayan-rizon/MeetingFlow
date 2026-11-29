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

    private void HandleGoogleSignInCompleted() => _dispatcherQueue?.TryEnqueue(ReturnToSignedInWindow);

    private void ReturnToSignedInWindow()
    {
        if (_onboardingWindow is { } onboarding)
        {
            WindowHelper.BringToFront(onboarding);
            if (AppPreferences.Shared.OnboardingComplete)
            {
                onboarding.Closed -= ReturnToSignedInShellAfterClose;
                onboarding.Closed += ReturnToSignedInShellAfterClose;
            }
            return;
        }

        ShowSignedInShell();
    }

    private void ReturnToSignedInShellAfterClose(object sender, WindowEventArgs args) =>
        _dispatcherQueue?.TryEnqueue(ShowSignedInShell);

    private void ShowSignedInShell()
    {
        ClearHiddenByUser();
        if (TryFocusSettingsWindow(tabIndex: null)) return;

        RevealOverlay();
        if (_overlayWindow is { } overlay)
            WindowHelper.BringToFront(overlay);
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

    /// <summary>The last account the per-account local stores were pointed at.</summary>
    private string? _scopeOwnerId;

    /// <summary>
    /// Re-points everything held per account at <paramref name="userId"/> (null = signed out):
    /// the response cache, the writing-style samples and the companion server. Without this
    /// the next account saw the previous one's cached answers and writing samples, and a
    /// phone paired to the previous account kept receiving the new account's meeting.
    /// </summary>
    private void SwitchLocalAccountScope(string? userId)
    {
        var previous = _scopeOwnerId;
        _scopeOwnerId = userId;
        try { ResponseCache.Shared.SwitchScope(userId); }
        catch (Exception ex) { AppLogger.Core.Error("Response cache scope switch failed", ex); }
        try { WritingStyleStore.Shared.Load(LocalDataScope.ScopeIdFor(userId)); }
        catch (Exception ex) { AppLogger.Core.Error("Writing style scope switch failed", ex); }
        try
        {
            // A new server run issues a new pairing key, which drops the old phone.
            if (previous is not null && !string.Equals(previous, userId, StringComparison.Ordinal))
                LocalWebServer.Shared.Stop();
            if (userId is not null && AppPreferences.Shared.CompanionModeEnabled && !LocalWebServer.Shared.IsRunning)
                LocalWebServer.Shared.Start();
        }
        catch (Exception ex) { AppLogger.Core.Error("Companion server restart failed", ex); }
    }

    private async Task SignOutAsync()
    {
        await StopMeetingAsync();
        await SupabaseService.Shared.SignOutAsync();
        _overlayWindow?.ViewModel.ResetForAccountChange();
        ProfileManager.Shared.ReloadForUser(null);
        SessionStore.Shared.ReloadForUser(null);
        ConversationContextManager.Shared.Clear();
        SwitchLocalAccountScope(null);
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
            SwitchLocalAccountScope(userId);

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
            SwitchLocalAccountScope(null);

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
