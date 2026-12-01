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
            return;
        }

        AppLogger.Core.Info("Secondary app launch redirected; surfacing primary window.");
        _dispatcherQueue?.TryEnqueue(RevealPrimaryUiFromReactivation);
    }

    private void RevealPrimaryUiFromReactivation()
    {
        try
        {
            if (_onboardingWindow is not null && !AppPreferences.Shared.OnboardingComplete)
            {
                _onboardingWindow.Activate();
                WindowHelper.BringToFront(_onboardingWindow);
                return;
            }

            ClearHiddenByUser();
            RevealOverlay();
            if (_overlayWindow is not null)
            {
                WindowHelper.SetCloaked(_overlayWindow, false);
                WindowHelper.SetTopmost(_overlayWindow, true);
                _overlayWindow.Activate();
            }
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Revealing primary window on re-activation failed: {ex.Message}");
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

    // ── Event Handlers ──────────────────────────────────────────
    // ── URL Scheme Handler (Phase 6) ─────────────────────────

    /// <summary>
    /// Routes a meetingflow:// URI to the appropriate handler.
    ///
    /// Supported paths:
    ///   meetingflow://auth/callback   — Supabase OAuth redirect
    ///   meetingflow://open/          — Returns to the desktop after Google sign-in
    ///   meetingflow://calendar        — Google / Outlook calendar sign-in result
    ///   meetingflow://subscription    — Opens subscription settings tab
    ///   meetingflow://settings        — Opens settings (optional deep-link)
    /// </summary>
    private void HandleUrlActivation(Uri uri)
    {
        if (UrlSchemeRegistrar.IsOpenAppActivation(uri))
        {
            if (SupabaseService.Shared.IsAuthenticated)
            {
                ReturnToSignedInWindow();
                SupabaseService.Shared.AcknowledgeGoogleBrowserHandoff();
            }
            return;
        }

        if (IsAuthCallback(uri))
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
            HandleSubscriptionActivation(uri);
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
    private static bool IsAuthCallback(Uri uri) => uri.Scheme.Equals("meetingflow", StringComparison.OrdinalIgnoreCase)
            && uri.Host.Equals("auth", StringComparison.OrdinalIgnoreCase)
            && string.IsNullOrEmpty(uri.UserInfo)
            && uri.IsDefaultPort
            && uri.AbsolutePath.Equals("/callback", StringComparison.Ordinal);

    private void HandleSubscriptionActivation(Uri uri)
    {
        AppLogger.Core.Info("URL activation: opening subscription settings");

        // A cancelled checkout changed nothing: just return to the plans
        // (macOS handleSubscriptionURL does not sync on /cancel).
        if (uri.AbsolutePath.StartsWith("/cancel", StringComparison.OrdinalIgnoreCase))
        {
            _dispatcherQueue?.TryEnqueue(() => ShowSettingsWindow(tabIndex: SettingsViewModel.SubscriptionTabIndex));
            return;
        }

        var query = HttpUtility.ParseQueryString(uri.Query);
        bool isCreditPack = string.Equals(query["purchase"], "pack", StringComparison.OrdinalIgnoreCase)
            || uri.Query.Contains("purchase=pack", StringComparison.OrdinalIgnoreCase);

        bool isSuccess = uri.AbsolutePath.StartsWith("/success", StringComparison.OrdinalIgnoreCase);

        _dispatcherQueue?.TryEnqueue(async () =>
        {
            if (isSuccess && isCreditPack)
            {
                ShowSettingsWindow(tabIndex: SettingsViewModel.SubscriptionTabIndex);
                // A credit pack is granted by the webhook, not the sync, and can
                // land a few seconds after the browser returns. Poll packCreditsAvailable
                // with macOS parity backoff [1, 2, 3, 4, 5].
                double before = SubscriptionService.Shared.PackCreditsAvailable;
                foreach (var delay in new[] { 1, 2, 3, 4, 5 })
                {
                    await Task.Delay(TimeSpan.FromSeconds(delay));
                    try
                    {
                        await SubscriptionService.Shared.RefreshAsync();
                        if (SubscriptionService.Shared.PackCreditsAvailable > before)
                        {
                            break;
                        }
                    }
                    catch (Exception ex)
                    {
                        AppLogger.Net.Warning($"Post-checkout pack refresh failed: {ex.Message}");
                    }
                }
            }
            else if (isSuccess)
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
            }
            else
            {
                // General subscription activation without /success or /cancel returns to subscription settings.
                ShowSettingsWindow(tabIndex: SettingsViewModel.SubscriptionTabIndex);
            }
        });
    }

}
