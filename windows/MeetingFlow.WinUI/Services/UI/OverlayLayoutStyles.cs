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
}
