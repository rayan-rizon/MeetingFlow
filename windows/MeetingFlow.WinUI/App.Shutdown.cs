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

    // ── Cleanup ──────────────────────────────────────────────
    /// <summary>
    /// Restarts into a downloaded update. Never interrupts a live meeting: the
    /// update then installs when the app quits afterwards. Returns whether it restarted.
    /// </summary>
    internal bool RestartToApplyUpdate()
    {
        if (_updates is not { HasPendingUpdate: true } || IsSessionRunning) return false;
        ShutdownApplication(restartForUpdate: true);
        return true;
    }

    /// <summary>A user-chosen quit: confirm first while a meeting is live.</summary>
    private void QuitFromUser()
    {
        if (IsSessionRunning && !WindowHelper.ConfirmQuitDuringMeeting()) return;
        ShutdownApplication();
    }

    private void ShutdownApplication(bool restartForUpdate = false)
    {
        EventBus.Shared.PublishAppWillTerminate();
        ProfileManager.Shared.FlushPendingSave();
        StopMeeting();
        _session?.Dispose();
        _session = null;
        try { LocalWebServer.Shared.Stop(); } catch { /* best-effort */ }
        MemoryPressureResponder.Shared.Stop();
        MemoryPressureHandler.Shared.Dispose();
        _hotkeys?.Dispose();
        _trayIcon?.Dispose();
        _trayNativeIcon?.Dispose();
        _overlayWindow?.Close();
        _settingsWindow?.Close();
        _authWindow?.Close();
        _updates?.ApplyOnExit(restartForUpdate);
        AppLogger.Shutdown();
        Environment.Exit(0);
    }
}
