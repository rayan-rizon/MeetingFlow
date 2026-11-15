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
        if (_closed || ExpandedBar is null) return;
        var floating = IsFloatingPill;
        if (floating)
        {
            // The pill chrome: slim 34px capsule matching macOS refinedPillHeight with 26px inner controls (4px top/bottom clearance).
            // FloatingPillHeight (34) + 6 DIP air gap below == OverlayLayoutPolicy.RefinedBarHeight (40).
            var tint = OverlayTintBrush.Color;
            ExpandedBar.Height = FloatingPillHeight;
            ExpandedBar.Margin = new Thickness(0, 1, 0, 5);
            ExpandedBar.HorizontalAlignment = HorizontalAlignment.Center;
            ExpandedBar.CornerRadius = new CornerRadius(FloatingPillHeight / 2);
            ExpandedBar.Background = new SolidColorBrush(tint);
            ExpandedBar.BorderBrush = new SolidColorBrush(ThemeManager.OverlayIsDark
                ? Color.FromArgb(0x29, 0xFF, 0xFF, 0xFF)
                : Color.FromArgb(0x1F, 0x00, 0x00, 0x00));
            ExpandedBar.BorderThickness = new Thickness(1);
            BarSpacerColumn.Width = GridLength.Auto;
            BarSpacerColumn.MinWidth = 0;
        }
        else if (_floatingPillApplied)
        {
            ExpandedBar.Height = OverlayLayoutPolicy.BarHeight;
            ExpandedBar.Margin = new Thickness(0);
            ExpandedBar.ClearValue(FrameworkElement.HorizontalAlignmentProperty);
            ExpandedBar.CornerRadius = new CornerRadius(0);
            ExpandedBar.ClearValue(Border.BackgroundProperty);
            ExpandedBar.ClearValue(Border.BorderBrushProperty);
            ExpandedBar.BorderThickness = new Thickness(0);
            BarSpacerColumn.Width = new GridLength(1, GridUnitType.Star);
            BarSpacerColumn.MinWidth = 12;
        }

        ApplyFloatingControlSizing(floating);

        // The card's chrome starts below the bar row; the panel's own layers no longer sit behind the bar.
        foreach (var layer in PanelChromeLayers())
        {
            if (!_chromeBaseMargins.TryGetValue(layer, out var baseMargin)) _chromeBaseMargins[layer] = baseMargin = layer.Margin;
            layer.Margin = floating ? new Thickness(baseMargin.Left, baseMargin.Top + OverlayLayoutPolicy.RefinedBarHeight, baseMargin.Right, baseMargin.Bottom) : baseMargin;
        }

        UpdateFloatingBackdrop(floating);
        _floatingPillApplied = floating;
        if (floating)
        {
            // Re-sync after XAML completes layout so the acrylic pill rect reflects updated ActualWidth.
            DispatcherQueue.TryEnqueue(() => { if (!_closed && _floatingPillApplied) UpdateFloatingBackdrop(true); });
        }
    }

    private void ApplyFloatingControlSizing(bool floating)
    {
        if (BarLogoMark is not null) BarLogoMark.LogoSize = OverlayLayoutStyles.LogoSize(AppPreferences.Shared.OverlayLayoutStyle);
        if (MeetingButtonCapsule is not null)
        {
            MeetingButtonCapsule.Height = floating ? 26 : 30;
            MeetingButtonCapsule.CornerRadius = new CornerRadius(floating ? 13 : 15);
            MeetingButtonCapsule.MinWidth = floating ? 0 : 150;
        }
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
        foreach (var capsule in new[] { ShowHideCapsule, IdleScreenCapsule, LiveAnswerFill, LiveScreenCapsule, ProfileCapsule })
        {
            if (capsule is null) continue;
            capsule.Height = floating ? 26 : 28;
            capsule.CornerRadius = new CornerRadius(floating ? 13 : 14);
        }
        foreach (var circle in new[] { SettingsGearButton, LiveStopButton })
        {
            if (circle is null) continue;
            var size = ReferenceEquals(circle, SettingsGearButton)
                ? OverlayLayoutStyles.SettingsDiameter(AppPreferences.Shared.OverlayLayoutStyle, ViewModel.IsListening)
                : OverlayLayoutStyles.StopDiameter(AppPreferences.Shared.OverlayLayoutStyle);
            circle.Width = size;
            circle.Height = size;
            circle.CornerRadius = new CornerRadius(size / 2.0);
        }
        SettingsGearBackplate.Width = SettingsGearBackplate.Height = SettingsGearButton.Width - 1;
        SettingsGearIcon.FontSize = floating ? 12.5 : 13;
        var stopSize = OverlayLayoutStyles.StopDiameter(AppPreferences.Shared.OverlayLayoutStyle);
        LiveStopBorder.Width = LiveStopBorder.Height = stopSize;
        LiveStopBorder.CornerRadius = new CornerRadius(stopSize / 2.0);
        if (LiveStopBorder.Child is Grid stopContent) stopContent.Width = stopContent.Height = stopSize;
        foreach (var child in ReadingToggleButtons.Children)
        {
            if (child is not Button button) continue;
            button.Width = button.Height = 28;
            button.CornerRadius = new CornerRadius(14);
            if (button.Content is Grid content) content.Width = content.Height = 28;
        }
        var standaloneBanner = floating && !ViewModel.IsExpanded;
        if (FeedbackBanners is not null)
        {
            FeedbackBanners.Height = standaloneBanner ? OverlayLayoutPolicy.RefinedBannerHeight : OverlayLayoutPolicy.BannerHeight;
        }
        foreach (var banner in new[] { WarningBanner, ErrorBanner })
        {
            if (banner is null) continue;
            banner.Margin = standaloneBanner ? new Thickness(0) : new Thickness(8, 6, 8, 0);
            banner.CornerRadius = new CornerRadius(standaloneBanner ? 14 : 12);
            banner.BorderThickness = new Thickness(standaloneBanner ? 0 : 1);
            banner.Padding = standaloneBanner ? new Thickness(12, 0, 12, 0) : new Thickness(10, 6, 10, 6);
        }
    }

    private void UpdateFloatingBackdrop(bool floating)
    {
        try
        {
            if (!floating)
            {
                WindowHelper.SetShapedBackdropFloating(this, false, 0, default);
                return;
            }
            var origin = ExpandedBar.TransformToVisual(MainContainer).TransformPoint(new Windows.Foundation.Point(0, 0));
            var pill = new Windows.Foundation.Rect(origin.X, origin.Y, ExpandedBar.ActualWidth, FloatingPillHeight);
            WindowHelper.SetShapedBackdropFloating(this, true, OverlayLayoutPolicy.RefinedBarHeight, pill);
        }
        catch { /* the pill keeps its own tint; only the blur behind it waits for layout */ }
    }

    /// <summary>Refined motion (RefinedMotion): the answer surface opening from the bar, the transcript column arriving
    /// beside the answer, and the refine chips cascading in. Classic keeps its own motion.</summary>
    private void ApplyRefinedMotion(System.ComponentModel.PropertyChangedEventArgs e)
    {
        if (_closed) return;
        // The pill follows the meeting, sign-in and expand state whatever else changes.
        if (e.PropertyName is nameof(OverlayViewModel.IsListening) or nameof(OverlayViewModel.IsAuthenticated)
            or nameof(OverlayViewModel.IsBarMinimized) or nameof(OverlayViewModel.IsExpanded))
            ApplyFloatingPill();
        if (!IsRefinedLayout) return;
        switch (e.PropertyName)
        {
            case nameof(OverlayViewModel.IsExpanded) when ViewModel.IsExpanded:
                DispatcherQueue.TryEnqueue(() => RefinedMotion.EnterFromTop(OverlayContentBorder));
                break;
            case nameof(OverlayViewModel.ShowTranscriptPanel) when ViewModel.ShowTranscriptPanel:
                DispatcherQueue.TryEnqueue(() => RefinedMotion.EnterFromEdge(TranscriptPanel));
                break;
            case nameof(OverlayViewModel.ShowMomentAnswer) when ViewModel.ShowMomentAnswer:
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (MeetingChipsList?.ItemsPanelRoot is Panel panel)
                        RefinedMotion.Cascade(panel.Children);
                });
                break;
        }
    }

    // Refined's header Copy: the same action as Ctrl+Alt+C (a click handler, so Classic's "no Copy button" parity
    // guard on the toolbar stays true).
    private void RefinedCopy_Click(object sender, RoutedEventArgs e) => ViewModel.CopyAnswerFromShortcut();

    /// <summary>Applies every Refined-only difference; calling it in Classic restores the original look.</summary>
    private void ApplyLayoutStyle()
    {
        if (_closed || ExpandedBar is null) return;
        var refined = IsRefinedLayout;

        ApplyFloatingPill();

        // The bar: re-run the live-bar layout so the toggles / minimize / gear follow the style.
        _liveBarState = null;
        _barFitKey = null;
        ApplyLiveBarLayout();
        UpdateControlBarDensity();
        if (!ViewModel.IsExpanded && !ViewModel.IsBarMinimized)
            SetLogicalWindowSize(CompactBarWidth, OverlayLayoutPolicy.CollapsedHeight(false, ViewModel.ShowBanner, refined));

        // The answer header: Copy + Glance icons.
        RefinedHeaderActions.Visibility = refined ? Visibility.Visible : Visibility.Collapsed;

        // The line to say first: a soft box in Refined (HighlightsKeyLines turns it on).
        if (StreamingText is not null) StreamingText.SoftBoxLead = refined;
        if (CompletedText is not null) CompletedText.SoftBoxLead = refined;

        // One primary action: in Refined the composer's Send is the orange disc (as in the reference layout).
        if (AnswerNoteSend is not null)
        {
            AnswerNoteSend.Background = refined
                ? new SolidColorBrush(Color.FromArgb(0xFF, 0xFF, 0x55, 0x00))
                : (Brush)Application.Current.Resources["AccentBlue"];
            AnswerNoteSend.Foreground = refined
                ? new SolidColorBrush(Colors.White)
                : new SolidColorBrush(Color.FromArgb(0xFF, 0x0B, 0x12, 0x1A));
        }
    }
}
