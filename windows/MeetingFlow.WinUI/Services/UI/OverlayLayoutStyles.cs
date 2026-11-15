namespace MeetingFlow.WinUI.Services;

/// <summary>The overlay's layout styles (macOS OverlayLayoutStyle). Classic is the default and the
/// fallback for any unknown value.</summary>
public static class OverlayLayoutStyles
{
    public const string Classic = "classic";
    public const string Refined = "refined";

    public static string Normalize(string? value) =>
        string.Equals(value, Refined, System.StringComparison.OrdinalIgnoreCase) ? Refined : Classic;

    public static bool IsRefined(string? value) => Normalize(value) == Refined;

    public static int LogoSize(string? style) => IsRefined(style) ? 14 : 16;
    public static int StatusHeight(string? style) => IsRefined(style) ? 26 : 30;
    public static int SettingsDiameter(string? style, bool live) => IsRefined(style) ? 26 : live ? 28 : 24;
    public static int StopDiameter(string? style) => IsRefined(style) ? 26 : 28;
    public static bool IconOnlyScreen(string? style, bool live) => IsRefined(style) && live;

    /// <summary>Floating pill bar above a separate card applies whenever Refined is active and not minimized (idle and live).</summary>
    public static bool IsFloatingPill(string? style, bool isBarMinimized) =>
        IsRefined(style) && !isBarMinimized;

    /// <summary>Refined removes the standalone Minimize button from the floating pill in both idle and live states.</summary>
    public static bool ShowsMinimizeButton(string? style) => !IsRefined(style);

    /// <summary>Action buttons stretch to fill spare bar width only when the bar is not a self-sizing floating pill.</summary>
    public static bool StretchesBarActions(string? style, bool isBarMinimized) =>
        !IsFloatingPill(style, isBarMinimized);

    /// <summary>Settings glyph: Refined uses the outline gear in both idle and live bars; Classic keeps solid gear idle / "..." live.</summary>
    public static string SettingsGlyph(string? style, bool isLive) =>
        IsRefined(style) ? "\uE713" : (isLive ? "\uE712" : "\uF8B0");
}
