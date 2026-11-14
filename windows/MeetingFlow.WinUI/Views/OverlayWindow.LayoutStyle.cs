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
// Refined, on Windows, changes what the bar and the answer card carry; the floating, separately-surfaced
// bar pill of the macOS Refined layout is not ported (the Windows overlay is one shaped window surface).
public sealed partial class OverlayWindow
{
    private bool IsRefinedLayout => OverlayLayoutStyles.IsRefined(AppPreferences.Shared.OverlayLayoutStyle);

    /// <summary>Refined, in a meeting: the bar drops the reading toggles and Minimize (Glance and Copy move
    /// to the answer header), as on macOS.</summary>
    private bool RefinedLiveBar(bool live) => live && IsRefinedLayout;

    // ── Floating pill (Refined, in a meeting) ──
    //
    // The bar is its own capsule: it hugs its buttons, has its own tint and edge, and the acrylic is masked to the pill plus a
    // separate answer card below it (RoundedAcrylicBackdrop.SetFloating). The card's chrome layers simply start below the bar
    // row, so the card is a surface of its own with a few points of air above it.
    private const double FloatingPillHeight = 34;
    private bool _floatingPillApplied;
    private readonly System.Collections.Generic.Dictionary<FrameworkElement, Thickness> _chromeBaseMargins = new();

    private bool IsFloatingPill =>
        IsRefinedLayout && ViewModel.IsListening && ViewModel.IsAuthenticated && !ViewModel.IsBarMinimized;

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
            // The pill chrome: the card's tint and a hairline, a capsule that hugs its buttons.
            var tint = OverlayTintBrush.Color;
            ExpandedBar.Height = FloatingPillHeight;
            ExpandedBar.Margin = new Thickness(0, 3, 0, 3);
            ExpandedBar.HorizontalAlignment = HorizontalAlignment.Center;
            ExpandedBar.CornerRadius = new CornerRadius(FloatingPillHeight / 2);
            ExpandedBar.Background = new SolidColorBrush(tint);
            ExpandedBar.BorderBrush = new SolidColorBrush(Color.FromArgb(0x29, 0xFF, 0xFF, 0xFF));
            ExpandedBar.BorderThickness = new Thickness(1);
        }
        else if (_floatingPillApplied)
        {
            ExpandedBar.Height = 40;
            ExpandedBar.Margin = new Thickness(0);
            ExpandedBar.ClearValue(FrameworkElement.HorizontalAlignmentProperty);
            ExpandedBar.CornerRadius = new CornerRadius(0);
            ExpandedBar.ClearValue(Border.BackgroundProperty);
            ExpandedBar.ClearValue(Border.BorderBrushProperty);
            ExpandedBar.BorderThickness = new Thickness(0);
        }

        // The card's chrome starts below the bar row; the panel's own layers no longer sit behind the bar.
        foreach (var layer in PanelChromeLayers())
        {
            if (!_chromeBaseMargins.TryGetValue(layer, out var baseMargin)) _chromeBaseMargins[layer] = baseMargin = layer.Margin;
            layer.Margin = floating ? new Thickness(baseMargin.Left, baseMargin.Top + OverlayLayoutPolicy.BarHeight, baseMargin.Right, baseMargin.Bottom) : baseMargin;
        }

        UpdateFloatingBackdrop(floating);
        _floatingPillApplied = floating;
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
            WindowHelper.SetShapedBackdropFloating(this, true, OverlayLayoutPolicy.BarHeight, pill);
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
