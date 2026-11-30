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

    // ── Settings ──────────────────────────────────────────────
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _settingsRevealGuard;

    public void ShowSettingsWindow(int? tabIndex = null)
    {
        ClearHiddenByUser();
        // Keep the live window's size, draft text and selected section, as Mac does.
        // Activate only a newly-created window; use native foregrounding for reuse.
        if (TryFocusSettingsWindow(tabIndex)) return;
        AppLogger.Core.Info($"ShowSettingsWindow(tab={tabIndex}); existingRef={_settingsWindow is not null}");
        try
        {
            if (_settingsWindow is not null)
            {
                var stale = _settingsWindow;
                _settingsWindow = null;
                try { stale.Close(); }
                catch (Exception ex) { AppLogger.Core.Warning($"Closing stale settings window failed: {ex.Message}"); }
            }

            var window = new SettingsWindow();
            _settingsWindow = window;
            ApplyTaskbarPresence(window);
            WindowStealthManager.Apply(window, AppPreferences.Shared.StealthMode && !RuntimeLaunchOptions.ReviewUI);

            // Only clear the field if THIS window is still the current one (guards against a
            // late Closed event from a window we already replaced).
            window.Closed += (_, _) =>
            {
                AppLogger.Core.Info("Settings window Closed");
                if (!ReferenceEquals(_settingsWindow, window)) return;
                _settingsWindow = null;

                // Bring the control bar back exactly as it was before Settings opened.
                RestoreOverlayAfterSettings();
            };

            if (tabIndex is { } requestedTab) window.SelectTab(requestedTab);
            else window.ConsumePendingShortcutsFocus();

            // Activate first, then hide the overlay: this eliminates the single-frame flash
            // that appeared when the overlay vanished before the settings window was on-screen.
            // A fresh WinUI window paints a blank first frame (and plays the DWM open animation) before
            // its XAML has rendered, which read as a flash. SettingsWindow cloaks itself on creation;
            // here we reveal it at the first real frame and only then hide the control bar, so the bar
            // hands over to a finished window in one step.
            window.Activate();                 // exactly once, on a fresh window

            var revealed = false;
            void Reveal()
            {
                if (revealed) return;
                revealed = true;
                try
                {
                    WindowHelper.SetCloaked(window, false);
                    WindowHelper.SetTransitionsDisabled(window, false);
                }
                catch (Exception ex) { AppLogger.Core.Warning($"Revealing settings failed: {ex.Message}"); }
                // macOS hides the floating control bar while Settings is open: the bar is an
                // always-on-top panel, so leaving it up means it hovers over the very window the
                // user just asked to look at.
                HideOverlayForSettings();
            }
            if (window.Content is FrameworkElement content)
            {
                void OnFirstFrame(object? s, object e)
                {
                    Microsoft.UI.Xaml.Media.CompositionTarget.Rendering -= OnFirstFrame;
                    // One more frame so the composition tree has committed the dark background.
                    _dispatcherQueue?.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, Reveal);
                }
                content.Loaded += (_, _) => Microsoft.UI.Xaml.Media.CompositionTarget.Rendering += OnFirstFrame;
            }
            // Safety net: never leave Settings invisible if a frame callback does not arrive.
            var guard = _dispatcherQueue?.CreateTimer();
            if (guard is not null)
            {
                _settingsRevealGuard = guard;   // keep a reference so the timer is not collected before it fires
                guard.Interval = TimeSpan.FromMilliseconds(600);
                guard.IsRepeating = false;
                guard.Tick += (_, _) => Reveal();
                guard.Start();
            }
            else Reveal();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to open settings window", ex);
            _settingsWindow = null;
            RestoreOverlayAfterSettings();
        }
    }

    private bool TryFocusSettingsWindow(int? tabIndex)
    {
        if (_settingsWindow is not { } window) return false;
        try
        {
            // A closed WinUI window cannot be reactivated; its Content access throws.
            if (window.Content is null) return false;
            if (tabIndex is { } requestedTab) window.SelectTab(requestedTab);
            else window.ConsumePendingShortcutsFocus();
            // Foreground Settings first, then drop the bar, so there is never a frame with neither.
            WindowHelper.BringToFront(window);
            HideOverlayForSettings();
            return true;
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Existing settings window could not be focused: {ex.Message}");
            return false;
        }
    }

    /// <summary>
    /// Hide the always-on-top control bar for the duration of the Settings window, matching
    /// macOS. Remembers whether it was actually visible so closing Settings does not summon a
    /// bar the user had deliberately dismissed.
    /// </summary>
    private void HideOverlayForSettings()
    {
        if (_overlayWindow is null) return;
        try
        {
            var appWindow = _overlayWindow.AppWindow;
            // Refocusing Settings must not forget that it originally hid the bar.
            if (appWindow?.IsVisible != true) return;
            _overlayHiddenBySettings = true;
            appWindow.Hide();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Hiding overlay for settings failed: {ex.Message}");
            _overlayHiddenBySettings = false;
        }
    }

    /// <summary>
    /// "Hold the slider to preview" (macOS <c>AppearancePreviewController.begin</c>): Settings fades out and
    /// the overlay shows a sample conversation at the live opacity and text size. The slider keeps tracking
    /// the drag while Settings is invisible. Fades follow the macOS 0.15 s.
    /// </summary>
    public void BeginAppearancePreview()
    {
        if (_overlayWindow is null || _settingsWindow is null) return;
        if (_appearancePreviewActive) { _overlayWindow.UpdateAppearanceDemo(); return; }
        _appearancePreviewActive = true;
        try
        {
            // Appear transparent, then fade: the panel must never flash in at full strength.
            WindowFader.SetAlpha(_overlayWindow, 0);
            _overlayWindow.BeginAppearanceDemo();
            if (_overlayWindow.AppWindow?.IsVisible != true) _overlayWindow.AppWindow?.Show(false);
            WindowHelper.SetTopmost(_overlayWindow, true);
            WindowFader.Fade(_overlayWindow, 0, 255, AppearanceFadeMs);
            WindowFader.Fade(_settingsWindow, 255, 0, AppearanceFadeMs);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Appearance preview failed: {ex.Message}");
            EndAppearancePreview(immediate: true);
        }
    }

    /// <summary>The slider moved: redraw the sample at its values.</summary>
    public void UpdateAppearancePreview(double? opacity = null, double? fontSize = null) =>
        _overlayWindow?.UpdateAppearanceDemo(opacity, fontSize);

    /// <summary>The slider was let go (or Settings closed): the sample fades away and Settings comes back.</summary>
    public void EndAppearancePreview(bool immediate = false)
    {
        if (!_appearancePreviewActive) return;
        _appearancePreviewActive = false;
        var overlay = _overlayWindow;
        var settings = _settingsWindow;
        var ms = immediate ? 0 : AppearanceFadeMs;
        try
        {
            if (settings is not null) WindowFader.Fade(settings, 0, 255, ms);
            if (overlay is null) return;
            void Finish()
            {
                overlay.EndAppearanceDemo();
                // Settings keeps the overlay out of the way while it is open, so put it back there.
                if (_overlayHiddenBySettings) { try { overlay.AppWindow?.Hide(); } catch { } }
                WindowFader.SetAlpha(overlay, 255);
            }
            if (overlay.AppWindow?.IsVisible == true) WindowFader.Fade(overlay, 255, 0, ms, Finish);
            else Finish();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Ending appearance preview failed: {ex.Message}");
        }
    }
    private void RestoreOverlayAfterSettings()
    {
        // Closing Settings mid-preview must not strand an invisible window or a half-sized overlay.
        EndAppearancePreview(immediate: true);
        if (_overlayWindow is null || !_overlayHiddenBySettings) return;
        _overlayHiddenBySettings = false;
        try
        {
            _overlayWindow.ApplyPreferredWidth();
            _overlayWindow.AppWindow?.Show();
            WindowHelper.SetTopmost(_overlayWindow, true);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Restoring overlay after settings failed: {ex.Message}");
        }
    }
}
