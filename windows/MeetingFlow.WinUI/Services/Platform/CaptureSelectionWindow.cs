using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.WindowsRuntime;
using System.Threading.Tasks;
using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Graphics;
using Windows.Storage.Streams;
using WinColor = Windows.UI.Color;
using Rectangle = System.Drawing.Rectangle;

namespace MeetingFlow.WinUI.Services;

/// <summary>What the user picked in the capture picker (macOS CaptureSelection).</summary>
public enum CaptureSelectionKind { Area, Window, FullScreen }

/// <summary>
/// <paramref name="MonitorPixels"/> is in the frozen monitor's own pixel space
/// (origin at the monitor's top-left); for a window it is the window's visible
/// part, used as the fallback crop if the window cannot be captured on its own.
/// </summary>
public sealed record CaptureSelection(
    CaptureSelectionKind Kind,
    Rectangle Monitor,
    Rectangle MonitorPixels,
    IntPtr Window,
    string Name,
    bool StackOnly);

/// <summary>
/// The single capture picker (macOS CaptureSelectionController): drag for an
/// area, click a window, or use the keyboard for everything.
///
/// It replaced two pickers that did overlapping jobs — a window list in a
/// toolbar flyout for Ctrl+Alt+S and a drag-to-select for Ctrl+Alt+A — whose
/// results went to two different places. The monitor under the pointer is
/// frozen and shown full screen; the window is excluded from screen capture,
/// so nobody in the meeting sees it.
///
/// Keys: Enter captures the highlighted window (the whole screen when none is),
/// F the whole screen, Tab / Shift+Tab move between windows, Space switches
/// between "read now" and "add to stack", Esc cancels. Holding Shift when you
/// release the mouse or press Enter also adds to the stack.
/// </summary>
internal sealed class CaptureSelectionWindow : Window
{
    private sealed class SelectionCoordinator
    {
        public readonly TaskCompletionSource<CaptureSelection?> Result = new();
        public readonly List<CaptureSelectionWindow> Pickers = new();
        public bool StackOnly;
        private bool _closingAll;

        public void ToggleMode()
        {
            StackOnly = !StackOnly;
            foreach (var picker in Pickers) picker.UpdateModeText();
        }

        public void Complete(CaptureSelection? selection)
        {
            if (_closingAll) return;
            _closingAll = true;
            Result.TrySetResult(selection);
            foreach (var picker in Pickers.ToArray())
            {
                try { picker.Close(); } catch { /* already closed */ }
            }
            var activeOverlay = App.Current?.ActiveOverlayWindow;
            if (activeOverlay is not null && activeOverlay.AppWindow?.IsVisible == true)
                WindowHelper.SetTopmost(activeOverlay, true);
        }
    }

    private readonly SelectionCoordinator _coordinator;
    private readonly System.Drawing.Size _pixels;
    private readonly Rectangle _monitor;
    private readonly IReadOnlyList<ScreenCaptureService.CaptureTarget> _windows;
    private ScreenCaptureService.CaptureTarget? _highlighted;

    private static readonly WinColor Accent = WinColor.FromArgb(0xFF, 0xFF, 0x55, 0x00);
    private readonly Microsoft.UI.Xaml.Shapes.Path _dim = new() { Fill = new SolidColorBrush(WinColor.FromArgb(0x60, 0, 0, 0)) };
    private readonly Microsoft.UI.Xaml.Shapes.Rectangle _border = new()
    {
        Stroke = new SolidColorBrush(Accent), StrokeThickness = 2, Visibility = Visibility.Collapsed,
    };
    private readonly TextBlock _label = new() { FontSize = 11, Foreground = new SolidColorBrush(Colors.White) };
    private readonly Border _labelBadge;
    private readonly TextBlock _modeText = new() { FontSize = 14, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(Accent) };
    private readonly Canvas _canvas = new();
    private Windows.Foundation.Point? _start;
    private Windows.Foundation.Point _current;

    public static async Task<CaptureSelection?> SelectAsync(
        IReadOnlyList<(Bitmap Frozen, Rectangle Monitor)> monitors,
        IReadOnlyList<ScreenCaptureService.CaptureTarget> windows,
        bool stackOnly)
    {
        var coordinator = new SelectionCoordinator { StackOnly = stackOnly };
        foreach (var (frozen, monitor) in monitors)
        {
            using var stream = new MemoryStream();
            frozen.Save(stream, ImageFormat.Png);
            var onMonitor = windows.Where(window => window.Bounds.IntersectsWith(monitor)).ToArray();
            var picker = new CaptureSelectionWindow(coordinator, stream.ToArray(), monitor, onMonitor);
            coordinator.Pickers.Add(picker);
        }
        // Activate the primary/cursor monitor first (monitors[0]).
        if (coordinator.Pickers.Count > 0)
            coordinator.Pickers[0].Activate();
        return await coordinator.Result.Task;
    }

    private CaptureSelectionWindow(SelectionCoordinator coordinator, byte[] png, Rectangle monitor, IReadOnlyList<ScreenCaptureService.CaptureTarget> windows)
    {
        _coordinator = coordinator;
        _pixels = monitor.Size;
        _monitor = monitor;
        _windows = windows;
        _labelBadge = new Border
        {
            Child = _label, Padding = new Thickness(6, 2, 6, 2), CornerRadius = new CornerRadius(4),
            Background = new SolidColorBrush(WinColor.FromArgb(0xC8, 0, 0, 0)), Visibility = Visibility.Collapsed,
        };
        var image = new Microsoft.UI.Xaml.Controls.Image { Stretch = Stretch.Fill };
        _ = LoadAsync(image, png);

        var hintText = new TextBlock
        {
            Text = "Drag an area · Click a window · Tab windows · F full screen · Space switch mode · Esc",
            FontSize = 14, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(Colors.White),
        };
        var hintRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10 };
        hintRow.Children.Add(_modeText);
        hintRow.Children.Add(new TextBlock { Text = "·", FontSize = 14, Foreground = new SolidColorBrush(Colors.White) });
        hintRow.Children.Add(hintText);
        var hint = new Border
        {
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 90, 0, 0),
            Padding = new Thickness(18, 9, 18, 9), CornerRadius = new CornerRadius(20),
            Background = new SolidColorBrush(WinColor.FromArgb(0xC0, 0, 0, 0)),
            Child = hintRow, IsHitTestVisible = false,
        };
        UpdateModeText();

        _canvas.Children.Add(_dim);
        _canvas.Children.Add(_border);
        _canvas.Children.Add(_labelBadge);
        var root = new CrosshairGrid { Background = new SolidColorBrush(Colors.Black) };
        root.Children.Add(image);
        root.Children.Add(_canvas);
        root.Children.Add(hint);
        root.PointerEntered += (_, _) => { Activate(); root.Focus(FocusState.Programmatic); };
        root.PointerPressed += OnPressed;
        root.PointerMoved += OnMoved;
        root.PointerReleased += OnReleased;
        root.KeyDown += OnKeyDown;
        root.Loaded += (_, _) =>
        {
            GetCursorPos(out var cursor);
            HighlightAt(new System.Drawing.Point(cursor.X, cursor.Y));
            if (monitor.Contains(cursor.X, cursor.Y)) root.Focus(FocusState.Programmatic);
        };
        root.SizeChanged += (_, _) => Redraw();
        root.IsTabStop = true;
        Content = root;
        Closed += (_, _) => _coordinator.Complete(null);

        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(this);
        SetWindowDisplayAffinity(hwnd, 0x11 /* WDA_EXCLUDEFROMCAPTURE */);
        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.SetBorderAndTitleBar(false, false);
            presenter.IsResizable = false;
            presenter.IsAlwaysOnTop = true;
        }
        AppWindow.IsShownInSwitchers = false;
        AppWindow.MoveAndResize(new RectInt32(monitor.Left, monitor.Top, monitor.Width, monitor.Height));
        AppWindow.Show(activateWindow: false);

        // macOS parity: keep the overlay visible on top during capture selection so the user can read the transcript.
        var overlay = App.Current?.ActiveOverlayWindow;
        if (overlay is not null && overlay.AppWindow?.IsVisible == true)
        {
            WindowHelper.SetTopmost(overlay, true);
        }
        AppLogger.Core.Info($"Capture picker opened on {monitor}: {windows.Count} windows, stack={coordinator.StackOnly}");
    }

    /// <summary>The cursor is a protected member of UIElement, so the panel sets its own.</summary>
    private sealed class CrosshairGrid : Grid
    {
        public CrosshairGrid() => ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.Cross);
    }

    private static async Task LoadAsync(Microsoft.UI.Xaml.Controls.Image image, byte[] png)
    {
        using var stream = new InMemoryRandomAccessStream();
        await stream.WriteAsync(png.AsBuffer());
        stream.Seek(0);
        var bitmap = new BitmapImage();
        await bitmap.SetSourceAsync(stream);
        image.Source = bitmap;
    }

    // ── Coordinates ───────────────────────────────────────────

    private double Scale => _pixels.Width / Math.Max(1, _canvas.ActualWidth);

    /// <summary>Screen pixels → canvas DIPs.</summary>
    private Windows.Foundation.Rect ToCanvas(Rectangle screen)
    {
        var local = Rectangle.Intersect(screen, _monitor);
        local.Offset(-_monitor.Left, -_monitor.Top);
        double scale = Scale;
        return new Windows.Foundation.Rect(local.X / scale, local.Y / scale, local.Width / scale, local.Height / scale);
    }

    private System.Drawing.Point ToScreen(Windows.Foundation.Point canvas)
    {
        double scale = Scale;
        return new System.Drawing.Point(_monitor.Left + (int)Math.Round(canvas.X * scale), _monitor.Top + (int)Math.Round(canvas.Y * scale));
    }

    // ── Pointer ───────────────────────────────────────────────

    private void OnPressed(object sender, PointerRoutedEventArgs e)
    {
        _start = _current = e.GetCurrentPoint(_canvas).Position;
        ((UIElement)sender).CapturePointer(e.Pointer);
    }

    private void OnMoved(object sender, PointerRoutedEventArgs e)
    {
        _current = e.GetCurrentPoint(_canvas).Position;
        if (_start is null) HighlightAt(ToScreen(_current));
        Redraw();
    }

    private void OnReleased(object sender, PointerRoutedEventArgs e)
    {
        bool shift = (e.KeyModifiers & Windows.System.VirtualKeyModifiers.Shift) != 0;
        if (_start is not { } start) return;
        _current = e.GetCurrentPoint(_canvas).Position;
        _start = null;
        var selection = Selection(start, _current);
        if (selection.Width >= 12 && selection.Height >= 12)
        {
            double scale = Scale;
            var pixels = Rectangle.FromLTRB(
                (int)Math.Round(selection.Left * scale), (int)Math.Round(selection.Top * scale),
                (int)Math.Round(selection.Right * scale), (int)Math.Round(selection.Bottom * scale));
            pixels.Intersect(new Rectangle(System.Drawing.Point.Empty, _pixels));
            if (pixels.Width > 0 && pixels.Height > 0)
                Finish(new CaptureSelection(CaptureSelectionKind.Area, _monitor, pixels, IntPtr.Zero, $"Area {pixels.Width}×{pixels.Height}", _coordinator.StackOnly || shift));
            return;
        }
        // A click on a window captures that window; a click on nothing does nothing.
        if (_highlighted is not null) FinishWithWindow(shift);
        else Redraw();
    }

    // ── Keyboard ──────────────────────────────────────────────

    private void OnKeyDown(object sender, KeyRoutedEventArgs e)
    {
        bool shift = (GetKeyState(0x10 /* VK_SHIFT */) & 0x8000) != 0;
        switch (e.Key)
        {
            case Windows.System.VirtualKey.Escape:
                Finish(null);
                break;
            case Windows.System.VirtualKey.Enter:
                if (_highlighted is not null) FinishWithWindow(shift);
                else FinishWithFullScreen(shift);
                break;
            case Windows.System.VirtualKey.F:
                FinishWithFullScreen(shift);
                break;
            case Windows.System.VirtualKey.Tab:
                Cycle(backwards: shift);
                break;
            case Windows.System.VirtualKey.Space:
                _coordinator.ToggleMode();
                break;
            default:
                return;
        }
        e.Handled = true;
    }

    private void Cycle(bool backwards)
    {
        if (_windows.Count == 0) return;
        int index = _highlighted is null ? -1 : _windows.ToList().FindIndex(window => window.Id == _highlighted.Id);
        index = index < 0 ? (backwards ? _windows.Count - 1 : 0) : (index + (backwards ? -1 : 1) + _windows.Count) % _windows.Count;
        _highlighted = _windows[index];
        Redraw();
    }

    private void HighlightAt(System.Drawing.Point screen)
    {
        // Front to back: the first window containing the point is the one on top.
        _highlighted = _windows.FirstOrDefault(window => window.Bounds.Contains(screen));
        Redraw();
    }

    private void UpdateModeText() => _modeText.Text = _coordinator.StackOnly ? "Add to stack" : "Read now";

    // ── Finish ────────────────────────────────────────────────

    private void FinishWithWindow(bool shift)
    {
        if (_highlighted is not { } window) return;
        var local = Rectangle.Intersect(window.Bounds, _monitor);
        local.Offset(-_monitor.Left, -_monitor.Top);
        Finish(new CaptureSelection(CaptureSelectionKind.Window, _monitor, local, window.Handle, window.PickerLabel, _coordinator.StackOnly || shift));
    }

    private void FinishWithFullScreen(bool shift) =>
        Finish(new CaptureSelection(CaptureSelectionKind.FullScreen, _monitor, new Rectangle(System.Drawing.Point.Empty, _pixels),
            IntPtr.Zero, "Full screen", _coordinator.StackOnly || shift));

    private void Finish(CaptureSelection? selection) => _coordinator.Complete(selection);

    // ── Drawing ───────────────────────────────────────────────

    private static Windows.Foundation.Rect Selection(Windows.Foundation.Point a, Windows.Foundation.Point b) =>
        new(Math.Min(a.X, b.X), Math.Min(a.Y, b.Y), Math.Abs(a.X - b.X), Math.Abs(a.Y - b.Y));

    private void Redraw()
    {
        Windows.Foundation.Rect? hole = null;
        string label = string.Empty;
        if (_start is { } start && Selection(start, _current) is { Width: >= 12.0, Height: >= 12.0 } drag)
        {
            hole = drag;
            label = $"{(int)(drag.Width * Scale)} × {(int)(drag.Height * Scale)}";
        }
        else if (_highlighted is { } window)
        {
            hole = ToCanvas(window.Bounds);
            label = window.PickerLabel;
        }

        if (hole is { } rect)
        {
            Canvas.SetLeft(_border, rect.X); Canvas.SetTop(_border, rect.Y);
            _border.Width = rect.Width; _border.Height = rect.Height;
            _border.Visibility = Visibility.Visible;
            _label.Text = label;
            Canvas.SetLeft(_labelBadge, Math.Max(4, rect.X));
            Canvas.SetTop(_labelBadge, rect.Bottom + 24 < _canvas.ActualHeight ? rect.Bottom + 6 : Math.Max(4, rect.Y - 24));
            _labelBadge.Visibility = Visibility.Visible;
        }
        else
        {
            _border.Visibility = Visibility.Collapsed;
            _labelBadge.Visibility = Visibility.Collapsed;
        }

        // Dim everything except the hole (even-odd fill of the full frame and the hole).
        var group = new GeometryGroup { FillRule = FillRule.EvenOdd };
        group.Children.Add(new RectangleGeometry { Rect = new Windows.Foundation.Rect(0, 0, _canvas.ActualWidth, _canvas.ActualHeight) });
        if (hole is { } cut) group.Children.Add(new RectangleGeometry { Rect = cut });
        _dim.Data = group;
    }

    [StructLayout(LayoutKind.Sequential)] private struct POINT { public int X; public int Y; }
    [DllImport("user32.dll")] private static extern bool GetCursorPos(out POINT point);
    [DllImport("user32.dll")] private static extern short GetKeyState(int virtualKey);
    [DllImport("user32.dll")] private static extern bool SetWindowDisplayAffinity(IntPtr hwnd, uint affinity);
}
