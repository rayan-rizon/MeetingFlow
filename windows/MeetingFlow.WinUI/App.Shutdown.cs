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

    private bool _isShuttingDown;

    // ── Cleanup ──────────────────────────────────────────────
    /// <summary>
    /// Restarts into a downloaded update. Never interrupts a live meeting: the
    /// update then installs when the app quits afterwards. Returns whether it restarted.
    /// </summary>
    internal bool RestartToApplyUpdate()
    {
        if (_updates is not { HasPendingUpdate: true } || IsSessionRunning) return false;
        _ = ShutdownApplicationAsync(restartForUpdate: true);
        return true;
    }

    /// <summary>A user-chosen quit: confirm first while a meeting is live.</summary>
    private void QuitFromUser()
    {
        AppLogger.Core.Info($"Quit requested by user (live={IsSessionRunning})");
        if (IsSessionRunning && !WindowHelper.ConfirmQuitDuringMeeting()) return;
        _ = ShutdownApplicationAsync();
    }

    private async Task ShutdownApplicationAsync(bool restartForUpdate = false)
    {
        if (_isShuttingDown) return;
        _isShuttingDown = true;
        AppLogger.Core.Info($"Shutdown initiated (restartForUpdate={restartForUpdate})");
        try
        {
            try { _trayMenuWindow?.Dismiss(); } catch { }
            _trayMenuWindow = null;

            try { EventBus.Shared.PublishAppWillTerminate(); } catch (Exception ex) { AppLogger.Core.Warning($"PublishAppWillTerminate failed: {ex.Message}"); }
            try { ProfileManager.Shared.FlushPendingSave(); } catch (Exception ex) { AppLogger.Core.Warning($"FlushPendingSave failed: {ex.Message}"); }

            await StopMeetingAsync();

            try { _session?.Dispose(); } catch (Exception ex) { AppLogger.Core.Warning($"Session dispose failed: {ex.Message}"); }
            _session = null;
            try { LocalWebServer.Shared.Stop(); } catch { /* best-effort */ }
            try { MemoryPressureResponder.Shared.Stop(); } catch { }
            try { MemoryPressureHandler.Shared.Dispose(); } catch { }
            try { _hotkeys?.Dispose(); } catch { }
            _hotkeys = null;
            try { _trayIcon?.Dispose(); } catch { }
            _trayIcon = null;
            try { _trayNativeIcon?.Dispose(); } catch { }
            _trayNativeIcon = null;
            try { _overlayWindow?.Close(); } catch { }
            _overlayWindow = null;
            try { _settingsWindow?.Close(); } catch { }
            _settingsWindow = null;
            try { _updates?.ApplyOnExit(restartForUpdate); } catch (Exception ex) { AppLogger.Core.Warning($"ApplyOnExit failed: {ex.Message}"); }
            AppLogger.Core.Info("Shutdown complete — exiting");
            AppLogger.Shutdown();
        }
        finally
        {
            Environment.Exit(0);
        }
    }
}
