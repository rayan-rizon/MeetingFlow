namespace MeetingFlow.WinUI.Services;

/// <summary>
/// The overlay's reading surface and its text colours, chosen so contrast holds whatever is behind the
/// window. The opacity slider thins the glass, not the reading backing: the backing never drops below
/// <see cref="SurfaceAlphaFloor"/>, which keeps body text at 7:1 and secondary text at 4.5:1 even over
/// the worst backdrop (pure white behind a dark overlay, pure black behind a light one).
/// </summary>
internal static class OverlayReadability
{
    public const string DarkAppearance = "dark";
    public const string SystemAppearance = "system";

    public const double BodyContrast = 7.0;
    public const double SecondaryContrast = 4.5;

    /// <summary>"dark" (the default) or "system"; anything else reads as dark.</summary>
    public static string NormalizeAppearance(string? stored) =>
        string.Equals(stored?.Trim(), SystemAppearance, StringComparison.OrdinalIgnoreCase) ? SystemAppearance : DarkAppearance;

    /// <summary>Whether the overlay paints dark: always with "dark", with the system theme otherwise.</summary>
    public static bool IsDark(string? appearance, bool systemIsDark) =>
        NormalizeAppearance(appearance) == DarkAppearance || systemIsDark;

    // Surface colours (RGB). Dark is charcoal, light is paper.
    public static readonly (byte R, byte G, byte B) DarkSurface = (23, 24, 28);
    public static readonly (byte R, byte G, byte B) LightSurface = (247, 247, 250);

    /// <summary>The surface's alpha at the slider's lowest value. Never lower than this.</summary>
    public const double DarkSurfaceAlphaFloor = 0.84;
    public const double LightSurfaceAlphaFloor = 0.88;
    public const double SurfaceAlphaCeiling = 0.97;

    public static double SurfaceAlphaFloor(bool isDark) => isDark ? DarkSurfaceAlphaFloor : LightSurfaceAlphaFloor;

    /// <summary>The surface alpha for a slider value (0.2 to 1.0): the floor at the low end, near solid at the top.</summary>
    public static double SurfaceAlpha(double sliderOpacity, bool isDark) =>
        SurfaceAlphaFloor(isDark) + (SurfaceAlphaCeiling - SurfaceAlphaFloor(isDark)) * OverlaySurface.Weight(sliderOpacity);

    // Text colours (RGB), explicit per theme: never the primary brush at low Opacity.
    public static readonly (byte R, byte G, byte B) DarkPrimary = (0xF5, 0xF5, 0xF7);
    public static readonly (byte R, byte G, byte B) DarkSecondary = (0xBC, 0xBC, 0xC8);
    public static readonly (byte R, byte G, byte B) DarkTertiary = (0xB0, 0xB0, 0xBC);
    public static readonly (byte R, byte G, byte B) DarkKeycap = (0xC4, 0xC4, 0xCE);
    public static readonly (byte R, byte G, byte B) LightPrimary = (0x11, 0x18, 0x27);
    public static readonly (byte R, byte G, byte B) LightSecondary = (0x3F, 0x49, 0x58);
    public static readonly (byte R, byte G, byte B) LightTertiary = (0x4B, 0x55, 0x63);
    public static readonly (byte R, byte G, byte B) LightKeycap = (0x37, 0x41, 0x51);

    /// <summary>Source-over composite of a colour at <paramref name="alpha"/> on an opaque backdrop channel set.</summary>
    public static (double R, double G, double B) Composite((byte R, byte G, byte B) color, double alpha, (byte R, byte G, byte B) backdrop) =>
        (color.R * alpha + backdrop.R * (1 - alpha),
         color.G * alpha + backdrop.G * (1 - alpha),
         color.B * alpha + backdrop.B * (1 - alpha));

    public static double Luminance((double R, double G, double B) rgb)
    {
        static double Lin(double c)
        {
            var v = c / 255.0;
            return v <= 0.04045 ? v / 12.92 : Math.Pow((v + 0.055) / 1.055, 2.4);
        }
        return 0.2126 * Lin(rgb.R) + 0.7152 * Lin(rgb.G) + 0.0722 * Lin(rgb.B);
    }

    public static double Contrast((double R, double G, double B) a, (double R, double G, double B) b)
    {
        var la = Luminance(a);
        var lb = Luminance(b);
        return (Math.Max(la, lb) + 0.05) / (Math.Min(la, lb) + 0.05);
    }

    /// <summary>
    /// Contrast of opaque text on the reading surface at a slider value, over the worst backdrop for that
    /// appearance (white behind a dark surface, black behind a light one).
    /// </summary>
    public static double WorstCaseContrast((byte R, byte G, byte B) text, double sliderOpacity, bool isDark)
    {
        var surface = isDark ? DarkSurface : LightSurface;
        var backdrop = isDark ? ((byte)255, (byte)255, (byte)255) : ((byte)0, (byte)0, (byte)0);
        var backing = Composite(surface, SurfaceAlpha(sliderOpacity, isDark), backdrop);
        return Contrast(((double)text.R, text.G, text.B), backing);
    }
}
