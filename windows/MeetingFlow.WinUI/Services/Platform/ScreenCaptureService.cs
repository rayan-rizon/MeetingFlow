using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Windows screen/window capture used by the code and screen-insight flows.
/// The target model mirrors macOS ScreenCaptureKit's display/window picker:
/// callers can choose a visible window or a display, while capture remains
/// bounded and encoded as a JPEG before it reaches the proxy.
/// </summary>
public sealed class ScreenCaptureService
{
    public static readonly ScreenCaptureService Shared = new();

    private ScreenCaptureService() { }

    private const int MaxImageDimension = 1280;
    private const long JpegQuality = 60L;
    private const uint Srccopy = 0x00CC0020;
    private const uint CaptureBlt = 0x40000000;
    private const uint PrintWindowRenderFullContent = 0x00000002;
    private static readonly TimeSpan SignatureCacheLifetime = TimeSpan.FromSeconds(90);
    private const int GwlExstyle = -20;
    private const long WsExToolWindow = 0x00000080L;
    private const long WsExAppWindow = 0x00040000L;
    private readonly object _signatureLock = new();
    private byte[]? _lastCaptureSignature;
    private DateTime _lastSignatureAtUtc = DateTime.MinValue;

    public bool LastCaptureWasDuplicate { get; private set; }

    public sealed record CaptureTarget(
        IntPtr Handle,
        string DisplayName,
        string WindowTitle,
        Rectangle Bounds,
        bool IsMonitor)
    {
        public string Id => $"{(IsMonitor ? "monitor" : "window")}:{Handle.ToInt64()}";
        public string PickerLabel => IsMonitor
            ? DisplayName
            : string.IsNullOrWhiteSpace(WindowTitle) ? DisplayName : WindowTitle;
    }

    /// <summary>Returns visible windows and all active displays available to the picker.</summary>
    public IReadOnlyList<CaptureTarget> GetAvailableTargets()
    {
        var targets = new List<CaptureTarget>();
        var currentProcessId = Environment.ProcessId;

        EnumWindows((window, _) =>
        {
            if (!IsWindowVisible(window) || window == IntPtr.Zero)
                return true;

            GetWindowThreadProcessId(window, out var processId);
            if (processId == currentProcessId || IsToolWindow(window))
                return true;

            var title = GetWindowTitle(window);
            if (string.IsNullOrWhiteSpace(title) || !GetWindowRect(window, out var rect))
                return true;

            var bounds = ToRectangle(rect);
            if (bounds.Width < 32 || bounds.Height < 32)
                return true;

            targets.Add(new CaptureTarget(window, title, title, bounds, IsMonitor: false));
            return true;
        }, IntPtr.Zero);

        var monitorNumber = 0;
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero,
            (IntPtr monitor, IntPtr monitorDc, ref RECT rect, IntPtr parameter) =>
        {
            monitorNumber++;
            var bounds = ToRectangle(rect);
            targets.Add(new CaptureTarget(
                monitor,
                $"Display {monitorNumber}",
                string.Empty,
                bounds,
                IsMonitor: true));
            return true;
        }, IntPtr.Zero);

        return targets
            .OrderByDescending(target => target.IsMonitor)
            .ThenBy(target => target.PickerLabel, StringComparer.OrdinalIgnoreCase)
            .ToArray();
    }

    /// <summary>Captures the selected target, or the first display when no target is supplied.</summary>
    public async Task<byte[]?> CaptureScreenAsync(CaptureTarget? target = null)
    {
        try
        {
            LastCaptureWasDuplicate = false;
            return await Task.Run(() =>
            {
                var selected = target ?? GetAvailableTargets().FirstOrDefault(item => item.IsMonitor);
                return selected is null ? CapturePrimaryDisplayFallback() : CaptureTargetImage(selected);
            });
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Screen capture failed", ex);
            return null;
        }
    }

    public static string ToBase64(byte[] bytes) => Convert.ToBase64String(bytes);

    public async Task<string?> CaptureScreenBase64Async(CaptureTarget? target = null)
    {
        var bytes = await CaptureScreenAsync(target);
        return bytes is { Length: > 0 } ? ToBase64(bytes) : null;
    }

    private byte[]? CaptureTargetImage(CaptureTarget target)
    {
        var bounds = target.Bounds;
        if (bounds.Width <= 0 || bounds.Height <= 0)
            return null;

        var screenDc = GetDC(IntPtr.Zero);
        if (screenDc == IntPtr.Zero)
            return null;

        var memoryDc = IntPtr.Zero;
        var bitmap = IntPtr.Zero;
        var previous = IntPtr.Zero;
        try
        {
            memoryDc = CreateCompatibleDC(screenDc);
            bitmap = CreateCompatibleBitmap(screenDc, bounds.Width, bounds.Height);
            if (memoryDc == IntPtr.Zero || bitmap == IntPtr.Zero)
                return null;

            previous = SelectObject(memoryDc, bitmap);
            var captured = target.IsMonitor
                ? BitBlt(memoryDc, 0, 0, bounds.Width, bounds.Height, screenDc,
                    bounds.Left, bounds.Top, Srccopy | CaptureBlt)
                : PrintWindow(target.Handle, memoryDc, PrintWindowRenderFullContent);

            if (!captured)
            {
                captured = BitBlt(memoryDc, 0, 0, bounds.Width, bounds.Height, screenDc,
                    bounds.Left, bounds.Top, Srccopy | CaptureBlt);
            }

            if (!captured)
                return null;

            using var snapshot = Image.FromHbitmap(bitmap);
            var signature = ComputeCaptureSignature(snapshot);
            lock (_signatureLock)
            {
                if (_lastCaptureSignature is not null && HammingDistance(_lastCaptureSignature, signature) <= 4 &&
                    DateTime.UtcNow - _lastSignatureAtUtc < SignatureCacheLifetime)
                {
                    LastCaptureWasDuplicate = true;
                    return null;
                }

                _lastCaptureSignature = signature;
                _lastSignatureAtUtc = DateTime.UtcNow;
            }
            return EncodeDownscaledJpeg(snapshot);
        }
        finally
        {
            if (previous != IntPtr.Zero && memoryDc != IntPtr.Zero)
                SelectObject(memoryDc, previous);
            if (bitmap != IntPtr.Zero)
                DeleteObject(bitmap);
            if (memoryDc != IntPtr.Zero)
                DeleteDC(memoryDc);
            ReleaseDC(IntPtr.Zero, screenDc);
        }
    }

    private byte[]? CapturePrimaryDisplayFallback()
    {
        var width = GetSystemMetrics(SmCxScreen);
        var height = GetSystemMetrics(SmCyScreen);
        if (width <= 0 || height <= 0)
            return null;

        return CaptureTargetImage(new CaptureTarget(
            IntPtr.Zero, "Primary display", string.Empty,
            new Rectangle(0, 0, width, height), IsMonitor: true));
    }

    // 17x16 grayscale grid + 256 horizontal dHash bits, matching the macOS
    // CaptureSignature contract closely enough to suppress unchanged reads
    // without storing image pixels.
    private static byte[] ComputeCaptureSignature(Image source)
    {
        using var grid = new Bitmap(17, 16);
        using (var graphics = Graphics.FromImage(grid))
            graphics.DrawImage(source, 0, 0, grid.Width, grid.Height);

        var bits = new byte[32];
        var bitIndex = 0;
        for (var y = 0; y < 16; y++)
        {
            for (var x = 0; x < 16; x++)
            {
                var left = ToLuma(grid.GetPixel(x, y));
                var right = ToLuma(grid.GetPixel(x + 1, y));
                if (left > right)
                    bits[bitIndex / 8] |= (byte)(1 << (7 - bitIndex % 8));
                bitIndex++;
            }
        }
        return bits;
    }

    private static int ToLuma(Color color) => (299 * color.R + 587 * color.G + 114 * color.B) / 1000;

    private static int HammingDistance(byte[] left, byte[] right)
    {
        var distance = 0;
        for (var index = 0; index < Math.Min(left.Length, right.Length); index++)
        {
            var bits = (byte)(left[index] ^ right[index]);
            while (bits != 0)
            {
                distance += bits & 1;
                bits >>= 1;
            }
        }
        return distance + Math.Abs(left.Length - right.Length) * 8;
    }

    private static byte[] EncodeDownscaledJpeg(Image source)
    {
        var scale = Math.Min(1.0, (double)MaxImageDimension / Math.Max(source.Width, source.Height));
        var targetWidth = Math.Max(1, (int)(source.Width * scale));
        var targetHeight = Math.Max(1, (int)(source.Height * scale));

        using var resized = new Bitmap(targetWidth, targetHeight);
        using (var graphics = Graphics.FromImage(resized))
        {
            graphics.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic;
            graphics.DrawImage(source, 0, 0, targetWidth, targetHeight);
        }

        var jpegCodec = ImageCodecInfo.GetImageEncoders()
            .FirstOrDefault(codec => codec.FormatID == ImageFormat.Jpeg.Guid);
        using var stream = new MemoryStream();
        if (jpegCodec is not null)
        {
            using var encoderParameters = new EncoderParameters(1);
            encoderParameters.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, JpegQuality);
            resized.Save(stream, jpegCodec, encoderParameters);
        }
        else
        {
            resized.Save(stream, ImageFormat.Jpeg);
        }

        return stream.ToArray();
    }

    private static bool IsToolWindow(IntPtr window)
    {
        var style = GetWindowLongPtr(window, GwlExstyle).ToInt64();
        return (style & WsExToolWindow) != 0 && (style & WsExAppWindow) == 0;
    }

    private static string GetWindowTitle(IntPtr window)
    {
        var length = GetWindowTextLength(window);
        if (length <= 0)
            return string.Empty;

        var builder = new StringBuilder(length + 1);
        GetWindowText(window, builder, builder.Capacity);
        return builder.ToString().Trim();
    }

    private static Rectangle ToRectangle(RECT rect) => Rectangle.FromLTRB(
        rect.Left, rect.Top, Math.Max(rect.Left + 1, rect.Right), Math.Max(rect.Top + 1, rect.Bottom));

    private const int SmCxScreen = 0;
    private const int SmCyScreen = 1;

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    private delegate bool EnumWindowsProc(IntPtr window, IntPtr parameter);
    private delegate bool MonitorEnumProc(IntPtr monitor, IntPtr monitorDc, ref RECT rect, IntPtr parameter);

    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc callback, IntPtr parameter);
    [DllImport("user32.dll")] private static extern int GetSystemMetrics(int index);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowTextLength(IntPtr window);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr window, StringBuilder text, int maxCount);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr window, out RECT rect);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] private static extern IntPtr GetWindowLongPtr64(IntPtr window, int index);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] private static extern int GetWindowLong32(IntPtr window, int index);
    [DllImport("user32.dll")] private static extern IntPtr GetDC(IntPtr window);
    [DllImport("user32.dll")] private static extern int ReleaseDC(IntPtr window, IntPtr dc);
    [DllImport("user32.dll")] private static extern bool EnumDisplayMonitors(IntPtr dc, IntPtr clip, MonitorEnumProc callback, IntPtr parameter);
    [DllImport("gdi32.dll")] private static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] private static extern IntPtr CreateCompatibleBitmap(IntPtr dc, int width, int height);
    [DllImport("gdi32.dll")] private static extern IntPtr SelectObject(IntPtr dc, IntPtr objectHandle);
    [DllImport("gdi32.dll")] private static extern bool BitBlt(IntPtr destination, int x, int y, int width, int height, IntPtr source, int sourceX, int sourceY, uint operation);
    [DllImport("gdi32.dll")] private static extern bool DeleteObject(IntPtr objectHandle);
    [DllImport("gdi32.dll")] private static extern bool DeleteDC(IntPtr dc);
    [DllImport("user32.dll")] private static extern bool PrintWindow(IntPtr window, IntPtr dc, uint flags);

    private static IntPtr GetWindowLongPtr(IntPtr window, int index) =>
        IntPtr.Size == 8 ? GetWindowLongPtr64(window, index) : new IntPtr(GetWindowLong32(window, index));
}
