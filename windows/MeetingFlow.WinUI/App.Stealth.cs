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
    private void InitializeStealthPolicy()
    {
        // Stealth mode reactivity
        StealthWindowSweeper.SetActive(AppPreferences.Shared.StealthMode && !RuntimeLaunchOptions.ReviewUI);
        AppPreferences.Shared.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(AppPreferences.StealthMode))
            {
                // Windows the framework opens for us (pickers, message boxes, popups).
                StealthWindowSweeper.SetActive(AppPreferences.Shared.StealthMode && !RuntimeLaunchOptions.ReviewUI);
                _dispatcherQueue?.TryEnqueue(() =>
                {
                    ApplyStealthToAppWindows();
                });
            }
            else if (e.PropertyName == nameof(AppPreferences.ClickThrough))
            {
                _dispatcherQueue?.TryEnqueue(() =>
                {
                    ApplyOverlayClickThrough();
                });
            }
        };

    }
    private void ApplyStealthToAppWindows()
    {
                    ApplyTrayStealth();
                    if (_overlayWindow is not null)
                        WindowStealthManager.Apply(_overlayWindow, AppPreferences.Shared.StealthMode);
                    if (_authWindow is not null)
                        WindowStealthManager.Apply(_authWindow, AppPreferences.Shared.StealthMode && !RuntimeLaunchOptions.ReviewUI);
                    if (_onboardingWindow is not null)
                        WindowStealthManager.Apply(_onboardingWindow, AppPreferences.Shared.StealthMode && !RuntimeLaunchOptions.ReviewUI);
                    if (_settingsWindow is not null)
                    {
                        ApplyTaskbarPresence(_settingsWindow);
                        // Settings is a window of its own, so the overlay's capture exclusion
                        // never covered it; follow the toggle live, like the overlay does.
                        WindowStealthManager.Apply(_settingsWindow, AppPreferences.Shared.StealthMode && !RuntimeLaunchOptions.ReviewUI);
                    }
    }

    private void ApplyOverlayClickThrough()
    {
                    if (_overlayWindow is not null)
                        WindowHelper.SetClickThrough(_overlayWindow, AppPreferences.Shared.ClickThrough);
    }
}
