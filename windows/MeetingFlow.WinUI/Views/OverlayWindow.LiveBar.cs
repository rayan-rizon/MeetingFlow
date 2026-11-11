using System;
using System.Collections.Generic;
using System.ComponentModel;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
using Windows.Graphics;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

public sealed partial class OverlayWindow
{

    private void ApplyLiveBarLayout()
    {
        if (LiveStatusCapsule is null) return;
        bool live = ViewModel.IsListening && ViewModel.ShowMeetingButton;
        var amberNow = ViewModel.IsUserPaused || ViewModel.HasUnseenAnswer;
        var state = (live, amberNow, ViewModel.ShowMeetingButton, ViewModel.IsUserPaused);
        if (_liveBarState == state) return;
        _liveBarState = state;
        ApplyLiveBarSurfaces(new ControlBarLayout { Live = live });
        // The overlay's tools live on the signed-in bar in and out of a meeting (macOS
        // barHoldsOverlayTools); outside one, Screen joins them.
        ApplySignedInBarTools(new ControlBarLayout { Live = live });
        ApplyLiveBarActions(new ControlBarLayout { Live = live });
        ApplyLiveBarNavigation(new ControlBarLayout { Live = live });

        var amber = ViewModel.IsUserPaused || ViewModel.HasUnseenAnswer;
        var tint = amber ? Color.FromArgb(0xFF, 0xFF, 0x55, 0x00) : Color.FromArgb(0xFF, 0xF8, 0x71, 0x71);
        LiveBarDot.Fill = new SolidColorBrush(tint);
        LiveStatusCapsule.Background = new SolidColorBrush(Color.FromArgb(0x24, tint.R, tint.G, tint.B));
        LiveStatusCapsule.BorderBrush = new SolidColorBrush(Color.FromArgb(0x4D, tint.R, tint.G, tint.B));

        ApplyLivePauseAppearance();
        UpdateComposer();
    }

    private void ApplyLivePauseAppearance()
    {
        // Pause: a solid neutral chip while live; brand orange with a white glyph while
        // paused, so "press here to resume" is the loudest thing in the capsule.
        var paused = ViewModel.IsUserPaused;
        LivePauseChip.Background = new SolidColorBrush(paused ? Color.FromArgb(0xFF, 0xFF, 0x55, 0x00) : Color.FromArgb(0x2B, 0xFF, 0xFF, 0xFF));
        LivePauseChip.BorderBrush = new SolidColorBrush(paused ? Colors.Transparent : Color.FromArgb(0x1F, 0xFF, 0xFF, 0xFF));
        if (paused)
        {
            LivePauseGlyph.Foreground = new SolidColorBrush(Colors.White);
            LivePauseKeycap.Background = new SolidColorBrush(Color.FromArgb(0x2E, 0xFF, 0xFF, 0xFF));
            LivePauseKeyText.Foreground = new SolidColorBrush(Color.FromArgb(0xEB, 0xFF, 0xFF, 0xFF));
        }
        else
        {
            LivePauseGlyph.Foreground = (Brush)Application.Current.Resources["TextPrimary"];
            LivePauseKeycap.ClearValue(Border.BackgroundProperty);
            LivePauseKeyText.ClearValue(TextBlock.ForegroundProperty);
        }
    }

    private void UpdateControlBarDensity()
    {
        if (NewSessionLabel is null) return;
        ApplyLiveBarLayout();
        // With only the bar showing, the window is sized to the bar's full content, so the
        // labels and keycaps are decided as if the bar had the standard width.
        // One column lays the bar out the same either way, so Show Transcript never shifts it.
        var width = (ViewModel.IsExpanded && !UsesSingleColumn) || ViewModel.IsBarMinimized
            ? AppWindow.Size.Width / RasterizationScale
            : Math.Max(AppWindow.Size.Width / RasterizationScale, OverlayLayoutPolicy.DefaultWidth);
        // macOS ControlBarDensity: what fits depends on the meeting state. A live bar adds
        // Stop, the timer and Pause, so at the standard width it shows the profile as an
        // icon instead of overflowing.
        bool live = ViewModel.IsListening;
        var labels = BarVisibility(width >= (live ? 760 : 680));
        NewSessionLabel.Visibility = labels;
        TranscriptButtonLabel.Visibility = labels;
        PauseButtonLabel.Visibility = labels;
        MeetingButtonLabel.Visibility = labels;
        MeetingButtonArmedLabel.Visibility = labels;
        // Keycaps (macOS ControlBarDensity.showsKeycaps): Start before a meeting, Pause in one.
        // In a meeting they take the profile name's room, the least needed thing mid-call.
        bool keycaps = ApplyControlBarKeycaps(new ControlBarLayout { Width = width, Live = live, Labels = labels });
        // Same rule whether the answer panel is open or not: a name that appeared only with
        // the panel open moved every bar button sideways on Show Transcript (macOS densityWidth).
        // Before a meeting Screen takes the profile name's room (macOS barHoldsOverlayTools).
        ApplyControlBarProfileName(new ControlBarLayout { Width = width, Live = live, Keycaps = keycaps });
        // The live status capsule carries the time during a meeting.
        ApplyLiveClockAndScreenKeycap(new ControlBarLayout { Width = width });
    }

    /// Long custom keys can overflow the live bar: Screen's keycap gives way first.
    private void RefitLiveBarKeycaps()
    {
        if (LiveScreenKeycap is null || !ViewModel.IsListening) return;
        // Screen no longer carries a keycap in a meeting, so there is nothing to refit.
        LiveScreenKeycap.Visibility = Visibility.Collapsed;
    }
    private void ApplyLiveBarSurfaces(ControlBarLayout layout)
    {
        var live = layout.Live;
        ExpandedBar.Padding = new Thickness(live ? 8 : 12, 0, live ? 8 : 12, 0);
        LiveStatusCapsule.Visibility = BarVisibility(live);
        LiveActionButtons.Visibility = BarVisibility(live);
        LiveStopButton.Visibility = BarVisibility(live);
        // In a meeting (macOS liveBarContent): status, Answer, Screen, Hide, "···", Stop, Minimize.
        BarLogoMark.Visibility = IdleBarVisibility(live);
    }

    private void ApplySignedInBarTools(ControlBarLayout layout)
    {
        var live = layout.Live;
        LiveReadingToggles.Visibility = BarVisibility(ViewModel.ShowMeetingButton && ViewModel.IsAuthenticated);
        IdleScreenButton.Visibility = BarVisibility(!live && ViewModel.IsAuthenticated);
    }

    private void ApplyLiveBarActions(ControlBarLayout layout)
    {
        var live = layout.Live;
        ReadingToggleButtons.Visibility = BarVisibility(live);
        MeetingButton.Visibility = BarVisibility(!live && ViewModel.ShowMeetingButton);
        if (live) MeetingButtonHalo.Visibility = Visibility.Collapsed;
        LiveScreenButton.Visibility = Visibility.Visible;
    }

    private void ApplyLiveBarNavigation(ControlBarLayout layout)
    {
        var live = layout.Live;
        ProfileChipButton.Visibility = IdleBarVisibility(live);
        TranscriptButtonTail.Visibility = IdleBarVisibility(live);
        SettingsGearIcon.Glyph = live ? "\uE712" : "\uF8B0";
        ToolTipService.SetToolTip(SettingsGearButton, live ? "Settings: stealth mode, transcribe my voice, all settings" : "Settings");
    }

    private bool ApplyControlBarKeycaps(ControlBarLayout layout)
    {
        var width = layout.Width;
        var live = layout.Live;
        var labels = layout.Labels;
        bool keycaps = labels == Visibility.Visible && width >= (live ? 840 : 860);
        ViewModel.SetBarKeycapsFit(keycaps);
        PauseButtonKeycap.Visibility = BarVisibility(keycaps);
        // Windows key names are about twice as long as the Mac's glyphs ("Ctrl+Shift+Space"), so the
        // Transcript cap takes the profile name's room before a meeting, and in one it needs a wider bar.
        // Judged on the window's real width: the density width above is the standard 880 even in the 760 single
        // column, where "Ctrl+Shift+Space" pushed Settings and the collapse button off the right edge.
        var realWidth = AppWindow.Size.Width / RasterizationScale;
        bool transcriptCap = keycaps && (live ? realWidth >= 920 : realWidth >= 860);
        TranscriptKeycap.Visibility = BarVisibility(transcriptCap);
        return keycaps;
    }

    private void ApplyControlBarProfileName(ControlBarLayout layout)
    {
        var width = layout.Width;
        var live = layout.Live;
        var keycaps = layout.Keycaps;
        ProfileNameLabel.Visibility = BarVisibility(width >= (live ? 860 : 780) && !keycaps && !(ViewModel.IsAuthenticated && !live));
    }

    private void ApplyLiveClockAndScreenKeycap(ControlBarLayout layout)
    {
        var width = layout.Width;
        ExpandedElapsedLabel.Visibility = BarVisibility(width >= 680 && ViewModel.ShowMeetingElapsed && !ViewModel.IsListening
           );
        // The live bar keeps one keycap, on Answer (macOS parity); Screen's key is in its tooltip.
        LiveScreenKeycap.Visibility = Visibility.Collapsed;
    }

    private static Visibility BarVisibility(bool visible) => visible ? Visibility.Visible : Visibility.Collapsed;

    private static Visibility IdleBarVisibility(bool live) => live ? Visibility.Collapsed : Visibility.Visible;
    private readonly struct ControlBarLayout
    {
        public double Width { get; init; }
        public bool Live { get; init; }
        public Visibility Labels { get; init; }
        public bool Keycaps { get; init; }
    }
}
