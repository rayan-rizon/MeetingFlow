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

        var (minW, minH) = ComputeMinimumSurfaceSize();
        double effectiveWidth = AppWindow.Size.Width / RasterizationScale;
        double effectiveHeight = AppWindow.Size.Height / RasterizationScale;
        if (effectiveWidth < minW || effectiveHeight < minH)
        {
            SetLogicalWindowSize(
                Math.Max(minW, (int)Math.Round(effectiveWidth)),
                Math.Max(minH, (int)Math.Round(effectiveHeight)));
            return;
        }

        ApplyWindowRegion();
    }

    private (int Width, int Height) ComputeMinimumSurfaceSize()
    {
        int minW = ComputeMinimumWidth();
        int minH = ComputeMinimumHeight();
        var area = GetLogicalWorkArea(AppWindow);
        return OverlayLayoutPolicy.Fit(minW, minH, area.Width, area.Height);
    }

    private int ComputeMinimumWidth()
    {
        int minW = ViewModel.IsBarMinimized
            ? MinimizedBarWidth
            : ViewModel.IsExpanded ? ExpandedMinimumWidth() : Math.Min(MinExpandedWidth, CompactBarWidth);
        if (IsTranscriptLayoutAnimating) minW = Math.Min(minW, _transcriptLayoutStartWidth);
        if (_isAnimatingHeight && _heightAnimWidthTarget != _heightAnimWidthStart)
            minW = Math.Min(minW, Math.Min(_heightAnimWidthStart, _heightAnimWidthTarget));
        return minW;
    }

    private int ExpandedMinimumWidth() => UsesSingleColumn ? SingleColumnPresetWidth : MinExpandedWidth;

    private int ComputeMinimumHeight()
    {
        int minH = ViewModel.IsBarMinimized
            ? MinimizedBarHeight
            : _isAnimatingHeight ? CompactBarHeight : RestingUnminimizedHeight();
        return IsTranscriptLayoutAnimating ? Math.Min(minH, _transcriptLayoutStartHeight) : minH;
    }

    private int RestingUnminimizedHeight() => ViewModel.IsExpanded ? MinExpandedHeight : CompactBarHeight;

    private void OnBarMinimizedChanged(bool minimized)
    {
        StopTranscriptLayoutMotion();
        if (ViewModel.IsExpanded)
        {
            UpdateContainerShape(cornerRadius: ExpandedRadius, showBorder: true);
            RefreshDragRegion();
            return;
        }

        var duration = TimeSpan.FromMilliseconds(OverlayMotionPolicy.FastMs);
        if (minimized)
            ApplyMinimizedBarSurface(duration);
        else
            ApplyRestoredBarSurface(duration);

        RefreshDragRegion();
    }

    private void ApplyMinimizedBarSurface(TimeSpan duration)
    {
        if (OverlayContentBorder.Visibility == Visibility.Visible && !MotionIsInstant)
            AnimateElementOpacity(OverlayContentBorder, 0.0, 110);
        UpdateContainerShape(cornerRadius: MinimizedBarRadius, showBorder: false);

        // Refined: the surface that shrinks is the floating capsule, not the (wider) window around it.
        SurfaceMorph? morph = IsRefinedLayout && _lastExpandedBarWidth > 0
            ? new SurfaceMorph((int)Math.Round(_lastExpandedBarWidth), MinimizedBarHeight, MinimizedBarWidth, MinimizedBarHeight)
            : null;
        AnimateWindowHeight(MinimizedBarHeight, duration, onCompleted: SettleCollapsedContent, targetWidth: MinimizedBarWidth, morph: morph);
    }

    private void ApplyRestoredBarSurface(TimeSpan duration)
    {
        var w = ViewModel.IsExpanded ? ExpandedTargetWidth : CompactBarWidth;
        var barH = ViewModel.IsExpanded ? ResolveExpandedHeight() : CollapsedBarHeight(false);
        UpdateContainerShape(
            cornerRadius: ViewModel.IsExpanded ? ExpandedRadius : CompactBarRadius,
            showBorder: ViewModel.IsExpanded);

        // Refined: the pill grows into the floating capsule (not the wider window around it). The container's chrome
        // stands in for the capsule until the tween ends, so the glass and the shape grow together.
        SurfaceMorph? morph = null;
        if (IsRefinedLayout && !ViewModel.IsExpanded && barH == OverlayLayoutPolicy.RefinedBarHeight)
        {
            var barWidth = Math.Min(MeasureFloatingBarWidth(), w);
            if (barWidth > MinimizedBarWidth)
            {
                HoldContainerChrome();
                morph = new SurfaceMorph(MinimizedBarWidth, MinimizedBarHeight, barWidth, MinimizedBarHeight, HoldChrome: true);
            }
        }
        AnimateWindowHeight(barH, duration, onCompleted: SettleRestoredBar, targetWidth: w, morph: morph);
    }

    /// <summary>A tween that replaced a collapse drops that collapse's callback, so the hidden panel is settled here.</summary>
    private void SettleCollapsedContent()
    {
        if (!ViewModel.IsExpanded) OverlayContentBorder.Visibility = Visibility.Collapsed;
    }

    private void SettleRestoredBar()
    {
        SettleCollapsedContent();
        if (_floatingPillApplied) ScheduleBackdropResync();
    }

    /// <summary>The pill is wider while a meeting runs (timer, stop, pause): follow the meeting state as macOS does.</summary>
    private void ResizeMinimizedPill()
    {
        if (!ViewModel.IsBarMinimized || ViewModel.IsExpanded) return;
        AnimateWindowHeight(MinimizedBarHeight, TimeSpan.FromMilliseconds(OverlayMotionPolicy.FastMs), targetWidth: MinimizedBarWidth);
    }

    private void OnExpansionChanged(bool expanded)
    {
        StopTranscriptLayoutMotion();
        UpdateContainerShape(cornerRadius: expanded ? ExpandedRadius : CompactBarRadius, showBorder: expanded);

        if (expanded)
            ExpandOverlaySurface();
        else
            CollapseOverlaySurface();
    }

    private void ExpandOverlaySurface()
    {
        int expandW = ResolveExpandTargetWidth();
        int currentW = (int)Math.Round(AppWindow.Size.Width / RasterizationScale);
        bool morphWidth = ShouldMorphExpandWidth(currentW, expandW);
        SnapWidthBeforeExpandIfNeeded(currentW, expandW, morphWidth);

        UpdateContentMode(animate: true);
        if (!ViewModel.ShowMeetingReport) AnimateContentTransition(true);

        AnimateWindowHeight(
            ResolveExpandTargetHeight(),
            TimeSpan.FromMilliseconds(OverlayMotionPolicy.FastMs),
            onCompleted: ResyncFloatingBackdropIfNeeded,
            targetWidth: morphWidth ? expandW : null);
    }

    private bool ShouldMorphExpandWidth(int currentW, int expandW) =>
        currentW != expandW && !ViewModel.ShowMeetingReport && !MotionIsInstant;

    private void SnapWidthBeforeExpandIfNeeded(int currentW, int expandW, bool morphWidth)
    {
        if (currentW != expandW && !morphWidth)
            SetLogicalWindowSize(expandW, (int)Math.Round(AppWindow.Size.Height / RasterizationScale));
    }

    private void CollapseOverlaySurface()
    {
        AnimateContentTransition(false);
        AnimateWindowHeight(
            CollapsedBarHeight(ViewModel.IsBarMinimized),
            TimeSpan.FromMilliseconds(OverlayMotionPolicy.FastMs),
            onCompleted: () => OverlayContentBorder.Visibility = Visibility.Collapsed);
    }

    private int ResolveExpandTargetWidth()
    {
        if (ViewModel.ShowMeetingReport && _reportTargetFrame is { } reportFrame)
            return (int)Math.Round(reportFrame.Width);
        if (UsesSingleColumn)
            return ExpandedTargetWidth;
        double currentWidth = AppWindow.Size.Width / RasterizationScale;
        return currentWidth >= MinExpandedWidth
            ? (int)Math.Round(currentWidth)
            : OverlayLayoutPolicy.PreferredWidth(AppPreferences.Shared.OverlayWidth);
    }

    private int ResolveExpandTargetHeight()
    {
        int savedHeight = ResolveExpandedHeight();
        return ViewModel.ShowMeetingReport ? CurrentReportTargetHeight(savedHeight) : savedHeight;
    }

    private void ResyncFloatingBackdropIfNeeded()
    {
        if (_floatingPillApplied) ScheduleBackdropResync();
    }
}
