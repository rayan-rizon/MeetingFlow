using System;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Captures a screenshot of the primary screen for code analysis.
/// Output is a downscaled JPEG (max 1280px, ~60% quality) to match macOS
/// ScreenCaptureService (controls Vision token cost and matches the
/// image/jpeg mime the proxy expects).
/// </summary>
public sealed class ScreenCaptureService
{
    public static readonly ScreenCaptureService Shared = new();

    private ScreenCaptureService() { }

    // macOS parity: cap the longest edge at 1280px and encode JPEG @ ~0.6 quality.
    private const int MaxImageDimension = 1280;
    private const long JpegQuality = 60L;

    /// <summary>Capture the primary screen and return the image as a byte array (downscaled JPEG).</summary>
    public async Task<byte[]?> CaptureScreenAsync()
    {
        try
        {
            return await Task.Run(() =>
            {
                var screenWidth = GetSystemMetrics(SM_CXSCREEN);
                var screenHeight = GetSystemMetrics(SM_CYSCREEN);

                var hdcScreen = GetDC(IntPtr.Zero);
                var hdcMem = CreateCompatibleDC(hdcScreen);
                var hBitmap = CreateCompatibleBitmap(hdcScreen, screenWidth, screenHeight);
                SelectObject(hdcMem, hBitmap);

                BitBlt(hdcMem, 0, 0, screenWidth, screenHeight, hdcScreen, 0, 0, SRCCOPY);

                using var fullBitmap = System.Drawing.Image.FromHbitmap(hBitmap);

                DeleteObject(hBitmap);
                DeleteDC(hdcMem);
                ReleaseDC(IntPtr.Zero, hdcScreen);

                return EncodeDownscaledJpeg(fullBitmap);
            });
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Screen capture failed", ex);
            return null;
        }
    }

    /// <summary>Downscale (preserving aspect ratio) to MaxImageDimension and encode as JPEG.</summary>
    private static byte[] EncodeDownscaledJpeg(System.Drawing.Image source)
    {
        var scale = Math.Min(1.0,
            (double)MaxImageDimension / Math.Max(source.Width, source.Height));
        var targetWidth = Math.Max(1, (int)(source.Width * scale));
        var targetHeight = Math.Max(1, (int)(source.Height * scale));

        using var resized = new System.Drawing.Bitmap(targetWidth, targetHeight);
        using (var g = System.Drawing.Graphics.FromImage(resized))
        {
            g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic;
            g.DrawImage(source, 0, 0, targetWidth, targetHeight);
        }

        var jpegCodec = System.Drawing.Imaging.ImageCodecInfo
            .GetImageEncoders()
            .FirstOrDefault(c => c.FormatID == System.Drawing.Imaging.ImageFormat.Jpeg.Guid);

        using var ms = new MemoryStream();
        if (jpegCodec is not null)
        {
            using var encoderParams = new System.Drawing.Imaging.EncoderParameters(1);
            encoderParams.Param[0] = new System.Drawing.Imaging.EncoderParameter(
                System.Drawing.Imaging.Encoder.Quality, JpegQuality);
            resized.Save(ms, jpegCodec, encoderParams);
        }
        else
        {
            resized.Save(ms, System.Drawing.Imaging.ImageFormat.Jpeg);
        }
        return ms.ToArray();
    }

    /// <summary>Convert image bytes to base64 for the vision API.</summary>
    public static string ToBase64(byte[] bytes) => Convert.ToBase64String(bytes);

    /// <summary>Capture the primary screen and return a base64-encoded JPEG string.</summary>
    public async Task<string?> CaptureScreenBase64Async()
    {
        var bytes = await CaptureScreenAsync();
        return bytes is { Length: > 0 } ? ToBase64(bytes) : null;
    }

    // ── Win32 Interop ──────────────────────────────────────

    private const int SM_CXSCREEN = 0;
    private const int SM_CYSCREEN = 1;
    private const uint SRCCOPY = 0x00CC0020;

    [DllImport("user32.dll")] private static extern int GetSystemMetrics(int nIndex);
    [DllImport("user32.dll")] private static extern IntPtr GetDC(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC);
    [DllImport("gdi32.dll")] private static extern IntPtr CreateCompatibleDC(IntPtr hdc);
    [DllImport("gdi32.dll")] private static extern IntPtr CreateCompatibleBitmap(IntPtr hdc, int nWidth, int nHeight);
    [DllImport("gdi32.dll")] private static extern IntPtr SelectObject(IntPtr hdc, IntPtr hgdiobj);
    [DllImport("gdi32.dll")] private static extern bool BitBlt(IntPtr hdcDest, int nXDest, int nYDest, int nWidth, int nHeight, IntPtr hdcSrc, int nXSrc, int nYSrc, uint dwRop);
    [DllImport("gdi32.dll")] private static extern bool DeleteObject(IntPtr hObject);
    [DllImport("gdi32.dll")] private static extern bool DeleteDC(IntPtr hdc);
}
