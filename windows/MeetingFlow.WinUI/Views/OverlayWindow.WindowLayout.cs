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

    private void OnSizeChanged(object sender, WindowSizeChangedEventArgs args)
    {
        UpdateControlBarDensity();
        if (_floatingPillApplied) UpdateFloatingBackdrop(true);
        // Enforce minimum window size (macOS min 540×250 for overlay, 160×36 for minimized pill).
        // While the expand/collapse height animation is running we deliberately drive the
        // window between the bar height (56) and the expanded height — the floor must
        // follow the same logic or we'd clamp the animation back up to MinExpandedHeight.
        // The bar alone is narrower than the overlay (CompactBarWidth); only the expanded
        // overlay has the standard minimum.
        int minW = ViewModel.IsBarMinimized
            ? MinimizedBarWidth
            : ViewModel.IsExpanded ? (UsesSingleColumn ? SingleColumnPresetWidth : MinExpandedWidth)
            : Math.Min(MinExpandedWidth, CompactBarWidth);
        int minH;
        if (_transcriptLayoutTimer is not null) minW = Math.Min(minW, _transcriptLayoutStartWidth);
        if (ViewModel.IsBarMinimized)
            minH = MinimizedBarHeight;
        else if (_isAnimatingHeight)
            minH = CompactBarHeight; // allow animation to descend to the bar height
        else
            minH = ViewModel.IsExpanded ? MinExpandedHeight : CompactBarHeight;

        var effectiveWidth = AppWindow.Size.Width / RasterizationScale;
        var effectiveHeight = AppWindow.Size.Height / RasterizationScale;
        var area = GetLogicalWorkArea(AppWindow);
        (minW, minH) = OverlayLayoutPolicy.Fit(minW, minH, area.Width, area.Height);
        bool tooSmall = effectiveWidth < minW || effectiveHeight < minH;
        if (tooSmall)
        {
            SetLogicalWindowSize(
                Math.Max(minW, (int)Math.Round(effectiveWidth)),
                Math.Max(minH, (int)Math.Round(effectiveHeight)));
            return; // Exit early; SizeChanged will fire again with correct size
        }

        ApplyWindowRegion();
    }

    private void OnBarMinimizedChanged(bool minimized)
    {
        StopTranscriptLayoutMotion();
        // macOS: minimized pill ~200px wide × 36px tall, expanded uses saved width
        if (ViewModel.IsExpanded)
        {
            UpdateContainerShape(cornerRadius: ExpandedRadius, showBorder: true);
            RefreshDragRegion();
            return;
        }

        // Cancel any in-flight height animation — minimize/restore takes priority
        // over a still-running expand/collapse tween. Without this, the ticker
        // would keep driving the height back to CompactBarHeight (56) and even
        // re-stamp the saved width over our 200×36 pill.
        StopHeightAnimation();

        if (minimized)
        {
            UpdateContainerShape(cornerRadius: MinimizedBarRadius, showBorder: false);
            SetLogicalWindowSize(MinimizedBarWidth, MinimizedBarHeight);
        }
        else
        {
            // Compact bar always restores to CompactBarWidth; only expanded overlay uses saved OverlayWidth
            var w = ViewModel.IsExpanded ? ExpandedTargetWidth : CompactBarWidth;
            var barH = ViewModel.IsExpanded
                ? ResolveExpandedHeight()
                : OverlayLayoutPolicy.CollapsedHeight(false, ViewModel.ShowBanner, IsRefinedLayout);
            UpdateContainerShape(
                cornerRadius: ViewModel.IsExpanded ? ExpandedRadius : CompactBarRadius,
                showBorder: ViewModel.IsExpanded);
            SetLogicalWindowSize(w, barH);
        }

        // Quick fade-in for newly visible bar state; refresh caption drag region
        RefreshDragRegion();
        try
        {
            if (_compositor is null) return;
            var target = minimized ? (Microsoft.UI.Xaml.UIElement)MinimizedBar : ExpandedBar;
            if (target is null) return;
            AnimationHelper.FadeIn(target, TimeSpan.FromMilliseconds(150));
        }
        catch { }
    }

    private void OnExpansionChanged(bool expanded)
    {
        StopTranscriptLayoutMotion();
        // macOS UnifiedView shows/hides OverlayView with .transition(.move(edge: .top)
        // .combined(with: .opacity)) inside an animated VStack. The window grows because
        // the SwiftUI content does — bar height (56) → bar + overlay.
        //
        // WinUI 3 has no equivalent layout-driven window resize, so we explicitly:
        //   1. Drive the OverlayContentBorder's visibility (no x:Bind — we own it).
        //   2. Animate the window height with a cubic-ease-out timer (~280 ms).
        //   3. Run a Composition slide+fade on the content in parallel.
        // The two animations share the same easing so the bar never appears to
        // "jump" away from the overlay.
        UpdateContainerShape(cornerRadius: expanded ? ExpandedRadius : CompactBarRadius, showBorder: expanded);

        if (expanded)
        {
            // Transcript visibility changes height only. Report presentation
            // explicitly owns its width; normal expansion preserves the bar.
            var expandW = ViewModel.ShowMeetingReport && _reportTargetFrame is { } reportFrame
                ? (int)Math.Round(reportFrame.Width)
                : UsesSingleColumn ? ExpandedTargetWidth
                : AppWindow.Size.Width / RasterizationScale >= MinExpandedWidth
                    ? (int)Math.Round(AppWindow.Size.Width / RasterizationScale)
                    : OverlayLayoutPolicy.PreferredWidth(AppPreferences.Shared.OverlayWidth);
            var currentW = (int)Math.Round(AppWindow.Size.Width / RasterizationScale);
            if (currentW != expandW)
            {
                var currentH = (int)Math.Round(AppWindow.Size.Height / RasterizationScale);
                SetLogicalWindowSize(expandW, currentH);
            }
            UpdateContentMode(animate: true);
            var savedHeight = ResolveExpandedHeight();
            var targetH = ViewModel.ShowMeetingReport
                ? CurrentReportTargetHeight(savedHeight)
                : savedHeight;
            if (!ViewModel.ShowMeetingReport)
                AnimateContentTransition(true);
            AnimateWindowHeight(targetH, TimeSpan.FromMilliseconds(280));
        }
        else
        {
            // Keep the existing width: hiding content must not move the bar's
            // ends or cross density thresholds and replace its visible labels.
            AnimateContentTransition(false);
            AnimateWindowHeight(OverlayLayoutPolicy.CollapsedHeight(ViewModel.IsBarMinimized, ViewModel.ShowBanner, IsRefinedLayout), TimeSpan.FromMilliseconds(280),
                onCompleted: () => OverlayContentBorder.Visibility = Visibility.Collapsed);
        }
    }
}
