using System;
using System.Linq;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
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
using Microsoft.UI.Xaml.Shapes;
using Windows.Graphics;
using Windows.Storage.Streams;
using WinColor = Windows.UI.Color;
using Rectangle = System.Drawing.Rectangle;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// "Select area" (macOS AreaCaptureService): drag a rectangle on the screen and attach just
/// that part to a question in the overlay's composer.
///
/// The monitor under the mouse is captured first and shown frozen, full screen; the user drags
/// over the still image and only the selection is kept. Freezing avoids the fragile transparent
/// full-screen windows a live selection would need, and nothing outside the rectangle is sent.
/// The overlay itself is excluded from screen capture by stealth mode, so it is never in the shot.
/// </summary>
public sealed class AreaCaptureService
{
    public static readonly AreaCaptureService Shared = new();
    private AreaCaptureService() { }

    /// <summary>Up to four captures go with the next question (macOS maximumAttachments).</summary>
    public const int MaximumAttachments = 4;
    private readonly List<byte[]> _attachments = new();
    public IReadOnlyList<byte[]> Attachments => _attachments;
    public bool CanAddAttachment => _attachments.Count < MaximumAttachments;
    /// <summary>The latest capture, for the tray thumbnail.</summary>
    public byte[]? AttachmentJpeg => _attachments.Count == 0 ? null : _attachments[^1];
    /// <summary>
    /// What the vision request sends: one capture as it is, several stacked top to bottom
    /// on one numbered sheet (macOS combinedBase64), because the route takes one image.
    /// </summary>
    public string? AttachmentBase64 => _attachments.Count switch
    {
        0 => null,
        1 => Convert.ToBase64String(_attachments[0]),
        _ => CombinedBase64(),
    };
    public bool IsSelecting { get; private set; }
    public string? ErrorMessage { get; private set; }

    /// <summary>Raised on the UI thread whenever the attachment, selection state or error changes.</summary>
    public event Action? Changed;

    public void Clear()
    {
        _attachments.Clear();
        ErrorMessage = null;
        Changed?.Invoke();
    }

    /// <summary>The same gates as window capture: vision tier and credits (the cooldown is taken on capture).</summary>
    public static string? BlockReason()
    {
        var subscription = SubscriptionService.Shared;
        if (!subscription.CanUseVision) return "Screen capture is not included in this plan.";
        if (!subscription.CanStartBillableRequest) return "AI usage limit reached. Please upgrade your plan.";
        return null;
    }

    private bool IsFull()
    {
        if (CanAddAttachment) return false;
        ErrorMessage = $"Up to {MaximumAttachments} screenshots per question. Remove them to add more.";
        Changed?.Invoke();
        return true;
    }

    private string? CombinedBase64()
    {
        try
        {
            var images = _attachments.Select(bytes => new Bitmap(new MemoryStream(bytes))).ToList();
            const int gap = 24;
            int width = Math.Min(1600, images.Max(image => image.Width));
            var sizes = images.Select(image =>
            {
                var scale = Math.Min(1.0, (double)width / image.Width);
                return new System.Drawing.Size((int)(image.Width * scale), (int)(image.Height * scale));
            }).ToList();
            int height = sizes.Sum(size => size.Height) + gap * (images.Count + 1);
            using var sheet = new Bitmap(width + gap * 2, height, PixelFormat.Format24bppRgb);
            using (var graphics = Graphics.FromImage(sheet))
            using (var badge = new SolidBrush(System.Drawing.Color.FromArgb(255, 255, 85, 0)))
            using (var font = new Font("Segoe UI", 12, System.Drawing.FontStyle.Bold))
            {
                graphics.Clear(System.Drawing.Color.FromArgb(31, 31, 31));
                int top = gap;
                for (int i = 0; i < images.Count; i++)
                {
                    graphics.DrawImage(images[i], new Rectangle(gap, top, sizes[i].Width, sizes[i].Height));
                    graphics.FillEllipse(badge, gap + 8, top + 8, 28, 28);
                    var label = (i + 1).ToString();
                    var measured = graphics.MeasureString(label, font);
                    graphics.DrawString(label, font, Brushes.White, gap + 22 - measured.Width / 2, top + 22 - measured.Height / 2);
                    top += sizes[i].Height + gap;
                }
            }
            images.ForEach(image => image.Dispose());
            var jpeg = ScreenCaptureService.EncodeDownscaledJpeg(sheet);
            return jpeg.Length == 0 ? null : Convert.ToBase64String(jpeg);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Combining screenshots failed: {ex.Message}");
            return Convert.ToBase64String(_attachments[^1]);
        }
    }

    public async void SelectArea()
    {
        if (IsSelecting || IsFull()) return;
        if (BlockReason() is { } reason)
        {
            ErrorMessage = reason;
            Changed?.Invoke();
            return;
        }
        IsSelecting = true;
        ErrorMessage = null;
        Changed?.Invoke();
        try
        {
            var monitor = MonitorUnderCursor();
            using var frozen = new Bitmap(monitor.Width, monitor.Height, PixelFormat.Format32bppArgb);
            using (var graphics = Graphics.FromImage(frozen))
                graphics.CopyFromScreen(monitor.Left, monitor.Top, 0, 0, monitor.Size);

            var selection = await AreaSelectionWindow.SelectAsync(frozen, monitor);
            if (selection is not { } rect) return;
            if (!SubscriptionService.Shared.TryBeginScreenCapture())
            {
                ErrorMessage = "Screen capture is cooling down or its hourly limit was reached. Try again later.";
                return;
            }
            using var crop = frozen.Clone(rect, frozen.PixelFormat);
            var jpeg = ScreenCaptureService.EncodeDownscaledJpeg(crop);
            if (jpeg.Length == 0)
            {
                ErrorMessage = "That area could not be prepared. Try again.";
                return;
            }
            _attachments.Add(jpeg);
            AppLogger.Core.Info($"Area captured: {rect.Width}×{rect.Height}");
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Area capture failed", ex);
            ErrorMessage = "Couldn't capture that area. Try again.";
        }
        finally
        {
            IsSelecting = false;
            Changed?.Invoke();
        }
    }

    /// <summary>
    /// The phone's Capture button (macOS captureFullScreen): the whole monitor under the
    /// pointer, no dragging. The overlay is excluded from capture, so it is never in the shot.
    /// </summary>
    public void CaptureFullScreen()
    {
        if (IsSelecting || IsFull()) return;
        if (BlockReason() is { } reason)
        {
            ErrorMessage = reason;
            Changed?.Invoke();
            return;
        }
        if (!SubscriptionService.Shared.TryBeginScreenCapture())
        {
            ErrorMessage = "Screen capture is cooling down or its hourly limit was reached. Try again later.";
            Changed?.Invoke();
            return;
        }
        ErrorMessage = null;
        try
        {
            var monitor = MonitorUnderCursor();
            using var shot = new Bitmap(monitor.Width, monitor.Height, PixelFormat.Format32bppArgb);
            using (var graphics = Graphics.FromImage(shot))
                graphics.CopyFromScreen(monitor.Left, monitor.Top, 0, 0, monitor.Size);
            var jpeg = ScreenCaptureService.EncodeDownscaledJpeg(shot);
            if (jpeg.Length == 0)
            {
                ErrorMessage = "The screen could not be prepared. Try again.";
                return;
            }
            _attachments.Add(jpeg);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Full-screen capture failed", ex);
            ErrorMessage = "Couldn't capture the screen. Try again.";
        }
        finally
        {
            Changed?.Invoke();
        }
    }

    private static Rectangle MonitorUnderCursor()
    {
        GetCursorPos(out var point);
        var monitor = MonitorFromPoint(point, 2 /* MONITOR_DEFAULTTONEAREST */);
        var info = new MONITORINFO { cbSize = Marshal.SizeOf<MONITORINFO>() };
        GetMonitorInfo(monitor, ref info);
        return Rectangle.FromLTRB(info.rcMonitor.Left, info.rcMonitor.Top, info.rcMonitor.Right, info.rcMonitor.Bottom);
    }

    [StructLayout(LayoutKind.Sequential)] private struct POINT { public int X; public int Y; }
    [StructLayout(LayoutKind.Sequential)] private struct RECT { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)]
    private struct MONITORINFO { public int cbSize; public RECT rcMonitor; public RECT rcWork; public uint dwFlags; }

    [DllImport("user32.dll")] private static extern bool GetCursorPos(out POINT point);
    [DllImport("user32.dll")] private static extern IntPtr MonitorFromPoint(POINT point, uint flags);
    [DllImport("user32.dll")] private static extern bool GetMonitorInfo(IntPtr monitor, ref MONITORINFO info);
}

/// <summary>
/// The frozen monitor, dimmed, full screen. Drag to select; Escape or a click without a
/// drag cancels. Excluded from screen capture, so people in the meeting never see it.
/// </summary>
internal sealed class AreaSelectionWindow : Window
{
    private readonly TaskCompletionSource<Rectangle?> _result = new();
    private readonly System.Drawing.Size _pixels;
    private readonly Microsoft.UI.Xaml.Shapes.Path _dim = new() { Fill = new SolidColorBrush(WinColor.FromArgb(0x60, 0, 0, 0)) };
    private readonly Microsoft.UI.Xaml.Shapes.Rectangle _border = new()
    {
        Stroke = new SolidColorBrush(WinColor.FromArgb(0xFF, 0xFF, 0x55, 0x00)), StrokeThickness = 1.5, Visibility = Visibility.Collapsed,
    };
    private readonly TextBlock _size = new() { FontSize = 11, Foreground = new SolidColorBrush(Colors.White) };
    private readonly Border _sizeBadge;
    private readonly Canvas _canvas = new();
    private Windows.Foundation.Point? _start;
    private Windows.Foundation.Point _current;

    public static async Task<Rectangle?> SelectAsync(Bitmap frozen, Rectangle monitor)
    {
        using var stream = new MemoryStream();
        frozen.Save(stream, ImageFormat.Png);
        var window = new AreaSelectionWindow(stream.ToArray(), monitor);
        return await window._result.Task;
    }

    private AreaSelectionWindow(byte[] png, Rectangle monitor)
    {
        _pixels = monitor.Size;
        _sizeBadge = new Border
        {
            Child = _size, Padding = new Thickness(6, 2, 6, 2), CornerRadius = new CornerRadius(4),
            Background = new SolidColorBrush(WinColor.FromArgb(0xC0, 0, 0, 0)), Visibility = Visibility.Collapsed,
        };
        var image = new Microsoft.UI.Xaml.Controls.Image { Stretch = Stretch.Fill };
        _ = LoadAsync(image, png);
        var hint = new Border
        {
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 90, 0, 0),
            Padding = new Thickness(18, 9, 18, 9), CornerRadius = new CornerRadius(20),
            Background = new SolidColorBrush(WinColor.FromArgb(0xB3, 0, 0, 0)),
            Child = new TextBlock { Text = "Drag to select the area to ask about  ·  Esc to cancel", FontSize = 15, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(Colors.White) },
            IsHitTestVisible = false,
        };
        _canvas.Children.Add(_dim);
        _canvas.Children.Add(_border);
        _canvas.Children.Add(_sizeBadge);
        var root = new CrosshairGrid { Background = new SolidColorBrush(Colors.Black) };
        root.Children.Add(image);
        root.Children.Add(_canvas);
        root.Children.Add(hint);
        root.PointerPressed += OnPressed;
        root.PointerMoved += OnMoved;
        root.PointerReleased += OnReleased;
        root.KeyDown += (_, e) => { if (e.Key == Windows.System.VirtualKey.Escape) Finish(null); };
        root.Loaded += (_, _) => { UpdateDim(); root.Focus(FocusState.Programmatic); };
        root.SizeChanged += (_, _) => UpdateDim();
        root.IsTabStop = true;
        Content = root;
        Closed += (_, _) => _result.TrySetResult(null);

        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(this);
        SetWindowDisplayAffinity(hwnd, 0x11 /* WDA_EXCLUDEFROMCAPTURE */);
        AppWindow.Move(new PointInt32(monitor.Left, monitor.Top));
        AppWindow.SetPresenter(AppWindowPresenterKind.FullScreen);
        AppWindow.IsShownInSwitchers = false;
        Activate();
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

    private void OnPressed(object sender, PointerRoutedEventArgs e)
    {
        _start = _current = e.GetCurrentPoint(_canvas).Position;
        ((UIElement)sender).CapturePointer(e.Pointer);
        Update();
    }

    private void OnMoved(object sender, PointerRoutedEventArgs e)
    {
        if (_start is null) return;
        _current = e.GetCurrentPoint(_canvas).Position;
        Update();
    }

    private void OnReleased(object sender, PointerRoutedEventArgs e)
    {
        if (_start is not { } start) return;
        _current = e.GetCurrentPoint(_canvas).Position;
        var selection = Selection(start, _current);
        // A click without a real drag is a cancel, not a 1×1 screenshot.
        if (selection.Width < 12 || selection.Height < 12) { Finish(null); return; }
        double scaleX = _pixels.Width / Math.Max(1, _canvas.ActualWidth);
        double scaleY = _pixels.Height / Math.Max(1, _canvas.ActualHeight);
        var pixels = Rectangle.FromLTRB(
            (int)Math.Round(selection.Left * scaleX), (int)Math.Round(selection.Top * scaleY),
            (int)Math.Round(selection.Right * scaleX), (int)Math.Round(selection.Bottom * scaleY));
        pixels.Intersect(new Rectangle(System.Drawing.Point.Empty, _pixels));
        Finish(pixels.Width > 0 && pixels.Height > 0 ? pixels : null);
    }

    private static Windows.Foundation.Rect Selection(Windows.Foundation.Point a, Windows.Foundation.Point b) =>
        new(Math.Min(a.X, b.X), Math.Min(a.Y, b.Y), Math.Abs(a.X - b.X), Math.Abs(a.Y - b.Y));

    private void Update()
    {
        if (_start is not { } start) return;
        var rect = Selection(start, _current);
        Canvas.SetLeft(_border, rect.X); Canvas.SetTop(_border, rect.Y);
        _border.Width = rect.Width; _border.Height = rect.Height;
        _border.Visibility = Visibility.Visible;
        double scale = _pixels.Width / Math.Max(1, _canvas.ActualWidth);
        _size.Text = $"{(int)(rect.Width * scale)} × {(int)(rect.Height * scale)}";
        Canvas.SetLeft(_sizeBadge, rect.X);
        Canvas.SetTop(_sizeBadge, rect.Bottom + 6);
        _sizeBadge.Visibility = Visibility.Visible;
        UpdateDim(rect);
    }

    /// <summary>Dim everything except the selection (even-odd fill of the full frame and the hole).</summary>
    private void UpdateDim(Windows.Foundation.Rect? hole = null)
    {
        var group = new GeometryGroup { FillRule = FillRule.EvenOdd };
        group.Children.Add(new RectangleGeometry { Rect = new Windows.Foundation.Rect(0, 0, _canvas.ActualWidth, _canvas.ActualHeight) });
        if (hole is { } rect) group.Children.Add(new RectangleGeometry { Rect = rect });
        _dim.Data = group;
    }

    private void Finish(Rectangle? selection)
    {
        if (!_result.TrySetResult(selection)) return;
        Close();
    }

    [DllImport("user32.dll")] private static extern bool SetWindowDisplayAffinity(IntPtr hwnd, uint affinity);
}
