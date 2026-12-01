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
            if (!AppPreferences.Shared.StealthMode || RuntimeLaunchOptions.ReviewUI)
                WindowHelper.SetCloaked(_overlayWindow, false);
            if (_overlayWindow.AppWindow?.IsVisible != true)
                _overlayWindow.AppWindow?.Show();
        }
        else
        {
            WindowHelper.SetCloaked(_overlayWindow, false);
            if (_overlayWindow.AppWindow?.IsVisible != true)
                _overlayWindow.AppWindow?.Show();
            _overlayWindow.Activate();
        }
        SetupHotkeys();
    }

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
            // By hotkey (or the tray) the overlay appears and goes at once: no resize, no fade.
            var appWindow = _overlayWindow.AppWindow;
            _overlayWindow.RunInstant(() =>
            {
                if (appWindow?.IsVisible == true)
                    appWindow.Hide();
                else
                    appWindow?.Show();
            });
        });
    }

    /// <summary>Brings the overlay back if Ctrl+Shift+Space (or the tray) hid it.</summary>
    private void RevealOverlay()
    {
        if (_overlayWindow is null) { ShowOverlay(); return; }
        WindowHelper.SetCloaked(_overlayWindow, false);
        if (_overlayWindow.AppWindow?.IsVisible != true) _overlayWindow.AppWindow?.Show();
        WindowHelper.SetTopmost(_overlayWindow, true);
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
}
