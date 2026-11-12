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

/// <summary>
/// WinUI 3 composition root and tray-first application shell.
/// Full parity with macOS AppDelegate: tray icon, hotkeys, overlay, settings, auth,
/// audio pipeline lifecycle, subscription sync, and scope transitions.
/// </summary>
public sealed partial class App : Application
{
    // ── Windows ──────────────────────────────────────────────
    private OverlayWindow? _overlayWindow;
    internal OverlayWindow? ActiveOverlayWindow => _overlayWindow;
    private SettingsWindow? _settingsWindow;
    private bool? _lastObservedAuthentication;
    private AuthWindow? _authWindow;
    private OnboardingWindow? _onboardingWindow;

    // ── ViewModels ────────────────────────────────────────────
    private AuthViewModel? _authViewModel;

    // ── Services ──────────────────────────────────────────────
    private HotkeyService? _hotkeys;
    private TaskbarIcon? _trayIcon;
    private System.Drawing.Icon? _trayNativeIcon;
    private DispatcherQueue? _dispatcherQueue;
    private MeetingSessionService? _session;
    private int _questionsAnswered;
    private AutoUpdateService? _updates;
    internal AutoUpdateService? Updates => _updates;

    public App()
    {
        this.InitializeComponent();
        // The user's keys and their own shortcuts live in preferences. Wired before anything asks the catalog
        // for a label, so tooltips never show a key that has since moved.
        ShortcutCatalog.LegacyOverlayShortcutId = AppPreferences.Shared.OverlayShortcutId;
        ShortcutBindingStore.Current = new ShortcutBindingStore(
            () => AppPreferences.Shared.ShortcutBindingsJson,
            json => AppPreferences.Shared.ShortcutBindingsJson = json);
    }

    public static new App? Current => (App?)Application.Current;
    public bool IsMicrophoneCapturing => _session?.IsMicrophoneCapturing == true;
    public bool IsSystemAudioCapturing => _session?.IsSystemAudioCapturing == true;
    public bool IsSystemAudioReconnecting => _session?.IsSystemAudioReconnecting == true;
    public bool IsSessionRunning => _session?.IsRunning == true;

    public Task SetSystemAudioEnabledAsync(bool enabled) =>
        _session?.SetSystemAudioEnabledAsync(enabled) ?? Task.CompletedTask;

    private MeetingDetectionService? _meetingDetection;

    private bool _appHiddenByUser;
    private bool _settingsWasOpenWhenHidden;
    private MenuFlyoutItem? _appVisibilityTrayItem;

    // ── Key hints (hold Ctrl+Alt) ────────────────────────────

    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _hintTimer;
    private DateTime? _hintChordSince;

    private long _meetingStartedAtMs;
    private string? _replyNotice;

    /// <summary>Whether the control bar was on screen when Settings took over.</summary>
    private bool _overlayHiddenBySettings;

    private bool _appearancePreviewActive;
    private const int AppearanceFadeMs = 150;
}
