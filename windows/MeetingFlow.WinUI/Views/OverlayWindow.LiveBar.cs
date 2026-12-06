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
        ApplyLiveStatusAppearance();
        bool live = ViewModel.IsListening && ViewModel.ShowMeetingButton;
        var state = (live, ViewModel.ShowMeetingButton);
        if (_liveBarState == state) return;
        _liveBarState = state;
        _barFitKey = null;
        ApplyLiveBarSurfaces(new ControlBarLayout { Live = live });
        // The overlay's tools live on the signed-in bar in and out of a meeting (macOS
        // barHoldsOverlayTools); outside one, Screen joins them.
        ApplySignedInBarTools(new ControlBarLayout { Live = live });
        ApplyLiveBarActions(new ControlBarLayout { Live = live });
        ApplyLiveBarNavigation(new ControlBarLayout { Live = live });
        // Show / Hide sits to the right of Screen in both states (macOS order): in a meeting that is
        // column 4 (after Answer and Screen) then the toggles; before one, Screen (in the toggles panel)
        // leads and Show / Hide follows.
        Grid.SetColumn(ShowHideButton, live ? 4 : 5);
        Grid.SetColumn(LiveReadingToggles, live ? 5 : 4);

        UpdateComposer();
    }

    private void ApplyLiveStatusAppearance()
    {
        if (LiveStatusCapsule is null) return;
        var amber = ViewModel.IsUserPaused || ViewModel.HasUnseenAnswer;
        var paused = ViewModel.IsUserPaused;
        var isDark = ThemeManager.OverlayIsDark;
        var isRefined = IsRefinedLayout;
        var state = (amber, paused, isDark, isRefined, _isLivePauseHovered, _barTightness);
        if (_liveStatusAppearanceState == state) return;
        _liveStatusAppearanceState = state;

        var tint = amber ? Color.FromArgb(0xFF, 0xFF, 0x55, 0x00)
            : isDark ? Color.FromArgb(0xFF, 0xF8, 0x71, 0x71) : Color.FromArgb(0xFF, 0xDC, 0x26, 0x26);
        LiveBarDot.Fill = new SolidColorBrush(tint);
        LiveStatusCapsule.Background = new SolidColorBrush(Color.FromArgb(0x24, tint.R, tint.G, tint.B));
        LiveStatusCapsule.BorderBrush = new SolidColorBrush(Color.FromArgb(0x4D, tint.R, tint.G, tint.B));

        ApplyLivePauseAppearance();
    }

    private void ApplyLivePauseAppearance()
    {
        // Pause: a solid neutral chip while live; brand orange with a white glyph while
        // paused, so "press here to resume" is the loudest thing in the capsule.
        var paused = ViewModel.IsUserPaused;
        var hovered = _isLivePauseHovered;
        var isDark = ThemeManager.OverlayIsDark;
        var ink = isDark ? Colors.White : Color.FromArgb(0xFF, 0x11, 0x18, 0x27);
        LivePauseGlyph.Glyph = paused ? "ph:play-fill" : "ph:pause-fill";
        LivePauseGlyph.FontSize = IsRefinedLayout ? 11 : 12;
        LivePauseGlyph.Width = 12;
        LivePauseGlyph.Height = 12;
        LivePauseChip.Padding = new Thickness(IsRefinedLayout ? 7 : 8, 0, IsRefinedLayout ? 7 : 8, 0);
        LiveStatusCapsule.Padding = new Thickness(_barTightness >= 2 ? 7 : 8, 0, IsRefinedLayout || _barTightness >= 2 ? 2 : 3, 0);
        if (paused)
        {
            LivePauseChip.Background = new SolidColorBrush(hovered ? Color.FromArgb(0xFF, 0xFF, 0x6A, 0x1F) : Color.FromArgb(0xFF, 0xFF, 0x55, 0x00));
            LivePauseChip.BorderBrush = new SolidColorBrush(Color.FromArgb(hovered ? (byte)0x59 : (byte)0x38, 0xFF, 0xFF, 0xFF));
            LivePauseGlyph.Foreground = new SolidColorBrush(Colors.White);
            LivePauseKeycap.Background = new SolidColorBrush(Color.FromArgb(0x2E, 0xFF, 0xFF, 0xFF));
            LivePauseKeyText.Foreground = new SolidColorBrush(Color.FromArgb(0xEB, 0xFF, 0xFF, 0xFF));
        }
        else
        {
            byte fillAlpha = isDark ? (hovered ? (byte)0x3D : (byte)0x2B) : (hovered ? (byte)0x24 : (byte)0x17);
            byte borderAlpha = isDark ? (hovered ? (byte)0x38 : (byte)0x24) : (hovered ? (byte)0x2E : (byte)0x1F);
            LivePauseChip.Background = new SolidColorBrush(Color.FromArgb(fillAlpha, ink.R, ink.G, ink.B));
            LivePauseChip.BorderBrush = new SolidColorBrush(Color.FromArgb(borderAlpha, ink.R, ink.G, ink.B));
            LivePauseGlyph.Foreground = (Brush)RootGrid.Resources["TextPrimary"];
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
        var labels = BarVisibility(true); // labels never go: "Start", "Stop", "Show", "Hide" are short enough for every density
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
        QueueBarFit();
    }

    // ── Fitting the bar to its width (600 at the narrowest preset) ──
    //
    // Every label and keycap stays. When the bar's natural width is more than the window's, spacing gives way first
    // (two steps of tighter padding and gaps), then the profile name truncates. The status chip trims on its own: it
    // lives in the bar's flexible column.
    private bool _barFitQueued;
    private (double Width, bool Live, bool Meeting, bool Auth, string Profile, bool Keycaps, bool Status, bool Refined, string AnswerKey, string ScreenKey, bool ScreenKeycap, string ToggleKey)? _barFitKey;
    private int _barTightness;

    private void InvalidateBarFit()
    {
        _barFitKey = null;
        QueueBarFit();
    }

    private void QueueBarFit()
    {
        if (_barFitQueued || _closed || ExpandedBar is null) return;
        _barFitQueued = true;
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
        {
            _barFitQueued = false;
            if (!_closed) FitBarToWidth();
        });
    }

    private void FitBarToWidth()
    {
        if (ExpandedBar is null || ExpandedBar.Visibility != Visibility.Visible || ViewModel.IsBarMinimized) return;
        if (_isAnimatingHeight && _heightAnimWidthTarget != _heightAnimWidthStart) return;
        var available = AppWindow.Size.Width / RasterizationScale;
        var style = AppPreferences.Shared.OverlayLayoutStyle;
        var refined = OverlayLayoutStyles.IsRefined(style);
        var key = (available, ViewModel.IsListening, ViewModel.ShowMeetingButton, ViewModel.IsAuthenticated,
            ViewModel.ActiveProfileName ?? "", ViewModel.ShowStartKeycap, ViewModel.ShowBarStatus, refined,
            ViewModel.AnswerNowKeyLabel, ViewModel.CaptureKeyLabel, ViewModel.ShowScreenKeycap, ViewModel.ToggleKeyLabel);
        if (_barFitKey == key) return;
        _barFitKey = key;

        ProfileNameLabel.MaxWidth = ProfileNameMaxWidth;
        LiveScreenKeycap.Visibility = BarVisibility(ViewModel.ShowScreenKeycap);
        LiveAnswerKeycap.Visibility = Visibility.Visible;

        var level = 0;
        // Measure from the designed spacing, with no stretch left over from the last fit.
        ApplyBarTightness(0);
        var need = MeasureBarNeed();
        while (need > available + 0.5 && level < 2)
        {
            level++;
            ApplyBarTightness(level);
            need = MeasureBarNeed();
        }
        if (level != _barTightness || level == 0) ApplyBarTightness(level);

        // Drop secondary keycaps before allowing trailing controls (Stop, Minimize) to clip past the right edge.
        if (need > available + 0.5 && LiveScreenKeycap.Visibility == Visibility.Visible)
        {
            LiveScreenKeycap.Visibility = Visibility.Collapsed;
            need = MeasureBarNeed();
        }
        if (need > available + 0.5 && LiveAnswerKeycap.Visibility == Visibility.Visible)
        {
            LiveAnswerKeycap.Visibility = Visibility.Collapsed;
            need = MeasureBarNeed();
        }

        // Classic hugs its buttons while the transcript is hidden: remember what they need at full spacing and
        // resize the bar-only window to it.
        if (!refined && level == 0) UpdateClassicBarNeed(need);
        // Roomy bar: the action buttons share the spare width (macOS fillsWidth) in Classic instead of
        // leaving one hole before the trailing cluster. Refined's floating pill hugs its buttons instead.
        if (level == 0 && OverlayLayoutStyles.StretchesBarActions(style, ViewModel.IsBarMinimized))
            StretchBarActions(available, need);
        // The real numbers, for whoever runs the app: natural width at infinite width vs the window's, and the step used.
        AppLogger.Core.Debug($"Bar fit: need {need:F0} of {available:F0} DIPs (live={ViewModel.IsListening}, tightness {level})");
        if (need > available + 0.5 && ProfileNameLabel.Visibility == Visibility.Visible)
        {
            var natural = ProfileNameLabel.DesiredSize.Width;
            ProfileNameLabel.MaxWidth = Math.Max(24, natural - (need - available));
        }
    }

    private void UpdateClassicBarNeed(double need)
    {
        if (Math.Abs(need - _classicBarNeed) < 1) return;
        _classicBarNeed = need;
        if (ViewModel.IsExpanded || ViewModel.IsBarMinimized || _isAnimatingHeight) return;
        var width = CompactBarWidth;
        if (Math.Abs(AppWindow.Size.Width / RasterizationScale - width) >= 1)
            DispatcherQueue.TryEnqueue(() => UpdateCollapsedWindowSize(IsRefinedLayout));
    }

    private const double ProfileNameMaxWidth = 96;

    /// <summary>Most extra width one action button takes, so a very wide window does not balloon them.</summary>
    private const double MaxActionStretch = 80;

    /// <summary>
    /// macOS stretches Answer, Screen and Hide (live) or Show and Screen (idle) into the bar's spare
    /// width. A Grid column per button cannot share leftover space by content, so the extra goes
    /// into each visible capsule's side padding, equally.
    /// </summary>
    private void StretchBarActions(double available, double need)
    {
        var capsules = new List<(Border Capsule, FrameworkElement Owner)>
        {
            (ShowHideCapsule, ShowHideButton), (IdleScreenCapsule, IdleScreenButton),
            (LiveAnswerFill, LiveAnswerButton), (LiveScreenCapsule, LiveScreenButton),
        };
        var shown = new List<Border>();
        foreach (var (capsule, owner) in capsules)
            if (IsShownInBar(owner)) shown.Add(capsule);
        // One lone button (signed out) would just balloon; the old flexible gap is better then.
        if (shown.Count == 0 || (shown.Count < 2 && !ViewModel.IsListening)) return;

        // The status chip was counted as only its 12 minimum; it keeps its natural width.
        var chip = BarStatusChip.Visibility == Visibility.Visible
            ? Math.Max(0, BarStatusChip.DesiredSize.Width + BarStatusChip.Margin.Left + BarStatusChip.Margin.Right - 12)
            : 0;
        var free = available - need - chip - 4;
        if (free <= 0) return;

        var each = Math.Round(Math.Min(free / shown.Count, MaxActionStretch));
        foreach (var capsule in shown)
        {
            var pad = Math.Round(capsule.Padding.Left + each / 2);
            capsule.Padding = new Thickness(pad, 0, pad, 0);
        }
    }

    private bool IsShownInBar(FrameworkElement element)
    {
        for (DependencyObject d = element; d is not null && !ReferenceEquals(d, ExpandedBar); d = VisualTreeHelper.GetParent(d))
            if (d is UIElement { Visibility: not Visibility.Visible }) return false;
        return true;
    }

    /// <summary>The bar's width with everything at its natural size, the status chip counted as only its 12 minimum.</summary>
    private double MeasureBarNeed()
    {
        var savedSpacerWidth = BarSpacerColumn.Width;
        var savedBarWidth = ExpandedBar.Width;
        if (!IsFloatingPill) BarSpacerColumn.Width = GridLength.Auto;
        if (!double.IsNaN(savedBarWidth)) ExpandedBar.ClearValue(FrameworkElement.WidthProperty);
        try
        {
            InvalidateBarMeasureTree();
            ExpandedBar.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            var need = ExpandedBar.DesiredSize.Width;
            if (BarStatusChip.Visibility == Visibility.Visible)
            {
                var chip = BarStatusChip.DesiredSize.Width + BarStatusChip.Margin.Left + BarStatusChip.Margin.Right;
                if (chip > 12) need -= chip - 12;
            }
            return need;
        }
        finally
        {
            if (!IsFloatingPill) BarSpacerColumn.Width = savedSpacerWidth;
            if (!double.IsNaN(savedBarWidth)) ExpandedBar.Width = savedBarWidth;
        }
    }

    private void InvalidateBarMeasureTree()
    {
        foreach (FrameworkElement? el in new FrameworkElement?[]
                 { ShowHideCapsule, ShowHideButton, IdleScreenCapsule, IdleScreenButton,
                   LiveAnswerFill, LiveAnswerButton, LiveScreenCapsule, LiveScreenButton,
                   LiveReadingToggles, LiveActionButtons, ExpandedBar.Child as FrameworkElement, ExpandedBar })
        {
            el?.InvalidateMeasure();
        }
    }

    /// <summary>0 is the designed spacing; 1 and 2 shorten padding and gaps, never a label or a keycap.</summary>
    private void ApplyBarTightness(int level)
    {
        _barTightness = level;
        bool pill = level == 0 && IsFloatingPill;
        double chipPad = pill ? 8 : level switch { 0 => 9, 1 => 7, _ => 5 };
        // Before a meeting the buttons sit a little further apart (macOS idleItemSpacing);
        // Refined's floating pill keeps slim 26px items spaced comfortably inside a 34px capsule.
        double gap = pill ? 5 : level switch { 0 => ViewModel.IsListening ? 6 : 8, 1 => 4, _ => 3 };
        double endPad = pill ? (ViewModel.IsListening ? 8 : 6) : level switch { 0 => 10, 1 => 8, _ => 6 };
        ExpandedBar.Padding = new Thickness(endPad, 0, endPad, 0);
        foreach (var capsule in new[] { ShowHideCapsule, IdleScreenCapsule, LiveAnswerFill, LiveScreenCapsule })
            capsule.Padding = new Thickness(chipPad, 0, chipPad, 0);
        ApplyScreenCapsuleTightness();
        ProfileCapsule.Padding = new Thickness(chipPad - 1, 0, chipPad - 1, 0);
        double meetingPad = pill ? 10 : level switch { 0 => 12, 1 => 10, _ => 8 };
        MeetingButtonCapsule.Padding = new Thickness(meetingPad, 0, meetingPad, 0);
        ShowHideButton.Margin = new Thickness(gap, 0, 0, 0);
        SettingsGearButton.Margin = new Thickness(gap, 0, 0, 0);
        LiveStopButton.Margin = new Thickness(gap, 0, pill ? 3 : 0, 0);
        CollapseBarButton.Margin = new Thickness(level >= 2 ? 2 : gap, 0, 0, 0);
        LiveReadingToggles.Margin = new Thickness(ViewModel.IsListening ? gap : 0, 0, 0, 0);
        ReadingToggleButtons.Spacing = level >= 2 ? 4 : level == 1 ? 6 : 8;
        var dividerMargin = level >= 2 ? 5 : level == 1 ? 6 : 8;
        BarDividerLead.Margin = new Thickness(dividerMargin, 0, dividerMargin, 0);
        LiveStatusStack.Spacing = level >= 2 ? 5 : 7;
        LiveStatusCapsule.Padding = new Thickness(level >= 2 ? 7 : 8, 0, IsRefinedLayout || level >= 2 ? 2 : 3, 0);
        if (!pill) BarSpacerColumn.MinWidth = level >= 2 ? 0 : level == 1 ? 4 : 12;
        LiveActionButtons.Spacing = gap;
        BarLogoMark.Margin = new Thickness(0, 0, pill ? 5 : level switch { 0 => 8, 1 => 6, _ => 4 }, 0);
    }

    private void ApplyScreenCapsuleTightness()
    {
        var iconOnlyScreen = OverlayLayoutStyles.IconOnlyScreen(AppPreferences.Shared.OverlayLayoutStyle);
        LiveScreenCapsule.Width = iconOnlyScreen && !ViewModel.ShowScreenKeycap ? 26 : double.NaN;
        if (iconOnlyScreen) LiveScreenCapsule.Padding = new Thickness(5, 0, 5, 0);
        ApplyIdleScreenPresentation();
    }

    private void ApplyLiveBarSurfaces(ControlBarLayout layout)
    {
        var live = layout.Live;
        ExpandedBar.Padding = new Thickness(live ? 8 : 12, 0, live ? 8 : 12, 0);
        MeetingStartGroup.Visibility = IdleBarVisibility(live);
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
        var style = AppPreferences.Shared.OverlayLayoutStyle;
        // Refined: Large text and Glance leave the live bar (they moved to the answer header);
        // Minimize leaves the floating pill in both idle and live states.
        ReadingToggleButtons.Visibility = BarVisibility(live && !RefinedLiveBar(live));
        CollapseBarButton.Visibility = BarVisibility(OverlayLayoutStyles.ShowsMinimizeButton(style));
        MeetingButton.Visibility = BarVisibility(!live && ViewModel.ShowMeetingButton);
        if (live) MeetingButtonHalo.Visibility = Visibility.Collapsed;
        LiveScreenButton.Visibility = Visibility.Visible;
    }

    private void ApplyLiveBarNavigation(ControlBarLayout layout)
    {
        var live = layout.Live;
        var style = AppPreferences.Shared.OverlayLayoutStyle;
        var gearSize = OverlayLayoutStyles.SettingsDiameter(style, live);
        SettingsGearButton.Width = SettingsGearButton.Height = gearSize;
        SettingsGearButton.CornerRadius = new CornerRadius(gearSize / 2.0);
        SettingsGearBackplate.Width = SettingsGearBackplate.Height = gearSize;
        SettingsGearBackplate.CornerRadius = new CornerRadius(gearSize / 2.0);
        SettingsGearIcon.FontSize = IsRefinedLayout ? 12.5 : live ? 14 : 13;
        var iconOnly = OverlayLayoutStyles.IconOnlyScreen(style);
        LiveScreenLabel.Visibility = iconOnly ? Visibility.Collapsed : Visibility.Visible;
        LiveScreenCapsule.MinWidth = iconOnly ? 26 : 0;
        LiveScreenCapsule.Padding = iconOnly ? new Thickness(5, 0, 5, 0) : new Thickness(9, 0, 9, 0);
        ProfileChipButton.Visibility = IdleBarVisibility(live);
        // The toggle reads "Show" / "Hide" in every state; "Transcript" stays in its tooltip and automation name.
        SettingsGearIcon.Glyph = OverlayLayoutStyles.SettingsGlyph(AppPreferences.Shared.OverlayLayoutStyle, live);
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
        // A hugging Classic bar is sized to its content, keycaps included: judging it on its own (narrower)
        // width hid the cap, which shrank the bar again (691 -> 584 measured on the PC).
        var realWidth = ClassicBarHugWidth is not null && !ViewModel.IsExpanded && !ViewModel.IsBarMinimized
            ? width
            : AppWindow.Size.Width / RasterizationScale;
        bool transcriptCap = keycaps && (live ? realWidth >= 920 : realWidth >= 860);
        TranscriptKeycap.Visibility = BarVisibility(transcriptCap);
        return keycaps;
    }

    private void ApplyControlBarProfileName(ControlBarLayout layout)
    {
        var width = layout.Width;
        var live = layout.Live;
        var keycaps = layout.Keycaps;
        ProfileNameLabel.Visibility = BarVisibility(!IsRefinedLayout && width >= (live ? 860 : 780) && !keycaps && !(ViewModel.IsAuthenticated && !live));
    }

    private void ApplyLiveClockAndScreenKeycap(ControlBarLayout layout)
    {
        var width = layout.Width;
        ExpandedElapsedLabel.Visibility = BarVisibility(width >= 680 && ViewModel.ShowMeetingElapsed && !ViewModel.IsListening
           );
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
