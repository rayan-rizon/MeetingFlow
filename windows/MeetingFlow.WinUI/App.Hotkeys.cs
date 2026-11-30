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

    // ── Hotkeys ──────────────────────────────────────────────
    private static readonly TimeSpan IdleConflictScanInterval = TimeSpan.FromSeconds(4);
    private DateTime _lastIdleConflictScanUtc;
    private IntPtr _lastForegroundHwnd;

    internal string? CheckShortcutAvailability(ShortcutChord chord) => _hotkeys?.Availability(chord);

    internal ShortcutConflictSnapshot RefreshShortcutConflicts()
    {
        _lastIdleConflictScanUtc = DateTime.UtcNow;
        return _hotkeys?.RefreshConflicts() ?? ShortcutConflictService.Shared.Current;
    }

    internal void RefreshShortcutConflictsIfIdle()
    {
        if (IsSessionRunning || _hotkeys?.IsRecording == true) return;
        if (DateTime.UtcNow - _lastIdleConflictScanUtc < TimeSpan.FromSeconds(1.5)) return;
        RefreshShortcutConflicts();
    }

    internal void OpenShortcutSettings(string? entryId = null)
    {
        SettingsWindow.RequestShortcutsFocus(entryId);
        ShowSettingsWindow(SettingsViewModel.AppearanceTabIndex);
    }

    private void SetupHotkeys()
    {
        if (_overlayWindow is null || _hotkeys is not null) return;

        _hotkeys = new HotkeyService();
        // Before any key is registered: on AltGr layouts Ctrl+Alt + a letter types a character.
        AltGrGuard.Probe = KeyboardLayoutProbe.TypedWithAltGr;
        _hotkeys.Initialize(_overlayWindow);
        _hotkeys.OnToggleOverlay += () => _dispatcherQueue?.TryEnqueue(ToggleOverlay);
        _hotkeys.OnToggleAppShortcut += () => _dispatcherQueue?.TryEnqueue(ToggleAppVisibility);
        _hotkeys.OnStartStopShortcut += () => _dispatcherQueue?.TryEnqueue(StartOrStopMeetingFromShortcut);
        _hotkeys.OnCheatSheetShortcut += () => _dispatcherQueue?.TryEnqueue(ToggleShortcutCheatSheet);
        _hotkeys.OnCopyAnswerShortcut += () => _dispatcherQueue?.TryEnqueue(() => _overlayWindow?.ViewModel.CopyAnswerFromShortcut());
        _hotkeys.OnPauseShortcut += () => _dispatcherQueue?.TryEnqueue(() => _overlayWindow?.ViewModel.TogglePauseFromShortcut());
        _hotkeys.OnGlanceShortcut += () => _dispatcherQueue?.TryEnqueue(() => _overlayWindow?.ViewModel.ToggleGlanceFromShortcut());
        _hotkeys.OnMoveOverlay += dir =>
            _dispatcherQueue?.TryEnqueue(() => MoveOverlay(dir));
        _hotkeys.OnCaptureScreen += () =>
            _dispatcherQueue?.TryEnqueue(() =>
                EventBus.Shared.PublishScreenCaptureRequested());
        _hotkeys.OnToggleClickThrough += () =>
            _dispatcherQueue?.TryEnqueue(() =>
                AppPreferences.Shared.ClickThrough = !AppPreferences.Shared.ClickThrough);
        _hotkeys.OnRefineShortcut += index =>
            _dispatcherQueue?.TryEnqueue(() => _overlayWindow?.ViewModel.RunMeetingAction(index));
        _hotkeys.OnAnswerNoteShortcut += () =>
            _dispatcherQueue?.TryEnqueue(() => _overlayWindow?.FocusAnswerNote());
        // With screenshots waiting in the stack, "go" means read them (macOS ⌥⌘↩).
        _hotkeys.OnAnswerNowShortcut += () => _dispatcherQueue?.TryEnqueue(() =>
        {
            if (AreaCaptureService.Shared.Attachments.Count > 0) _ = ScreenCaptureViewModel.Shared.AnalyzeStackAsync();
            else EventBus.Shared.PublishExplicitReplyRequested(null);
        });
        _hotkeys.OnSelectAreaShortcut += () => _dispatcherQueue?.TryEnqueue(() => AreaCaptureService.Shared.SelectArea());
        _hotkeys.OnRecaptureShortcut += () => _dispatcherQueue?.TryEnqueue(() => _ = ScreenCaptureViewModel.Shared.RecaptureLastAsync());
        _hotkeys.OnLastCaptureShortcut += () => _dispatcherQueue?.TryEnqueue(() => ScreenCaptureViewModel.Shared.ToggleLastReading());
        // Ctrl+Alt+J / K: the capture panel takes them while it is open; otherwise they page the answer.
        _hotkeys.OnScrollShortcut += step => _dispatcherQueue?.TryEnqueue(() =>
        {
            if (ScreenCaptureViewModel.Shared.IsCodePanelVisible) ScreenCaptureViewModel.Shared.Scroll(step);
            else _overlayWindow?.ScrollAnswer(step);
        });
        _hotkeys.OnBrowseAnswerShortcut += step => _dispatcherQueue?.TryEnqueue(() => _overlayWindow?.BrowseAnswer(step));
        _hotkeys.OnStopAnswerShortcut += () => _dispatcherQueue?.TryEnqueue(() => _overlayWindow?.ViewModel.StopAnswerFromShortcut());
        _hotkeys.OnAlternatesShortcut += () => _dispatcherQueue?.TryEnqueue(() => _overlayWindow?.ViewModel.AlternatesFromShortcut());
        // Esc exists only for the seconds an answer is being written.
        _overlayWindow.ViewModel.PropertyChanged += (_, e) =>
        {
            if (_overlayWindow?.ViewModel is not { } vm) return;
            if (e.PropertyName is nameof(OverlayViewModel.IsGenerating) or nameof(OverlayViewModel.IsGeneratingIntent))
                _hotkeys?.SetAnswerWritingShortcutsEnabled(vm.IsGenerating || vm.IsGeneratingIntent);
            // Alt+Down / Up scroll the answer only while it is on screen.
            else if (e.PropertyName is nameof(OverlayViewModel.IsExpanded))
                _hotkeys?.SetAnswerVisible(vm.IsExpanded);
        };
        RefreshOnScreenShortcuts();
        _hotkeys.SetAnswerVisible(_overlayWindow.ViewModel.IsExpanded);
        StartShortcutHintPolling();
        _hotkeys.OnCapturePanelTab += () => _dispatcherQueue?.TryEnqueue(() => ScreenCaptureViewModel.Shared.CycleTab());
        _hotkeys.OnCustomShortcut += slot => _dispatcherQueue?.TryEnqueue(() => RunCustomShortcut(slot));
        // A key was rebound, reset, made or switched off in Settings: register again from the new choices.
        ShortcutBindingStore.Current.Changed += () => _dispatcherQueue?.TryEnqueue(RefreshShortcutBindings);
        ScreenCaptureViewModel.Shared.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(ScreenCaptureViewModel.IsCodePanelVisible))
                _hotkeys?.SetCapturePanelShortcutsEnabled(ScreenCaptureViewModel.Shared.IsCodePanelVisible);
        };
        WireCompanionPhone();
        // A captured area (or why it failed) belongs in the composer: bring it up,
        // also when Ctrl+Alt+A was pressed with the overlay out of the way.
        AreaCaptureService.Shared.Changed += () => _dispatcherQueue?.TryEnqueue(() =>
        {
            var area = AreaCaptureService.Shared;
            if (area.AttachmentBase64 is not null || area.ErrorMessage is not null) _overlayWindow?.FocusAnswerNote();
        });
    }

    /// <summary>
    private void RefreshShortcutBindings()
    {
        _hotkeys?.RefreshBindings();
        _overlayWindow?.ViewModel.RefreshShortcutLabels();
    }

    /// Holding Ctrl+Alt for a moment lists the overlay's keys (macOS ShortcutHintState). The key state is
    /// polled rather than hooked: a low-level keyboard hook sees every key typed in every app.
    /// </summary>
    private void StartShortcutHintPolling()
    {
        if (_hintTimer is not null || _dispatcherQueue is null) return;
        _hintTimer = _dispatcherQueue.CreateTimer();
        _hintTimer.Interval = TimeSpan.FromMilliseconds(100);
        _hintTimer.Tick += (_, _) =>
        {
            TickShortcutHints();
            PollIdleShortcutConflicts();
        };
        _hintTimer.Start();
    }

    private void TickShortcutHints()
    {
        if (_overlayWindow?.ViewModel is not { } vm) return;
        static bool Down(int vk) => (NativeKeyState.GetAsyncKeyState(vk) & 0x8000) != 0;
        var held = !_appHiddenByUser && ShortcutBindingStore.Current.IsEnabled
            && ShortcutCatalog.IsHintChord(Down(0x11), Down(0x12), Down(0x10), Down(0x5B) || Down(0x5C));
        if (!held)
        {
            _hintChordSince = null;
            vm.IsShortcutHintVisible = false;
            return;
        }
        _hintChordSince ??= DateTime.UtcNow;
        vm.IsShortcutHintVisible = DateTime.UtcNow - _hintChordSince.Value >= ShortcutCatalog.HintHoldDelay;
    }

    private void PollIdleShortcutConflicts()
    {
        if (IsSessionRunning || _appHiddenByUser || _hotkeys is not { IsRecording: false } || !ShortcutBindingStore.Current.IsEnabled)
            return;
        var fg = NativeKeyState.GetForegroundWindow();
        if (fg != _lastForegroundHwnd || DateTime.UtcNow - _lastIdleConflictScanUtc >= IdleConflictScanInterval)
        {
            _lastForegroundHwnd = fg;
            RefreshShortcutConflictsIfIdle();
        }
    }

    private static class NativeKeyState
    {
        [System.Runtime.InteropServices.DllImport("user32.dll")]
        internal static extern short GetAsyncKeyState(int vKey);

        [System.Runtime.InteropServices.DllImport("user32.dll")]
        internal static extern IntPtr GetForegroundWindow();
    }

    /// <summary>
    /// A second Ctrl+Alt+G inside this window ends the meeting. Ending by accident throws away the
    /// live session, so the first press only asks (macOS UnifiedWindowController.stopConfirmDeadline).
    /// </summary>

    /// <summary>
    /// Ctrl+Alt+G. Not in a meeting: opens the start check, and a second press starts it. In a
    /// meeting: asks to end it, and a second press inside three seconds does.
    /// </summary>
    private void StartOrStopMeetingFromShortcut()
    {
        var viewModel = _overlayWindow?.ViewModel;
        if (viewModel is null || !viewModel.IsListening)
        {
            viewModel?.DisarmStop();
            if (_overlayWindow?.TryStartFromOpenPreflight() == true) return;
            _ = StartMeetingFromShortcutAsync();
            return;
        }

        if (!viewModel.CanToggleMeeting) return;
        if (viewModel.ConfirmStop(TimeSpan.Zero))
        {
            viewModel.ShowShortcutFeedback("Meeting ended", "\uE71A");
            viewModel.EndMeetingConfirmed();
            return;
        }

        if (viewModel.IsExpanded)
            viewModel.ShowShortcutFeedback(
                $"Press {ShortcutCatalog.Label("startStop")} again to end the meeting", "\uE71A", OverlayViewModel.StopConfirmWindow.TotalSeconds);
    }

    private async Task StartMeetingFromShortcutAsync()
    {
        try { await StartCalendarMeetingAsync(); }
        catch (Exception ex) { AppLogger.Core.Error("Start from shortcut failed", ex); }
    }

    /// <summary>Ctrl+Alt+/: the cheat sheet is part of the overlay, so the overlay has to be showing.</summary>
    private void ToggleShortcutCheatSheet()
    {
        if (_overlayWindow is null) ShowOverlay();
        RevealOverlay();
        // By hotkey: the answer area opens and closes at once, with no resize or fade.
        if (_overlayWindow is { } overlay) overlay.RunInstant(overlay.ViewModel.ToggleCheatSheet);
    }

    /// <summary>While Settings records a new key every hotkey is released, so pressing the key being replaced records it.</summary>
    public void SetShortcutRecording(bool recording) => _hotkeys?.SetRecording(recording);

    /// <summary>
    /// A shortcut the user made: sends its prompt as a private note, which steers the answer on screen or asks a
    /// new question (macOS runCustomShortcut).
    /// </summary>
    private void RunCustomShortcut(int slot)
    {
        var custom = ShortcutBindingStore.Current.Custom;
        if (slot < 0 || slot >= custom.Count) return;
        var shortcut = custom[slot];
        var viewModel = _overlayWindow?.ViewModel;
        if (viewModel is null) return;
        if (!viewModel.CanSendNote)
        {
            RevealOverlay();
            viewModel.ShowShortcutFeedback($"“{shortcut.Name}” can’t run right now", "\uE783");
            return;
        }
        RevealOverlay();
        viewModel.SendNote(shortcut.Prompt);
        viewModel.ShowShortcutFeedback(shortcut.Name, "\uE945");
    }

    private static readonly Dictionary<int, (int Dx, int Dy)> MoveDeltas = new()
    {
        [HotkeyService.HotkeyMoveLeft] = (-40, 0),
        [HotkeyService.HotkeyMoveRight] = (40, 0),
        [HotkeyService.HotkeyMoveUp] = (0, -40),
        [HotkeyService.HotkeyMoveDown] = (0, 40),
    };

    private void MoveOverlay(int direction)
    {
        if (_overlayWindow is null || !MoveDeltas.TryGetValue(direction, out var delta)) return;
        WindowHelper.MoveWindowBy(_overlayWindow, delta.Dx, delta.Dy);
    }
}
