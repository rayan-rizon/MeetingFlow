using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Interop;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Captures the primary screen and returns a base64-encoded JPEG.
/// Windows equivalent of ScreenCaptureService.swift (macOS).
///
/// Note: Stealth mode protection is handled at the window level via WindowStealthManager.Apply()
/// using SetWindowDisplayAffinity(). The stealth mode setting is applied to all application
/// windows and causes them to be excluded from screen captures automatically.
/// </summary>
public sealed class ScreenCaptureService
{
    // ── Singleton ──────────────────────────────────────────────
    public static readonly ScreenCaptureService Shared = new();
    private ScreenCaptureService() { }

    // ── Constants ──────────────────────────────────────────────
    private const int MaxDimension = 1280;
    private const long JpegQuality = 60L; // matches macOS (0.6)

    // ── Public API ─────────────────────────────────────────────

    /// <summary>
    /// Captures the primary screen and returns a base64-encoded JPEG string.
    /// Returns null if capture fails.
    /// </summary>
    public async Task<string?> CaptureScreenBase64Async()
    {
        if (!SubscriptionService.Shared.CanStartBillableRequest || SubscriptionService.Shared.IsFreePlan)
        {
            return null;
        }

        try
        {
            return await Task.Run(() => CaptureAndEncode());
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error($"ScreenCaptureService: capture failed: {ex.Message}");
            return null;
        }
    }

    // ── Private Helpers ────────────────────────────────────────

    private static string? CaptureAndEncode()
    {
        // Get the virtual screen bounds (all monitors)
        var bounds = new System.Drawing.Rectangle(
            (int)SystemParameters.VirtualScreenLeft,
            (int)SystemParameters.VirtualScreenTop,
            (int)SystemParameters.VirtualScreenWidth,
            (int)SystemParameters.VirtualScreenHeight);

        // Fall back to primary screen if virtual dimensions are invalid
        if (bounds.Width <= 0 || bounds.Height <= 0)
        {
            bounds = Screen.PrimaryScreen?.Bounds ?? new System.Drawing.Rectangle(0, 0, 1920, 1080);
        }

        using var bmp = new Bitmap(bounds.Width, bounds.Height, PixelFormat.Format32bppArgb);
        using (var g = Graphics.FromImage(bmp))
        {
            g.CopyFromScreen(bounds.Location, System.Drawing.Point.Empty, bounds.Size);
        }

        // Resize if needed (preserve aspect ratio, max MaxDimension on longest side)
        using var resized = ResizeIfNeeded(bmp);

        // Encode as JPEG with controlled quality
        using var ms = new MemoryStream();
        var encoderParams = new EncoderParameters(1);
        encoderParams.Param[0] = new EncoderParameter(Encoder.Quality, JpegQuality);

        var jpegCodec = GetJpegCodec();
        if (jpegCodec is null)
        {
            resized.Save(ms, ImageFormat.Jpeg);
        }
        else
        {
            resized.Save(ms, jpegCodec, encoderParams);
        }

        return Convert.ToBase64String(ms.ToArray());
    }

    private static Bitmap ResizeIfNeeded(Bitmap source)
    {
        int w = source.Width, h = source.Height;
        if (w <= MaxDimension && h <= MaxDimension)
        {
            return new Bitmap(source);
        }

        double scale = w > h
            ? MaxDimension / (double)w
            : MaxDimension / (double)h;

        int newW = Math.Max(1, (int)(w * scale));
        int newH = Math.Max(1, (int)(h * scale));

        var resized = new Bitmap(newW, newH, PixelFormat.Format32bppArgb);
        using var g = Graphics.FromImage(resized);
        g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic;
        g.DrawImage(source, 0, 0, newW, newH);
        return resized;
    }

    private static ImageCodecInfo? GetJpegCodec()
    {
        foreach (var codec in ImageCodecInfo.GetImageEncoders())
        {
            if (codec.MimeType == "image/jpeg")
            {
                return codec;
            }
        }

        return null;
    }
}

// Minimal Screen helper (avoids WinForms dependency for primary screen bounds)
file static class Screen
{
    internal sealed class ScreenInfo { public System.Drawing.Rectangle Bounds { get; init; } }

    public static ScreenInfo PrimaryScreen
    {
        get
        {
            int w = (int)SystemParameters.PrimaryScreenWidth;
            int h = (int)SystemParameters.PrimaryScreenHeight;
            return new ScreenInfo { Bounds = new System.Drawing.Rectangle(0, 0, w, h) };
        }
    }
}
