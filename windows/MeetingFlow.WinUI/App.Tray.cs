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

    // ── System Tray ─────────────────────────────────────────
    /// <summary>
    /// macOS StatusBarController.applyStealth parity: the icon is visible to anyone watching a
    /// shared screen, so stealth hides it. The menu's actions stay reachable from the overlay
    /// and the shortcuts.
    /// </summary>
    private void ApplyTrayStealth()
    {
        if (_trayIcon is null) return;
        bool shouldShow = !AppPreferences.Shared.StealthMode || RuntimeLaunchOptions.ReviewUI;
        _trayIcon.Visibility = shouldShow ? Visibility.Visible : Visibility.Collapsed;
        if (!shouldShow) _trayMenuWindow?.Dismiss();

        // TaskbarIcon lives in code-behind rather than a Window visual tree, so Loaded
        // never fires on it. Create the native NotifyIcon on first reveal (without
        // Windows Efficiency Mode, which would throttle live audio/STT capture).
        if (shouldShow && !_trayIcon.IsCreated)
        {
            try
            {
                _trayIcon.ForceCreate(enablesEfficiencyMode: false);
                AppLogger.Core.Info($"System tray icon created (isCreated={_trayIcon.IsCreated})");
            }
            catch (Exception ex)
            {
                AppLogger.Core.Warning($"System tray icon creation failed: {ex.Message}");
            }
        }
    }

    private void SetupTray()
    {
        _trayNativeIcon = new System.Drawing.Icon(System.IO.Path.Combine(AppContext.BaseDirectory, "Assets", "AppIcon.ico"));
        _trayIcon = new TaskbarIcon
        {
            ToolTipText = "Meeting Flow",
            // Load the native ICO directly. The ImageSource/OLE conversion of
            // a PNG can throw asynchronously and leave the tray unavailable.
            Icon = _trayNativeIcon,
            NoLeftClickDelay = true
        };

        _trayIcon.LeftClickCommand = new RelayCommand(ToggleOverlay);
        _trayIcon.RightClickCommand = new RelayCommand(() =>
        {
            if (_dispatcherQueue?.HasThreadAccess == true) ShowTrayMenu();
            else _dispatcherQueue?.TryEnqueue(ShowTrayMenu);
        });
        ApplyTrayStealth();
    }

    private void ShowTrayMenu()
    {
        if (_trayMenuWindow is { } existing)
        {
            existing.Dismiss();
            _trayMenuWindow = null;
        }

        TrayMenuWindow? menu = null;
        menu = new TrayMenuWindow(new TrayMenuOptions(
            IsAppHidden: _appHiddenByUser,
            IsListening: IsSessionRunning,
            IsAuthenticated: SupabaseService.Shared.IsAuthenticated,
            OnToggleTranscript: ToggleOverlay,
            OnToggleApp: () => _dispatcherQueue?.TryEnqueue(ToggleAppVisibility),
            OnOpenSettings: () => _dispatcherQueue?.TryEnqueue(() => ShowSettingsWindow()),
            OnSignIn: () => _dispatcherQueue?.TryEnqueue(ToggleAuth),
            OnQuit: () => _dispatcherQueue?.TryEnqueue(QuitFromUser)));
        _trayMenuWindow = menu;
        menu.Closed += (_, _) =>
        {
            if (ReferenceEquals(_trayMenuWindow, menu))
                _trayMenuWindow = null;
        };
        menu.Activate();
        WindowHelper.BringToFront(menu);
    }
}
