using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Captures a screenshot of the primary screen for code analysis.
/// Uses Windows Graphics Capture or GDI+ fallback.
/// </summary>
public sealed class ScreenCaptureService
{
    public static readonly ScreenCaptureService Shared = new();

    private ScreenCaptureService() { }

    /// <summary>Capture the primary screen and return the image as a byte array (PNG).</summary>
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

                using var bitmap = System.Drawing.Image.FromHbitmap(hBitmap);
                using var ms = new MemoryStream();
                bitmap.Save(ms, System.Drawing.Imaging.ImageFormat.Png);

                DeleteObject(hBitmap);
                DeleteDC(hdcMem);
                ReleaseDC(IntPtr.Zero, hdcScreen);

                return ms.ToArray();
            });
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Screen capture failed", ex);
            return null;
        }
    }

    /// <summary>Convert PNG bytes to base64 for vision API.</summary>
    public static string ToBase64(byte[] pngBytes) => Convert.ToBase64String(pngBytes);

    /// <summary>Capture the primary screen and return a base64-encoded PNG string.</summary>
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
