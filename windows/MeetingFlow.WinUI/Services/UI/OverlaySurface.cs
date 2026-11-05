using System;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// How much of the desktop shows through the live panel, and how the glass is built from the
/// "Window Opacity" setting. macOS parity: <c>OverlaySurface</c> in <c>LiquidGlassSupport.swift</c>.
/// </summary>
/// <remarks>
/// The setting weighs the material, never the text. At the slider's floor the panel is nearly clear
/// glass: an 8% charcoal tint and NO blur. Blur crossfades in only above 60%, capped at half strength,
/// so even at 100% the panel reads as a calm surface, not frosted glass.
/// </remarks>
internal static class OverlaySurface
{
    public const double Minimum = 0.2;
    public const double Maximum = 1.0;

    /// <summary>0 at the most see-through setting, 1 at solid.</summary>
    public static double Weight(double opacity) =>
        (Math.Clamp(opacity, Minimum, Maximum) - Minimum) / (Maximum - Minimum);

    /// <summary>The blurred layer's strength: none up to 60%, then gentle, capped at 0.5.</summary>
    public static double MaterialOpacity(double opacity) => Math.Min(0.5, Math.Max(0, Weight(opacity) - 0.5));

    /// <summary>The flat surface colour's strength: clearly see-through at the low end, near-solid at the top.</summary>
    public static double SurfaceAlpha(double opacity) => 0.08 + Weight(opacity) * 0.66;

    /// <summary>
    /// The transcript and answer cards' own backing (macOS <c>readingSurfaceAlpha</c>). The slider
    /// changes the card as well as the panel around it: the light-mode floor used to be 0.84, which
    /// made the lowest settings look nearly opaque. Light mode still needs more than dark: dark text on
    /// a light, busy page has less contrast to spare.
    /// </summary>
    // Dark floor 0.58 (was 0.34): at the default setting a chat or slide behind the
    // panel read through the answer word for word (macOS readingSurfaceAlpha).
    public static double ReadingSurfaceAlpha(double opacity, bool isDark) =>
        isDark ? 0.58 + Weight(opacity) * 0.30 : Math.Min(0.92, 0.56 + Weight(opacity) * 0.32);
}
