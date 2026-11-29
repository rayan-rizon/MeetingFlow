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

    private void PositionWindowAtTopCenter()
    {
        try
        {
            var appWindow = GetAppWindow();
            if (appWindow is null) return;

            var displayArea = Microsoft.UI.Windowing.DisplayArea.Primary;
            var workArea = displayArea.WorkArea;
            var size = appWindow.Size;
            var topMarginPhysical = (int)Math.Round(20 * RasterizationScale);

            int x = workArea.X + (workArea.Width - size.Width) / 2;
            int y = workArea.Y + topMarginPhysical;
            appWindow.Move(new PointInt32(x, y));
            _horizontalCenterPhysical = x + size.Width / 2.0;
        }
        catch { /* Non-critical positioning */ }
    }

    // ── Drag Region (caption area for the control bar) ───────

    private AppWindow? GetAppWindow()
    {
        try
        {
            var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(this);
            var id = Microsoft.UI.Win32Interop.GetWindowIdFromWindow(hwnd);
            return AppWindow.GetFromWindowId(id);
        }
        catch { return null; }
    }

    /// <summary>
    /// Register the control bar area as the non-client caption drag region.
    /// macOS: isMovableByWindowBackground = true on the NSPanel.
    /// WinUI 3 equivalent: InputNonClientPointerSource.SetRegionRects (WinAppSDK 1.3+).
    /// The bar height is 48px (expanded) or 36px (minimized). Interactive controls
    /// within the region still receive their own pointer events normally.
    /// </summary>
    private void RefreshDragRegion()
    {
        try
        {
            var appWindow = GetAppWindow();
            if (appWindow is null) return;

            var source = InputNonClientPointerSource.GetForWindowId(appWindow.Id);
            source.SetRegionRects(NonClientRegionKind.Caption, Array.Empty<RectInt32>());
        }
        catch { /* Non-critical; fall back to no drag */ }
    }

    private void ControlBarDragArea_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        if (e.Handled || IsInteractiveElement(e.OriginalSource as DependencyObject))
            return;

        var dragSource = (UIElement)sender;
        var point = e.GetCurrentPoint(dragSource);
        if (!point.Properties.IsLeftButtonPressed)
            return;

        _isDraggingWindow = true;
        _dragSource = dragSource;
        _lastDragCursor = WindowHelper.GetCursorPosition();
        _dragStartWindowPos = AppWindow?.Position ?? new PointInt32(0, 0);
        dragSource.CapturePointer(e.Pointer);
        e.Handled = true;
    }

    private void ControlBarDragArea_PointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (!_isDraggingWindow)
            return;

        var point = e.GetCurrentPoint(_dragSource ?? ControlBarDragArea);
        if (!point.Properties.IsLeftButtonPressed)
        {
            EndWindowDrag(e.Pointer);
            return;
        }

        var cursor = WindowHelper.GetCursorPosition();
        int targetX = _dragStartWindowPos.X + (cursor.X - _lastDragCursor.X);
        int targetY = _dragStartWindowPos.Y + (cursor.Y - _lastDragCursor.Y);
        WindowHelper.MoveWindowToClamped(this, targetX, targetY);
        if (AppWindow is { } appWindow)
            _horizontalCenterPhysical = appWindow.Position.X + appWindow.Size.Width / 2.0;

        e.Handled = true;
    }

    private void ControlBarDragArea_PointerReleased(object sender, PointerRoutedEventArgs e)
    {
        EndWindowDrag(e.Pointer);
        e.Handled = true;
    }

    private void ControlBarDragArea_PointerCanceled(object sender, PointerRoutedEventArgs e) =>
        EndWindowDrag(e.Pointer);

    private void ControlBarDragArea_PointerCaptureLost(object sender, PointerRoutedEventArgs e)
    {
        _isDraggingWindow = false;
        _dragSource = null;
    }

    private void EndWindowDrag(Pointer pointer)
    {
        if (!_isDraggingWindow)
            return;

        _isDraggingWindow = false;
        (_dragSource ?? ControlBarDragArea).ReleasePointerCapture(pointer);
        _dragSource = null;
        _horizontalCenterPhysical = AppWindow.Position.X + AppWindow.Size.Width / 2.0;
    }

    private static bool IsInteractiveElement(DependencyObject? source)
    {
        while (source is not null)
        {
            if (source is ButtonBase or ToggleSwitch or TextBox or ComboBox or ListBoxItem or Slider or FlyoutPresenter)
                return true;

            source = VisualTreeHelper.GetParent(source);
        }

        return false;
    }
}
