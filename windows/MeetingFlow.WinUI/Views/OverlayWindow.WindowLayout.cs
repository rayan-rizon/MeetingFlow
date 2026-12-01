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
        PlayBarMorphReveal(minimized ? MinimizedBar : ExpandedBar);
    }

    private void ApplyMinimizedBarSurface(TimeSpan duration)
    {
        if (OverlayContentBorder.Visibility == Visibility.Visible && !MotionIsInstant)
            AnimateElementOpacity(OverlayContentBorder, 0.0, 110);
        UpdateContainerShape(cornerRadius: MinimizedBarRadius, showBorder: false);
        AnimateWindowHeight(MinimizedBarHeight, duration, onCompleted: SettleCollapsedContent, targetWidth: MinimizedBarWidth);
    }

    private void ApplyRestoredBarSurface(TimeSpan duration)
    {
        var w = ViewModel.IsExpanded ? ExpandedTargetWidth : CompactBarWidth;
        var barH = ViewModel.IsExpanded ? ResolveExpandedHeight() : CollapsedBarHeight(false);
        UpdateContainerShape(
            cornerRadius: ViewModel.IsExpanded ? ExpandedRadius : CompactBarRadius,
            showBorder: ViewModel.IsExpanded);
        AnimateWindowHeight(barH, duration, onCompleted: SettleRestoredBar, targetWidth: w);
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

    private void PlayBarMorphReveal(UIElement? target)
    {
        if (target is null) return;
        try
        {
            var visual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(target);
            visual.StopAnimation("Opacity");
            visual.StopAnimation("Scale");
            if (MotionIsInstant || _compositor is null)
            {
                visual.Opacity = 1f;
                visual.Scale = System.Numerics.Vector3.One;
                return;
            }
            var ease = _compositor.CreateCubicBezierEasingFunction(
                new System.Numerics.Vector2(0.22f, 1f),
                new System.Numerics.Vector2(0.36f, 1f));
            var duration = TimeSpan.FromMilliseconds(160);
            if (target is FrameworkElement fe)
                visual.CenterPoint = new System.Numerics.Vector3((float)Math.Max(1, fe.ActualWidth) / 2f, (float)Math.Max(1, fe.ActualHeight) / 2f, 0f);

            var fade = _compositor.CreateScalarKeyFrameAnimation();
            fade.InsertKeyFrame(0f, 0.25f);
            fade.InsertKeyFrame(1f, 1f, ease);
            fade.Duration = duration;

            var scale = _compositor.CreateVector3KeyFrameAnimation();
            scale.InsertKeyFrame(0f, new System.Numerics.Vector3(0.97f, 0.97f, 1f));
            scale.InsertKeyFrame(1f, System.Numerics.Vector3.One, ease);
            scale.Duration = duration;

            visual.StartAnimation("Opacity", fade);
            visual.StartAnimation("Scale", scale);
        }
        catch { }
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
        RevealRestoredExpandedBarIfNeeded(morphWidth, currentW);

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

    private void RevealRestoredExpandedBarIfNeeded(bool morphWidth, int currentW)
    {
        if (morphWidth && currentW <= MinimizedBarWidthListening + 20)
            PlayBarMorphReveal(ExpandedBar);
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
