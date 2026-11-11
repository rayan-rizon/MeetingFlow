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
        _trayIcon.Visibility = AppPreferences.Shared.StealthMode && !RuntimeLaunchOptions.ReviewUI
            ? Visibility.Collapsed
            : Visibility.Visible;
    }

    private void SetupTray()
    {
        _trayNativeIcon = new System.Drawing.Icon(System.IO.Path.Combine(AppContext.BaseDirectory, "Assets", "AppIcon.ico"));
        _trayIcon = new TaskbarIcon
        {
            ToolTipText = "Meeting Flow",
            // Load the native ICO directly. The ImageSource/OLE conversion of
            // a PNG can throw asynchronously and leave the tray unavailable.
            Icon = _trayNativeIcon
        };

        var menu = new MenuFlyout();

        var statsItem = new MenuFlyoutItem { Text = "Questions: 0" };
        menu.Items.Add(statsItem);
        menu.Items.Add(new MenuFlyoutSeparator());

        var toggleItem = new MenuFlyoutItem { Text = "Show Overlay" };
        toggleItem.Click += (_, _) => ToggleOverlay();
        menu.Items.Add(toggleItem);

        var appItem = new MenuFlyoutItem { Text = "Hide Meeting Flow" };
        appItem.Click += (_, _) => _dispatcherQueue?.TryEnqueue(ToggleAppVisibility);
        _appVisibilityTrayItem = appItem;
        menu.Items.Add(appItem);

        var settingsItem = new MenuFlyoutItem { Text = "Settings" };
        settingsItem.Click += (_, _) => _dispatcherQueue?.TryEnqueue(() => ShowSettingsWindow());
        menu.Items.Add(settingsItem);

        // Updates, support and Sign Out live in Settings; the tray keeps only
        // what is needed while the overlay is hidden.
        menu.Items.Add(new MenuFlyoutSeparator());

        var authItem = new MenuFlyoutItem
        {
            Text = "Sign In...",
            Visibility = SupabaseService.Shared.IsAuthenticated ? Visibility.Collapsed : Visibility.Visible
        };
        authItem.Click += (_, _) => _dispatcherQueue?.TryEnqueue(ToggleAuth);
        menu.Items.Add(authItem);

        var quitItem = new MenuFlyoutItem { Text = "Quit Meeting Flow" };
        quitItem.Click += (_, _) => _dispatcherQueue?.TryEnqueue(QuitFromUser);
        menu.Items.Add(quitItem);

        _trayIcon.ContextFlyout = menu;
        _trayIcon.LeftClickCommand = new RelayCommand(ToggleOverlay);
        ApplyTrayStealth();

        // Update stats when responses come in
        EventBus.Shared.OnResponseComplete += _ =>
            _dispatcherQueue?.TryEnqueue(() =>
                statsItem.Text = $"Questions: {_questionsAnswered}");

        // Update auth label on auth changes
        SupabaseService.Shared.PropertyChanged += (_, _) =>
            _dispatcherQueue?.TryEnqueue(() =>
                authItem.Visibility = SupabaseService.Shared.IsAuthenticated ? Visibility.Collapsed : Visibility.Visible);
    }
}
