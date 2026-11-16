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

    // ── Resize Handle ─────────────────────────────────────────

    // The panel resizes three ways, as on macOS: the corner grip (width and height, expanded only)
    // and the left and right edges (width only, collapsed bar included). Deltas come from the
    // screen cursor, not the pointer position: the window moves while it resizes, so a position
    // relative to it drifts under the cursor.
    private enum ResizeGrip { Corner, LeftEdge, RightEdge }

    /// <summary>The edges resize the bar in every state but the minimized pill; the corner only exists expanded.</summary>
    private void UpdateResizeEdges()
    {
        var visible = ViewModel.IsBarMinimized ? Visibility.Collapsed : Visibility.Visible;
        ResizeEdgeLeft.Visibility = visible;
        ResizeEdgeRight.Visibility = visible;
    }

    private void BeginResize(ResizeGrip grip, UIElement handle, PointerRoutedEventArgs e)
    {
        if (!e.GetCurrentPoint(handle).Properties.IsLeftButtonPressed) return;
        StopTranscriptLayoutMotion();
        _isResizing = true;
        _resizeGrip = grip;
        _resizeAnchorCenter = grip != ResizeGrip.Corner;
        handle.CapturePointer(e.Pointer);
        _resizeStartCursor = WindowHelper.GetCursorPosition();
        if (AppWindow is { } appWindow)
        {
            _resizeStartSize = new Windows.Graphics.SizeInt32(
                (int)Math.Round(appWindow.Size.Width / RasterizationScale),
                (int)Math.Round(appWindow.Size.Height / RasterizationScale));
            // Grow around where the bar is now, not where it was first placed.
            _horizontalCenterPhysical = appWindow.Position.X + appWindow.Size.Width / 2.0;
        }
        e.Handled = true;
    }

    private void ContinueResize(PointerRoutedEventArgs e)
    {
        if (!_isResizing) return;
        ApplyResizeToCursor();
        e.Handled = true;
    }

    private void ApplyResizeToCursor()
    {
        var cursor = WindowHelper.GetCursorPosition();
        var deltaX = (cursor.X - _resizeStartCursor.X) / RasterizationScale;
        var deltaY = (cursor.Y - _resizeStartCursor.Y) / RasterizationScale;

        int width, height = _resizeStartSize.Height;
        if (_resizeGrip == ResizeGrip.Corner)
        {
            width = (int)Math.Round(_resizeStartSize.Width + deltaX);
            height = (int)Math.Round(Math.Clamp(_resizeStartSize.Height + deltaY, MinExpandedHeight, OverlayLayoutPolicy.MaxHeight));
        }
        else
        {
            // The window grows about its centre, so the dragged edge travels with the cursor
            // only if the width changes by twice the distance moved.
            var edge = _resizeGrip == ResizeGrip.RightEdge ? deltaX : -deltaX;
            width = (int)Math.Round(_resizeStartSize.Width + 2 * edge);
        }
        // One column has the preset's width and only grows taller; two columns are the user's to widen.
        // Refined's single column may be dragged from the preset's width up to the maximum.
        width = UsesSingleColumn
            ? (IsRefinedLayout ? Math.Clamp(width, SingleColumnPresetWidth, OverlayLayoutPolicy.MaxWidth) : ExpandedTargetWidth)
            : Math.Clamp(width, OverlayLayoutPolicy.MinWidth, OverlayLayoutPolicy.MaxWidth);

        SetLogicalWindowSize(width, height);
    }

    private void EndResize(UIElement handle, PointerRoutedEventArgs e)
    {
        if (!_isResizing) return;
        // The last move event can trail the cursor; settle on where it was released.
        ApplyResizeToCursor();
        _isResizing = false;
        handle.ReleasePointerCapture(e.Pointer);

        if (AppWindow is { } appWindow)
        {
            // The single column has a fixed width; only the two-column width is the user's.
            if (UsesSingleColumn && IsRefinedLayout) AppPreferences.Shared.OverlaySingleWidth = Math.Clamp(
                Math.Round(appWindow.Size.Width / RasterizationScale), SingleColumnPresetWidth, OverlayLayoutPolicy.MaxWidth);
            if (!UsesSingleColumn) AppPreferences.Shared.OverlayWidth = Math.Clamp(
                Math.Round(appWindow.Size.Width / RasterizationScale), OverlayLayoutPolicy.MinWidth, OverlayLayoutPolicy.MaxWidth);
            _horizontalCenterPhysical = appWindow.Position.X + appWindow.Size.Width / 2.0;
            if (_resizeGrip == ResizeGrip.Corner || ViewModel.IsExpanded)
            {
                // Edge drags change only the width, but the height is re-stamped so a resize
                // baseline always exists for the automatic sizing that follows.
                AppPreferences.Shared.OverlayHeight = appWindow.Size.Height / RasterizationScale
                    - (ViewModel.ShowBanner ? OverlayLayoutPolicy.BannerHeight : 0);
                _automaticExpandedHeight = (int)Math.Round(AppPreferences.Shared.OverlayHeight);
                _responseExtentAtResize = ActiveResponseContent.ActualHeight;
                _transcriptExtentAtResize = TranscriptScrollViewer.ExtentHeight;
            }
        }
        e.Handled = true;
    }

    private void ResizeHandle_PointerPressed(object sender, PointerRoutedEventArgs e) => BeginResize(ResizeGrip.Corner, ResizeHandle, e);
    private void ResizeHandle_PointerMoved(object sender, PointerRoutedEventArgs e) => ContinueResize(e);
    private void ResizeHandle_PointerReleased(object sender, PointerRoutedEventArgs e) => EndResize(ResizeHandle, e);
    private void ResizeEdgeLeft_PointerPressed(object sender, PointerRoutedEventArgs e) => BeginResize(ResizeGrip.LeftEdge, ResizeEdgeLeft, e);
    private void ResizeEdgeLeft_PointerMoved(object sender, PointerRoutedEventArgs e) => ContinueResize(e);
    private void ResizeEdgeLeft_PointerReleased(object sender, PointerRoutedEventArgs e) => EndResize(ResizeEdgeLeft, e);
    private void ResizeEdgeRight_PointerPressed(object sender, PointerRoutedEventArgs e) => BeginResize(ResizeGrip.RightEdge, ResizeEdgeRight, e);
    private void ResizeEdgeRight_PointerMoved(object sender, PointerRoutedEventArgs e) => ContinueResize(e);
    private void ResizeEdgeRight_PointerReleased(object sender, PointerRoutedEventArgs e) => EndResize(ResizeEdgeRight, e);
}
