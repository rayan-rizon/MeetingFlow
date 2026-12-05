using System;
using System.Globalization;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// How much the app zooms its own content on a given display. The standard, on every device and in both the
/// Classic and Refined styles, is native size: overlay sizes are macOS points used 1:1 as Windows DIPs, so
/// the bar is 880 wide and every button the size it is on the Mac, and Windows' own display scaling (125%,
/// 150%) enlarges it the way it enlarges every other app. An automatic 1.25x zoom on 100% displays
/// (2026-12-05) sharpened text but made the bar and its buttons a quarter larger than every other Windows
/// app; the user chose native size (2026-12-06). MF_UI_ZOOM still opts in to a zoom (1.0-1.5).
/// </summary>
public static class UiZoomPolicy
{
    public const double MaxOverride = 1.5;

    /// <summary>The automatic zoom: always 1 (native size). Kept as one place to change if that standard changes.</summary>
    public static double Zoom(double rasterizationScale, int workWidthPx, int workHeightPx) => 1.0;

    /// <summary>An explicit zoom (from the MF_UI_ZOOM environment variable), clamped to 1.0-1.5; null when absent or not a number.</summary>
    public static double? ParseOverride(string? value)
    {
        if (string.IsNullOrWhiteSpace(value)
            || !double.TryParse(value, NumberStyles.Float, CultureInfo.InvariantCulture, out var zoom))
            return null;
        return Math.Clamp(zoom, 1.0, MaxOverride);
    }
}
