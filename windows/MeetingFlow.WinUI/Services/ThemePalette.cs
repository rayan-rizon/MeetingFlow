using Microsoft.UI.Xaml;
using Windows.UI;
using Windows.UI.ViewManagement;

namespace MeetingFlow.WinUI.Services;

internal static class ThemePalette
{
    public static bool IsDark
    {
        get
        {
            if (Application.Current?.RequestedTheme == ApplicationTheme.Light)
            {
                return false;
            }

            try
            {
                var uiSettings = new UISettings();
                var bg = uiSettings.GetColorValue(UIColorType.Background);
                var brightness = (bg.R + bg.G + bg.B) / 3;
                return brightness < 128;
            }
            catch
            {
                return true;
            }
        }
    }

    public static Color TextPrimary => IsDark
        ? Color.FromArgb(0xFF, 0xF4, 0xF7, 0xFA)
        : Color.FromArgb(0xFF, 0x17, 0x21, 0x2D);

    public static Color TextSecondary => IsDark
        ? Color.FromArgb(0xCC, 0xD6, 0xE0, 0xEA)
        : Color.FromArgb(0xCC, 0x4B, 0x59, 0x68);

    public static Color GlassBorder => IsDark
        ? Color.FromArgb(0x33, 0xFF, 0xFF, 0xFF)
        : Color.FromArgb(0x26, 0x17, 0x21, 0x2D);

    public static Color GlassTint => IsDark
        ? Color.FromArgb(0xF9, 0x12, 0x1A, 0x24)
        : Color.FromArgb(0xEE, 0xF8, 0xFA, 0xFD);

    public static Color GlassFallback => IsDark
        ? Color.FromArgb(0xF2, 0x12, 0x1A, 0x24)
        : Color.FromArgb(0xF2, 0xF5, 0xF8, 0xFB);

    public static Color ShellGradientA => IsDark
        ? Color.FromArgb(0x33, 0x06, 0x0D, 0x16)
        : Color.FromArgb(0x33, 0xF3, 0xF7, 0xFC);

    public static Color ShellGradientB => IsDark
        ? Color.FromArgb(0x33, 0x11, 0x1D, 0x2B)
        : Color.FromArgb(0x33, 0xE9, 0xF0, 0xF8);

    public static Color ShellGradientC => IsDark
        ? Color.FromArgb(0x33, 0x28, 0x33, 0x1D)
        : Color.FromArgb(0x33, 0xE6, 0xEF, 0xE8);

    public static Color NavActiveBg => IsDark
        ? Color.FromArgb(0xCC, 0x1F, 0x3C, 0x5B)
        : Color.FromArgb(0xCC, 0xD8, 0xE7, 0xF8);

    public static Color NavIdleBg => IsDark
        ? Color.FromArgb(0x66, 0x14, 0x1A, 0x24)
        : Color.FromArgb(0x66, 0xE6, 0xEC, 0xF2);

    public static Color NavActiveBorder => IsDark
        ? Color.FromArgb(0xFF, 0x89, 0xC3, 0xFF)
        : Color.FromArgb(0xFF, 0x4A, 0x89, 0xD8);

    public static Color NavIdleBorder => IsDark
        ? Color.FromArgb(0x55, 0xA0, 0xAB, 0xB8)
        : Color.FromArgb(0x55, 0x8B, 0x99, 0xA8);
}
