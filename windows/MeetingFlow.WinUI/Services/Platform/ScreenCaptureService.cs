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
/// The target model mirrors macOS ScreenCaptureKit's explicit window picker:
/// callers choose a visible window, while capture remains
/// bounded and encoded as a JPEG before it reaches the proxy.
/// </summary>
public sealed class ScreenCaptureService
{
    public static readonly ScreenCaptureService Shared = new();

    private ScreenCaptureService() { }

    // Captures are read for code, error text and small UI labels: at 1280px a
    // high-DPI editor's code drops to ~7px glyphs and the model confuses l/1
    // and O/0. 2048px keeps it legible (same as macOS); the proxy reserves and
    // settles credits on the image's own pixel size. Image tokens follow pixels,
    // not bytes, so quality 80 costs upload time only and keeps thin strokes.
    private const int MaxImageDimension = 2048;
    private const long JpegQuality = 80L;
    private const int GwlExstyle = -20;
    private const long WsExToolWindow = 0x00000080L;
    private const long WsExAppWindow = 0x00040000L;
    public sealed record CaptureTarget(
        IntPtr Handle,
        string DisplayName,
        string WindowTitle,
        Rectangle Bounds,
        bool IsMonitor,
        uint ProcessId = 0)
    {
        public string Id => $"{(IsMonitor ? "monitor" : "window")}:{ProcessId}:{Handle.ToInt64()}";
        public string DetailsLabel => $"{Bounds.Width}×{Bounds.Height} · Only this window";
        public string PickerLabel => IsMonitor
            ? DisplayName
            : string.IsNullOrWhiteSpace(DisplayName) ? WindowTitle : DisplayName;
    }

    /// <summary>Returns eligible external windows; display capture is never implicit.</summary>
    public IReadOnlyList<CaptureTarget> GetAvailableTargets()
    {
        var targets = new List<CaptureTarget>();
        var currentProcessId = Environment.ProcessId;

        EnumWindows((window, _) =>
        {
            if (!IsWindowVisible(window) || IsIconic(window) || window == IntPtr.Zero)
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

            var label = FormatWindowPickerLabel(processId, title);
            targets.Add(new CaptureTarget(window, label, title, bounds, IsMonitor: false, ProcessId: processId));
            return true;
        }, IntPtr.Zero);

        return targets
            .OrderByDescending(target => target.IsMonitor)
            .ThenBy(target => target.PickerLabel, StringComparer.OrdinalIgnoreCase)
            .ToArray();
    }

    /// <summary>
    /// Capturable windows front to back, with their visible bounds, for the capture
    /// picker's hover and Tab order. EnumWindows walks top-level windows in z-order;
    /// cloaked windows (suspended store apps, other virtual desktops) are skipped,
    /// and bounds come from DWM so the invisible resize border is not included.
    /// </summary>
    public IReadOnlyList<CaptureTarget> GetWindowsFrontToBack()
    {
        var targets = new List<CaptureTarget>();
        var currentProcessId = Environment.ProcessId;
        var processNames = new Dictionary<uint, string>();
        EnumWindows((window, _) =>
        {
            if (window == IntPtr.Zero || !IsWindowVisible(window) || IsIconic(window) || IsCloaked(window)) return true;
            GetWindowThreadProcessId(window, out var processId);
            if (processId == currentProcessId || IsToolWindow(window)) return true;
            var title = GetWindowTitle(window);
            if (string.IsNullOrWhiteSpace(title)) return true;
            var bounds = VisibleBounds(window);
            if (bounds.Width < 160 || bounds.Height < 120) return true;
            if (!processNames.TryGetValue(processId, out var procName))
            {
                procName = ResolveProcessDisplayName(processId);
                processNames[processId] = procName;
            }
            var label = FormatWindowPickerLabel(procName, title);
            targets.Add(new CaptureTarget(window, label, title, bounds, IsMonitor: false, ProcessId: processId));
            return true;
        }, IntPtr.Zero);
        return targets;
    }

    private static string FormatWindowPickerLabel(uint processId, string title) =>
        FormatWindowPickerLabel(ResolveProcessDisplayName(processId), title);

    private static string FormatWindowPickerLabel(string appName, string title)
    {
        if (string.IsNullOrWhiteSpace(appName)
            || title.Equals(appName, StringComparison.OrdinalIgnoreCase)
            || title.StartsWith(appName + " — ", StringComparison.OrdinalIgnoreCase)
            || title.EndsWith(" — " + appName, StringComparison.OrdinalIgnoreCase)
            || title.EndsWith(" - " + appName, StringComparison.OrdinalIgnoreCase))
            return title;
        return $"{appName} — {title}";
    }

    private static string ResolveProcessDisplayName(uint processId)
    {
        try
        {
            using var process = System.Diagnostics.Process.GetProcessById((int)processId);
            var raw = process.ProcessName;
            if (string.IsNullOrWhiteSpace(raw) || raw.Equals("ApplicationFrameHost", StringComparison.OrdinalIgnoreCase))
                return string.Empty;
            return char.ToUpperInvariant(raw[0]) + raw[1..];
        }
        catch
        {
            return string.Empty;
        }
    }

    /// <summary>
    /// The window's own pixels, even where another window covers it. Null when the
    /// window closed or Windows Graphics Capture is unavailable.
    /// </summary>
    public async Task<Bitmap?> CaptureWindowBitmapAsync(IntPtr window)
    {
        try
        {
            if (window == IntPtr.Zero || !IsWindowVisible(window)) return null;
            return await Task.Run(() => GraphicsWindowCapture.CaptureAsync(window));
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Window capture failed", ex);
            return null;
        }
    }

    private static Rectangle VisibleBounds(IntPtr window)
    {
        if (DwmGetWindowAttribute(window, 9 /* DWMWA_EXTENDED_FRAME_BOUNDS */, out RECT frame, Marshal.SizeOf<RECT>()) == 0)
            return ToRectangle(frame);
        return GetWindowRect(window, out var rect) ? ToRectangle(rect) : Rectangle.Empty;
    }

    private static bool IsCloaked(IntPtr window) =>
        DwmGetWindowAttribute(window, 14 /* DWMWA_CLOAKED */, out int cloaked, sizeof(int)) == 0 && cloaked != 0;

    [DllImport("dwmapi.dll")] private static extern int DwmGetWindowAttribute(IntPtr hwnd, int attribute, out RECT value, int size);
    [DllImport("dwmapi.dll")] private static extern int DwmGetWindowAttribute(IntPtr hwnd, int attribute, out int value, int size);

    /// <summary>A captured window as the JPEG that is uploaded, plus its fingerprint (null if it could not be reduced).</summary>
    public sealed record ScreenCapturePayload(string Base64Jpeg, CaptureSignature? Signature);

    /// <summary>
    /// Captures and fingerprints the selected window in one pass. The signature is
    /// made from the original image before JPEG encoding, as on macOS. Missing or
    /// stale targets fail closed.
    /// </summary>
    public async Task<ScreenCapturePayload?> CaptureScreenPayloadAsync(CaptureTarget? target = null)
    {
        try
        {
            if (target is null || target.IsMonitor) return null;
            return await Task.Run<ScreenCapturePayload?>(async () =>
            {
                // Refresh bounds and process identity immediately before capture;
                // moving, closing, or replacing the selected window must not
                // change what the user authorized us to read.
                var selected = GetAvailableTargets().FirstOrDefault(item => item.Id == target.Id);
                if (selected is null) return null;
                using var snapshot = await GraphicsWindowCapture.CaptureAsync(selected.Handle);
                if (snapshot is not null)
                {
                    if (!GetAvailableTargets().Any(item => item.Id == selected.Id)) return null;
                    return EncodeCapturedWindow(selected, snapshot);
                }
                return null;
            });
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Screen capture failed", ex);
            return null;
        }
    }

    public static string ToBase64(byte[] bytes) => Convert.ToBase64String(bytes);

    public async Task<string?> CaptureScreenBase64Async(CaptureTarget? target = null) =>
        (await CaptureScreenPayloadAsync(target))?.Base64Jpeg;

    private static ScreenCapturePayload? EncodeCapturedWindow(CaptureTarget target, Image snapshot)
    {
        var signature = CaptureSignature.FromImage(snapshot);
        var jpeg = EncodeDownscaledJpeg(snapshot);
        return jpeg.Length == 0 ? null : new ScreenCapturePayload(ToBase64(jpeg), signature);
    }

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool IsIconic(IntPtr window);

    internal static byte[] EncodeDownscaledJpeg(Image source, int maxDimension = MaxImageDimension)
    {
        var scale = Math.Min(1.0, (double)maxDimension / Math.Max(source.Width, source.Height));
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


    [StructLayout(LayoutKind.Sequential)]
    private struct RECT
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    private delegate bool EnumWindowsProc(IntPtr window, IntPtr parameter);

    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc callback, IntPtr parameter);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowTextLength(IntPtr window);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr window, StringBuilder text, int maxCount);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr window, out RECT rect);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] private static extern IntPtr GetWindowLongPtr64(IntPtr window, int index);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] private static extern int GetWindowLong32(IntPtr window, int index);

    private static IntPtr GetWindowLongPtr(IntPtr window, int index) =>
        IntPtr.Size == 8 ? GetWindowLongPtr64(window, index) : new IntPtr(GetWindowLong32(window, index));
}
