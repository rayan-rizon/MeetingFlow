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

    /// <summary>
    /// macOS StealthRim parity: a soft outer silver glow (rim.opacity(0.14), lineWidth: 3.5) +
    /// 1pt inner silver edge (rim.opacity(0.42)) + 0.9s white sweep on activation while hidden
    /// from screen capture; specular glass edge while visible.
    /// </summary>
    private void ApplyStealthRim()
    {
        bool stealth = AppPreferences.Shared.StealthMode || RuntimeLaunchOptions.StealthPreview;
        ApplyFloatingPillEdge(stealth);
        bool playSweep = stealth && _lastStealthRimState == false;
        _lastStealthRimState = stealth;

        if (stealth)
        {
            if (StealthEdgeLayer is not null) StealthEdgeLayer.Visibility = Visibility.Visible;
            if (StealthGlowLayer is not null) StealthGlowLayer.Visibility = Visibility.Visible;
            if (PanelStrokeLayer is not null) PanelStrokeLayer.BorderThickness = new Thickness(0);
            if (IsFloatingPill && ExpandedBar is not null)
                ExpandedBar.BorderBrush = new SolidColorBrush(Color.FromArgb(0x6B, 0xCC, 0xDE, 0xFF));
            if (playSweep) AnimationHelper.PlayStealthRimSweep(StealthSweepLayer);
        }
        else
        {
            if (StealthEdgeLayer is not null) StealthEdgeLayer.Visibility = Visibility.Collapsed;
            if (StealthGlowLayer is not null) StealthGlowLayer.Visibility = Visibility.Collapsed;
            if (StealthSweepLayer is not null) StealthSweepLayer.Visibility = Visibility.Collapsed;
            if (PanelStrokeLayer is not null) PanelStrokeLayer.BorderThickness = new Thickness(1.0);
            if (IsFloatingPill && ExpandedBar is not null)
            {
                ExpandedBar.BorderBrush = new SolidColorBrush(ThemeManager.OverlayIsDark
                    ? Color.FromArgb(0x1E, 0xFF, 0xFF, 0xFF)
                    : Color.FromArgb(0x1A, 0x00, 0x00, 0x00));
            }
        }
    }

    private void UpdateContainerShape(int cornerRadius, bool showBorder)
    {
        try
        {
            ApplyPanelCornerRadius(cornerRadius);
            ApplyStealthRim();
            ApplyWindowRegion(cornerRadius);
        }
        catch { }
    }

    /// <summary>
    /// Hand the window's silhouette to XAML in every bar state.
    /// </summary>
    /// <remarks>
    /// This used to branch: DWM rounding when expanded, a GDI <c>SetWindowRgn</c> capsule
    /// otherwise. Both were wrong for different reasons. A GDI region is a one-bit stencil, so
    /// its arc is a visible staircase — the pixelated corners on the compact bar. DWM's own
    /// rounding is anti-aliased but its radius is the shell's, not the 22px this app draws, so
    /// the expanded card's corners were the wrong size. With the window surface transparent,
    /// the rounded Border inside <c>MainContainer</c> is the shape, at whatever radius the
    /// state calls for, anti-aliased by the compositor.
    /// </remarks>
    private void ApplyWindowRegion(int? cornerRadius = null)
    {
        try
        {
            var radius = cornerRadius ?? CurrentCornerRadius;
            ApplyPanelCornerRadius(radius);

            if (_hasShapedBackdrop)
            {
                return;
            }
            if (_isSurfaceTransparent)
            {
                // XAML owns the silhouette; no region, and DWM must not round on top of it.
                WindowHelper.ClearWindowShapeToXaml(this);
                return;
            }

            // Opaque surface: the acrylic fills the HWND rect, so the OS has to shape it.
            // DWM's rounding is anti-aliased; a GDI region is not. See ShapeOpaqueWindow.
            ShapeOpaqueWindow();
        }
        catch { }
    }

    /// <summary>
    /// Shape an opaque-surfaced overlay window with DWM's own anti-aliased rounding.
    /// </summary>
    /// <remarks>
    /// <para>
    /// When the window surface cannot be made per-pixel transparent, the acrylic backdrop
    /// paints the whole HWND rectangle and something outside XAML has to cut the shape. There
    /// are exactly two mechanisms, and they trade different things:
    /// </para>
    /// <list type="bullet">
    /// <item><description>
    /// <c>SetWindowRgn</c> can cut any radius, including macOS's full 22px pill, but a GDI
    /// region is a one-bit stencil — every pixel is wholly kept or wholly cut, so the arc
    /// renders as a visible staircase. This is what produced the reported jagged corners.
    /// </description></item>
    /// <item><description>
    /// <c>DWMWCP_ROUND</c> is composited and properly anti-aliased, but its radius is the
    /// shell's (about 8px) and cannot be set, so the compact bar reads as a rounded rectangle
    /// rather than a pill.
    /// </description></item>
    /// </list>
    /// <para>
    /// Smooth-but-smaller beats sharp-but-jagged: aliasing looks like a rendering defect,
    /// a smaller radius looks like a design choice. The XAML Border keeps drawing at the macOS
    /// radius so its own edge treatment still reads correctly inside the DWM shape.
    /// </para>
    /// </remarks>
    private void ShapeOpaqueWindow() => WindowHelper.UseAntialiasedDwmCorners(this);

    private double? _lastAppliedPanelRadius;
    private Microsoft.UI.Composition.CompositionRoundedRectangleGeometry? _gpuRevealClipGeometry;
    private Microsoft.UI.Composition.CompositionGeometricClip? _gpuRevealClip;

    private void ApplyPanelCornerRadius(int radius)
    {
        // Match the acrylic's clamped radius, including the compact capsule.
        var width = MainContainer.ActualWidth > 0 ? MainContainer.ActualWidth : AppWindow.Size.Width / RasterizationScale;
        var height = _animatedSurfaceHeight ?? (MainContainer.ActualHeight > 0 ? MainContainer.ActualHeight : AppWindow.Size.Height / RasterizationScale);
        var exactRadius = Math.Max(0, Math.Min(radius, Math.Min(width, height) / 2.0));
        // On an opaque surface the window's real shape is DWM's, not ours. Drawing the scrim
        // at the macOS radius inside that shape would leave four bright wedges where the bare
        // acrylic is visible past the scrim's rounded edge.
        if (!_isSurfaceTransparent && !_hasShapedBackdrop)
            exactRadius = Math.Min(exactRadius, DwmShellCornerRadius);

        if (_lastAppliedPanelRadius is null || Math.Abs(_lastAppliedPanelRadius.Value - exactRadius) > 0.01)
        {
            _lastAppliedPanelRadius = exactRadius;
            ApplyPanelLayerCorners(new CornerRadius(exactRadius));
        }
        var targetBorderThickness = AppPreferences.Shared.StealthMode
            ? new Thickness(0)
            : new Thickness(1.0);
        if (PanelStrokeLayer.BorderThickness != targetBorderThickness)
        {
            PanelStrokeLayer.BackgroundSizing = BackgroundSizing.OuterBorderEdge;
            PanelStrokeLayer.BorderThickness = targetBorderThickness;
        }

        // Clear any stale Composition geometric clip on MainContainer so anti-aliased edge pixels
        // on PanelStrokeLayer and ExpandedBar are never hard-chopped at 100% scale.
        var visual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(MainContainer);
        if (visual.Clip is not null) visual.Clip = null;

        var rootVisual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(RootGrid);
        if (_animatedSurfaceHeight is not null)
        {
            var clipW = (float)Math.Max(1, _isAnimatingHeight && _heightAnimWidth > 0 ? _heightAnimWidth : width);
            var clipH = (float)Math.Max(1, height);
            var clipR = (float)Math.Min(exactRadius, Math.Min(clipW, clipH) / 2.0);
            if (_gpuRevealClipGeometry is null && _compositor is not null)
            {
                _gpuRevealClipGeometry = _compositor.CreateRoundedRectangleGeometry();
                _gpuRevealClip = _compositor.CreateGeometricClip(_gpuRevealClipGeometry);
            }
            if (_gpuRevealClipGeometry is not null && _gpuRevealClip is not null)
            {
                _gpuRevealClipGeometry.Offset = new System.Numerics.Vector2(
                    (float)Math.Max(0, (RootGrid.ActualWidth - clipW) / 2.0), 0f);
                _gpuRevealClipGeometry.Size = new System.Numerics.Vector2(clipW, clipH);
                _gpuRevealClipGeometry.CornerRadius = new System.Numerics.Vector2(clipR, clipR);
                if (!ReferenceEquals(rootVisual.Clip, _gpuRevealClip))
                    rootVisual.Clip = _gpuRevealClip;
            }
        }
        else if (rootVisual.Clip is not null)
        {
            rootVisual.Clip = null;
        }
        if (RootGrid.Clip is not null) RootGrid.Clip = null;

        // The acrylic lives behind the XAML tree, so its mask has to be told the new shape.
        double? animatedWidth = _isAnimatingHeight && _heightAnimWidth > 0 ? _heightAnimWidth : null;
        WindowHelper.UpdateShapedBackdrop(this, exactRadius, _animatedSurfaceHeight, animatedWidth);
    }

    private void ApplyPanelLayerCorners(CornerRadius radius)
    {
        MainContainer.CornerRadius = radius;
        InnerContainer.CornerRadius = radius;
        PanelTintLayer.CornerRadius = radius;
        PanelSweepLayer.CornerRadius = radius;
        PanelEdgeLayer.CornerRadius = radius;
        PanelStrokeLayer.CornerRadius = radius;
        if (StealthGlowLayer is not null) StealthGlowLayer.CornerRadius = radius;
        if (StealthEdgeLayer is not null) StealthEdgeLayer.CornerRadius = radius;
        if (StealthSweepLayer is not null) StealthSweepLayer.CornerRadius = radius;
        // Compact acrylic already supplies its outer edge; a second rim draws
        // a parallel curve at the end of the capsule.
        if (PanelTopBevel is not null) PanelTopBevel.CornerRadius = radius;
        if (PanelBottomBevel is not null) PanelBottomBevel.CornerRadius = radius;
    }
}
