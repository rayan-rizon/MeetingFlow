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

    private int ToPhysicalPixels(double effectivePixels) =>
        Math.Max(1, (int)Math.Round(effectivePixels * RasterizationScale));

    /// <summary>
    /// Settings › Panel Width (macOS overlayWidthSettingChanged): resize to the saved
    /// width, 880 standard up to 1040, keeping the current height.
    /// </summary>
    public void ApplyPreferredWidth()
    {
        ApplyResponseSurfaceForLayout();
        if (ViewModel.IsBarMinimized || AppWindow is null) return;
        var width = ViewModel.IsExpanded ? ExpandedTargetWidth : CompactBarWidth;
        var height = (int)Math.Round(AppWindow.Size.Height / RasterizationScale);
        SetLogicalWindowSize(width, height);
    }

    private void SetLogicalWindowSize(int width, int height)
    {
        var area = GetLogicalWorkArea(AppWindow);
        var previousFrame = GetLogicalFrame(AppWindow);
        (width, height) = OverlayLayoutPolicy.Fit(width, height, area.Width, area.Height);
        var pw = ToPhysicalPixels(width);
        var ph = ToPhysicalPixels(height);
        _horizontalCenterPhysical ??= (previousFrame.X + previousFrame.Width / 2) * RasterizationScale;
        // Report state must not disable centering when its surface is hidden/minimized.
        // Only an explicit resize gesture keeps the left edge anchored.
        var proposedX = !_isResizing || _resizeAnchorCenter
            ? (_horizontalCenterPhysical.Value - pw / 2.0) / RasterizationScale
            : previousFrame.X;
        var margin = OverlayLayoutPolicy.ScreenMargin;
        var x = Math.Clamp(proposedX, area.X + margin, Math.Max(area.X + margin, area.X + area.Width - width - margin));
        var y = Math.Clamp(previousFrame.Y, area.Y + margin, Math.Max(area.Y + margin, area.Y + area.Height - height - margin));
        var px = ToPhysicalPosition(x);
        var py = ToPhysicalPosition(y);
        if (AppWindow.Size.Width != pw || AppWindow.Size.Height != ph ||
            AppWindow.Position.X != px || AppWindow.Position.Y != py)
        {
            // Commit bounds together so WM_SIZE never paints a frame at the
            // old position before a separate Move re-centers the surface.
            AppWindow.MoveAndResize(new RectInt32(px, py, pw, ph));
        }

        // Re-shape against the size we just set, NOT AppWindow.Size — the latter is stale
        // until WM_SIZE pumps, which is what used to leave a region clipping the old bounds.
        ApplyPanelCornerRadius(CurrentCornerRadius);
        if (!_hasShapedBackdrop && _isSurfaceTransparent)
            WindowHelper.ClearWindowShapeToXaml(this);
        else if (!_hasShapedBackdrop)
            ShapeOpaqueWindow();
    }

    private WindowGeometry GetLogicalFrame(AppWindow appWindow)
    {
        double scale = RasterizationScale;
        return new WindowGeometry(
            appWindow.Position.X / scale,
            appWindow.Position.Y / scale,
            appWindow.Size.Width / scale,
            appWindow.Size.Height / scale);
    }

    private WindowGeometry GetLogicalWorkArea(AppWindow appWindow)
    {
        double scale = RasterizationScale;
        var displayArea = DisplayArea.GetFromWindowId(
            appWindow.Id,
            DisplayAreaFallback.Nearest);
        var workArea = displayArea.WorkArea;
        return new WindowGeometry(
            workArea.X / scale,
            workArea.Y / scale,
            workArea.Width / scale,
            workArea.Height / scale);
    }

    private void MoveLogicalWindow(AppWindow appWindow, WindowGeometry frame)
    {
        var position = new PointInt32(ToPhysicalPosition(frame.X), ToPhysicalPosition(frame.Y));
        if (appWindow.Position.X != position.X || appWindow.Position.Y != position.Y)
            appWindow.Move(position);
    }

    private int ToPhysicalPosition(double logicalPosition) =>
        (int)Math.Round(logicalPosition * RasterizationScale);
}
