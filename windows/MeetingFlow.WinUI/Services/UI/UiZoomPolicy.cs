using System;
using System.Globalization;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// How much the app zooms its own content on a given display. The overlay's sizes come from macOS points,
/// which a Retina Mac draws with two pixels each; at 100% Windows draws them with one, and 9-11 DIP text,
/// small icons and 1 DIP outlines look pixelated. Measured on a 24" 1080p screen (2026-12-05): the same
/// overlay at 125% scaling looked sharp. So every display is brought up to <see cref="TargetScale"/>
/// pixels per DIP, in steps that keep edges on whole pixels, and never so far that the desktop left
/// for the user's own windows falls below <see cref="MinWorkWidthDip"/> x <see cref="MinWorkHeightDip"/>.
/// </summary>
public static class UiZoomPolicy
{
    /// <summary>Physical pixels per DIP that the app aims for (Windows display scale 125%).</summary>
    public const double TargetScale = 1.25;

    /// <summary>Zoom steps, largest first. 1.25 puts 4 DIP on 5 pixels and 1.125 puts 8 DIP on 9.</summary>
    private static readonly double[] Steps = { 1.25, 1.125, 1.0 };

    /// <summary>The smallest work area, in zoomed DIPs, that a zoom may leave (room for the overlay and other apps).</summary>
    public const double MinWorkWidthDip = 1300;
    public const double MinWorkHeightDip = 700;

    public const double MaxOverride = 1.5;

    /// <param name="rasterizationScale">The display's own scale (1.0 at 100%).</param>
    /// <param name="workWidthPx">Work area width in physical pixels.</param>
    /// <param name="workHeightPx">Work area height in physical pixels.</param>
    public static double Zoom(double rasterizationScale, int workWidthPx, int workHeightPx)
    {
        if (rasterizationScale <= 0 || workWidthPx <= 0 || workHeightPx <= 0) return 1.0;
        foreach (var zoom in Steps)
        {
            if (zoom <= 1.0) return 1.0;
            var effective = rasterizationScale * zoom;
            if (effective > TargetScale + 0.001) continue;
            if (workWidthPx / effective < MinWorkWidthDip || workHeightPx / effective < MinWorkHeightDip) continue;
            return zoom;
        }
        return 1.0;
    }

    /// <summary>An explicit zoom (from the MF_UI_ZOOM environment variable), clamped to 1.0-1.5; null when absent or not a number.</summary>
    public static double? ParseOverride(string? value)
    {
        if (string.IsNullOrWhiteSpace(value)
            || !double.TryParse(value, NumberStyles.Float, CultureInfo.InvariantCulture, out var zoom))
            return null;
        return Math.Clamp(zoom, 1.0, MaxOverride);
    }
}
