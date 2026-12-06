using System;
using System.Collections.Generic;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

// Layout style (macOS OverlayLayoutStyle): Classic is the layout shipped so far and stays the default.
// Refined changes what the bar and the answer card carry, and detaches the control bar as a floating pill
// above a separate card in both idle and live-meeting states.
public sealed partial class OverlayWindow
{
    private bool IsRefinedLayout => OverlayLayoutStyles.IsRefined(AppPreferences.Shared.OverlayLayoutStyle);

    /// <summary>Refined, in a meeting: the bar drops the reading toggles (Glance and Copy move
    /// to the answer header), as on macOS.</summary>
    private bool RefinedLiveBar(bool live) => live && IsRefinedLayout;

    // ── Floating pill (Refined, idle and live) ──
    //
    // The bar is its own capsule: it hugs its buttons, has its own tint and edge, and the acrylic is masked to the pill plus a
    // separate card below it (RoundedAcrylicBackdrop.SetFloating). The card's chrome layers simply start below the bar
    // row, so the card is a surface of its own with a few points of air above it.
    private const double FloatingPillHeight = 34;
    private bool _floatingPillApplied;
    private readonly System.Collections.Generic.Dictionary<FrameworkElement, Thickness> _chromeBaseMargins = new();

    private bool IsFloatingPill =>
        OverlayLayoutStyles.IsFloatingPill(AppPreferences.Shared.OverlayLayoutStyle, ViewModel.IsBarMinimized);

    private bool IsStandaloneCompactNotice =>
        IsFloatingPill && !ViewModel.IsExpanded && ViewModel.ShowCompactNoticeBanner;

    private int FeedbackHeight => OverlayLayoutPolicy.FeedbackHeight(
        ViewModel.ShowBanner, ViewModel.ShowCompactNoticeBanner, IsFloatingPill && !ViewModel.IsExpanded);

    private int CollapsedBarHeight(bool minimized) => OverlayLayoutPolicy.CollapsedHeight(
        minimized, ViewModel.ShowBanner, IsRefinedLayout, ViewModel.ShowCompactNoticeBanner);

    private void DismissCompactNotice_Click(object sender, RoutedEventArgs e) => ViewModel.DismissCompactNotice();

    private int CurrentBarRowHeight => IsRefinedLayout ? OverlayLayoutPolicy.RefinedBarHeight : OverlayLayoutPolicy.BarHeight;

    private IEnumerable<FrameworkElement> PanelChromeLayers()
    {
        foreach (var layer in new FrameworkElement?[]
                 { PanelTintLayer, PanelSweepLayer, PanelEdgeLayer, PanelStrokeLayer, PanelInnerBevelLayer,
                   StealthGlowLayer, StealthEdgeLayer, StealthSweepLayer })
            if (layer is not null) yield return layer;
    }

    private void ApplyFloatingPill()
    {
        // A bar growing out of the pill keeps the container's chrome until the tween ends (BarMorph.HoldContainerChrome).
        if (_closed || ExpandedBar is null || _chromeHeld) return;
        var floating = IsFloatingPill;
        var standaloneNotice = IsStandaloneCompactNotice;

        ApplyBarChrome(floating);
        ApplyFloatingControlSizing(floating);
        UpdateChromeLayerMargins(floating);
        ApplyStandaloneCompactNoticeChrome(standaloneNotice);
        UpdateFloatingBackdrop(floating);

        _floatingPillApplied = floating;
        if (floating)
        {
            ScheduleBackdropResync();
        }
    }

    private void ApplyStandaloneCompactNoticeChrome(bool standaloneNotice)
    {
        foreach (var layer in PanelChromeLayers())
            layer.Opacity = standaloneNotice ? 0 : 1;

        if (CompactNoticePill is null) return;
        if (standaloneNotice)
        {
            CompactNoticePill.Background = new SolidColorBrush(OverlayTintBrush.Color);
        }
        else if (RootGrid.Resources.TryGetValue("BarButtonFill", out var fillObj) && fillObj is Brush fill)
        {
            CompactNoticePill.Background = fill;
        }
    }

    private void CompactNoticePill_SizeChanged(object sender, SizeChangedEventArgs e)
    {
        if (IsStandaloneCompactNotice)
            UpdateFloatingBackdrop(IsFloatingPill);
    }

    private void ApplyBarChrome(bool floating)
    {
        if (floating)
        {
            ApplyFloatingBarChrome();
        }
        else
        {
            RestoreClassicBarChrome();
        }
        InvalidateBarFit();
    }

    private void ApplyFloatingBarChrome()
    {
        // The pill chrome: slim 34px capsule matching macOS refinedPillHeight with 26px inner controls (4px top/bottom clearance).
        // FloatingPillHeight (34) + 6 DIP air gap below == OverlayLayoutPolicy.RefinedBarHeight (40).
        var tint = OverlayTintBrush.Color;
        ExpandedBar.Height = FloatingPillHeight;
        ExpandedBar.Margin = new Thickness(0, 1, 0, 5);
        ExpandedBar.HorizontalAlignment = HorizontalAlignment.Center;
        ExpandedBar.CornerRadius = new CornerRadius(FloatingPillHeight / 2);
        ExpandedBar.BackgroundSizing = BackgroundSizing.OuterBorderEdge;
        ExpandedBar.UseLayoutRounding = true;
        ExpandedBar.Background = new SolidColorBrush(tint);
        ApplyFloatingPillEdge(AppPreferences.Shared.StealthMode || RuntimeLaunchOptions.StealthPreview);
        BarSpacerColumn.Width = GridLength.Auto;
        BarSpacerColumn.MinWidth = 0;
    }

    private void RestoreClassicBarChrome()
    {
        // PanelTintLayer supplies the same single tint used by the floating pill.
        ExpandedBar.Height = OverlayLayoutPolicy.BarHeight;
        ExpandedBar.Margin = new Thickness(0);
        ExpandedBar.ClearValue(FrameworkElement.HorizontalAlignmentProperty);
        ExpandedBar.CornerRadius = new CornerRadius(0);
        ExpandedBar.Background = new SolidColorBrush(Colors.Transparent);
        ExpandedBar.BorderBrush = new SolidColorBrush(Colors.Transparent);
        ExpandedBar.BorderThickness = new Thickness(0);
        BarSpacerColumn.Width = new GridLength(1, GridUnitType.Star);
        BarSpacerColumn.MinWidth = _barTightness >= 2 ? 0 : _barTightness == 1 ? 4 : 12;
        QueueBarFit();
    }

    private void UpdateChromeLayerMargins(bool floating)
    {
        // The card's chrome starts below the bar row; the panel's own layers no longer sit behind the bar.
        foreach (var layer in PanelChromeLayers())
        {
            UpdateLayerMargin(layer, floating);
        }
    }

    private void UpdateLayerMargin(FrameworkElement layer, bool floating)
    {
        if (!_chromeBaseMargins.TryGetValue(layer, out var baseMargin))
        {
            _chromeBaseMargins[layer] = baseMargin = layer.Margin;
        }

        var topOffset = floating ? OverlayLayoutPolicy.RefinedBarHeight : 0;
        layer.Margin = new Thickness(baseMargin.Left, baseMargin.Top + topOffset, baseMargin.Right, baseMargin.Bottom);
    }

    private void ScheduleBackdropResync()
    {
        // Re-sync after XAML completes layout so the acrylic pill rect reflects updated ActualWidth.
        DispatcherQueue.TryEnqueue(() =>
        {
            if (!_closed && _floatingPillApplied)
            {
                UpdateFloatingBackdrop(true);
            }
        });
    }

    private void ApplyFloatingPillEdge(bool stealth)
    {
        if (!IsFloatingPill || ExpandedBar is null) return;
        var neutral = ThemeManager.OverlayIsDark
            ? Color.FromArgb(0x29, 0xFF, 0xFF, 0xFF)
            : Color.FromArgb(0x1F, 0, 0, 0);
        ExpandedBar.BorderBrush = new SolidColorBrush(stealth ? Color.FromArgb(0x6B, 0xCC, 0xDE, 0xFF) : neutral);
        ExpandedBar.BorderThickness = new Thickness(1);
    }

    private void ApplyFloatingControlSizing(bool floating)
    {
        ApplyMeetingButtonSizing(floating);
        ApplyStatusCapsuleSizing(floating);
        ApplyActionCapsuleSizing(floating);
        ApplySettingsGearSizing(floating);
        ApplyLiveStopButtonSizing();
        ApplyReadingToggleButtonsSizing();
        ApplyFeedbackBannerSizing(floating);
    }

    private void ApplyMeetingButtonSizing(bool floating)
    {
        if (BarLogoMark is not null)
        {
            BarLogoMark.LogoSize = OverlayLayoutStyles.LogoSize(AppPreferences.Shared.OverlayLayoutStyle);
        }

        if (MeetingButtonCapsule is not null)
        {
            MeetingButtonCapsule.Height = 26;
            MeetingButtonCapsule.CornerRadius = new CornerRadius(13);
            MeetingButtonCapsule.MinWidth = floating || !ViewModel.IsAuthenticated ? 92 : 150;
        }

        if (MeetingButtonShadowHost is not null)
        {
            MeetingButtonShadowHost.Height = 26;
            MeetingButtonShadowShape.Margin = new Thickness(2);
            MeetingButtonShadowShape.RadiusX = MeetingButtonShadowShape.RadiusY = 11;
        }
    }

    private void ApplyStatusCapsuleSizing(bool floating)
    {
        if (LiveStatusCapsule is not null)
        {
            LiveStatusCapsule.Height = OverlayLayoutStyles.StatusHeight(AppPreferences.Shared.OverlayLayoutStyle);
            LiveStatusCapsule.CornerRadius = new CornerRadius(LiveStatusCapsule.Height / 2);
        }

        if (LivePauseChip is not null)
        {
            LivePauseChip.Height = floating ? 20 : 24;
            LivePauseChip.CornerRadius = new CornerRadius(floating ? 10 : 12);
        }
    }

    private void ApplyActionCapsuleSizing(bool floating)
    {
        var height = 26;
        var cornerRadius = new CornerRadius(13);

        foreach (var capsule in new[] { ShowHideCapsule, IdleScreenCapsule, LiveAnswerFill, LiveScreenCapsule, ProfileCapsule })
        {
            if (capsule is not null)
            {
                capsule.Height = height;
                capsule.CornerRadius = cornerRadius;
            }
        }
    }

    private void ApplySettingsGearSizing(bool floating)
    {
        var size = OverlayLayoutStyles.SettingsDiameter(AppPreferences.Shared.OverlayLayoutStyle, ViewModel.IsListening);
        if (SettingsGearButton is not null)
        {
            SettingsGearButton.Width = size;
            SettingsGearButton.Height = size;
            SettingsGearButton.CornerRadius = new CornerRadius(size / 2.0);
        }

        if (SettingsGearBackplate is not null)
        {
            SettingsGearBackplate.Width = SettingsGearBackplate.Height = size;
            SettingsGearBackplate.CornerRadius = new CornerRadius(size / 2.0);
        }

        if (SettingsGearIcon is not null)
        {
            SettingsGearIcon.FontSize = floating ? 12.5 : ViewModel.IsListening ? 14 : 13;
        }
    }

    private void ApplyLiveStopButtonSizing()
    {
        var stopSize = OverlayLayoutStyles.StopDiameter(AppPreferences.Shared.OverlayLayoutStyle);
        if (LiveStopButton is not null)
        {
            LiveStopButton.Width = stopSize;
            LiveStopButton.Height = stopSize;
            LiveStopButton.CornerRadius = new CornerRadius(stopSize / 2.0);
        }

        if (LiveStopBorder is not null)
        {
            LiveStopBorder.Width = LiveStopBorder.Height = stopSize;
            LiveStopBorder.CornerRadius = new CornerRadius(stopSize / 2.0);
        }
    }

    private void ApplyReadingToggleButtonsSizing()
    {
        foreach (var child in ReadingToggleButtons.Children)
        {
            if (child is Button button)
            {
                ConfigureReadingToggleButton(button);
            }
        }
    }

    private static void ConfigureReadingToggleButton(Button button)
    {
        button.Width = button.Height = 26;
        button.CornerRadius = new CornerRadius(13);
        if (button.Content is Grid content)
        {
            content.Width = content.Height = 26;
        }
    }

    private void ApplyFeedbackBannerSizing(bool floating)
    {
        var standaloneBanner = floating && !ViewModel.IsExpanded;
        if (FeedbackBanners is not null)
        {
            FeedbackBanners.Height = FeedbackHeight;
        }

        var margin = standaloneBanner ? new Thickness(0) : new Thickness(8, 6, 8, 0);
        var cornerRadius = new CornerRadius(standaloneBanner ? 14 : 12);
        var borderThickness = new Thickness(standaloneBanner ? 0 : 1);
        var padding = standaloneBanner ? new Thickness(12, 0, 12, 0) : new Thickness(10, 6, 10, 6);

        ApplyBannerStyle(WarningBanner, margin, cornerRadius, borderThickness, padding);
        ApplyBannerStyle(ShortcutConflictBanner, margin, cornerRadius, borderThickness, padding);
        ApplyBannerStyle(ErrorBanner, margin, cornerRadius, borderThickness, padding);
    }

    private static void ApplyBannerStyle(Border? banner, Thickness margin, CornerRadius cornerRadius, Thickness borderThickness, Thickness padding)
    {
        if (banner is null) return;
        banner.Margin = margin;
        banner.CornerRadius = cornerRadius;
        banner.BorderThickness = borderThickness;
        banner.Padding = padding;
    }

    private void UpdateFloatingBackdrop(bool floating)
    {
        try
        {
            if (!floating || _chromeHeld)
            {
                WindowHelper.SetShapedBackdropFloating(this, false, 0, default);
                return;
            }
            var origin = ExpandedBar.TransformToVisual(MainContainer).TransformPoint(new Windows.Foundation.Point(0, 0));
            var pill = new Windows.Foundation.Rect(origin.X, origin.Y, ExpandedBar.ActualWidth, FloatingPillHeight);
            if (IsStandaloneCompactNotice)
            {
                Windows.Foundation.Rect? noticeRect = null;
                if (CompactNoticePill is { ActualWidth: > 0, ActualHeight: > 0 })
                {
                    var no = CompactNoticePill.TransformToVisual(MainContainer).TransformPoint(new Windows.Foundation.Point(0, 0));
                    noticeRect = new Windows.Foundation.Rect(no.X, no.Y, CompactNoticePill.ActualWidth, CompactNoticePill.ActualHeight);
                }
                WindowHelper.SetShapedBackdropFloating(this, true, 9999, pill, noticeRect);
                return;
            }
            WindowHelper.SetShapedBackdropFloating(this, true, OverlayLayoutPolicy.RefinedBarHeight, pill);
        }
        catch { /* the pill keeps its own tint; only the blur behind it waits for layout */ }
    }

    /// <summary>Refined motion (RefinedMotion): the answer surface opening from the bar, the transcript column arriving
    /// beside the answer, and the refine chips cascading in. Classic keeps its own motion.</summary>
    private bool _transcriptPanelWasVisible;

    private void ApplyRefinedMotion(System.ComponentModel.PropertyChangedEventArgs e)
    {
        if (_closed) return;
        // Live partials also notify ShowTranscriptPanel. Only animate an actual arrival.
        if (e.PropertyName == nameof(OverlayViewModel.ShowTranscriptPanel))
        {
            var arriving = ViewModel.ShowTranscriptPanel && !_transcriptPanelWasVisible;
            _transcriptPanelWasVisible = ViewModel.ShowTranscriptPanel;
            if (arriving && ViewModel.IsExpanded && !MotionIsInstant)
                RefinedMotion.EnterFromEdge(TranscriptPanel);
        }
        // The pill follows the meeting, sign-in and minimize state; IsExpanded only alters standalone notices in Refined.
        if (e.PropertyName is nameof(OverlayViewModel.IsListening) or nameof(OverlayViewModel.IsAuthenticated)
            or nameof(OverlayViewModel.IsBarMinimized)
            || (e.PropertyName == nameof(OverlayViewModel.IsExpanded) && (IsRefinedLayout || IsFloatingPill != _floatingPillApplied)))
            ApplyFloatingPill();
        if (!IsRefinedLayout) return;
        switch (e.PropertyName)
        {
            case nameof(OverlayViewModel.ShowMomentAnswer) when ViewModel.ShowMomentAnswer:
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (MeetingChipsList?.ItemsPanelRoot is Panel panel)
                        RefinedMotion.Cascade(panel.Children);
                });
                break;
        }
    }

    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _copyResetTimer;

    // Refined's header Copy: the same action as Ctrl+Alt+C (a click handler, so Classic's "no Copy button" parity
    // guard on the toolbar stays true) plus macOS's 1.5 s "Copied" pill confirmation.
    private void RefinedCopy_Click(object sender, RoutedEventArgs e)
    {
        if (!ViewModel.HasCopyableResponse) return;
        ViewModel.CopyAnswerFromShortcut();
        ShowCopiedFeedbackPill();
    }

    private void ShowCopiedFeedbackPill()
    {
        if (RefinedCopyLabel is null || RefinedCopyCheckIcon is null) return;
        RefinedCopyLabel.Text = "Copied";
        RefinedCopyCheckIcon.Visibility = Visibility.Visible;
        _copyResetTimer ??= CreateCopyResetTimer();
        _copyResetTimer.Stop();
        _copyResetTimer.Start();
    }

    private Microsoft.UI.Dispatching.DispatcherQueueTimer CreateCopyResetTimer()
    {
        var timer = DispatcherQueue.CreateTimer();
        timer.Interval = TimeSpan.FromSeconds(1.5);
        timer.IsRepeating = false;
        timer.Tick += (_, _) =>
        {
            if (_closed) return;
            if (RefinedCopyLabel is not null) RefinedCopyLabel.Text = "Copy";
            if (RefinedCopyCheckIcon is not null) RefinedCopyCheckIcon.Visibility = Visibility.Collapsed;
        };
        return timer;
    }

    /// <summary>Applies every Refined-only difference; calling it in Classic restores the original look.</summary>
    private void ApplyLayoutStyle()
    {
        if (_closed || ExpandedBar is null) return;
        var refined = IsRefinedLayout;

        ApplyFloatingPill();

        // The bar: re-run the live-bar layout so the toggles / minimize / gear follow the style.
        _liveBarState = null;
        _liveStatusAppearanceState = null;
        _barFitKey = null;
        ApplyLiveBarLayout();
        UpdateControlBarDensity();
        UpdateCollapsedWindowSize(refined);

        // The answer header: Glance icon (macOS RefinedReadingPills), plus Copy on the question row.
        RefinedHeaderActions.Visibility = refined ? Visibility.Visible : Visibility.Collapsed;
        if (RefinedCopyHost is not null)
            RefinedCopyHost.Visibility = refined ? Visibility.Visible : Visibility.Collapsed;

        ApplySoftBoxLead(refined);
        ApplyComposerSendStyle(refined);
    }

    private void UpdateCollapsedWindowSize(bool refined)
    {
        if (!ViewModel.IsExpanded && !ViewModel.IsBarMinimized)
        {
            SetLogicalWindowSize(CompactBarWidth, OverlayLayoutPolicy.CollapsedHeight(false, ViewModel.ShowBanner, refined));
        }
    }

    private void ApplySoftBoxLead(bool refined)
    {
        // The line to say first: a soft box in Refined (HighlightsKeyLines turns it on).
        if (StreamingText is not null) StreamingText.SoftBoxLead = refined;
        if (CompletedText is not null) CompletedText.SoftBoxLead = refined;
    }

    private void ApplyComposerSendStyle(bool refined)
    {
        // One primary action: in Refined the composer's Send is the orange disc (as in the reference layout).
        if (AnswerNoteSend is null) return;
        AnswerNoteSend.Background = refined
            ? new SolidColorBrush(Color.FromArgb(0xFF, 0xFF, 0x55, 0x00))
            : (Brush)Application.Current.Resources["AccentBlue"];
        AnswerNoteSend.Foreground = refined
            ? new SolidColorBrush(Colors.White)
            : new SolidColorBrush(Color.FromArgb(0xFF, 0x0B, 0x12, 0x1A));
    }
}
