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
        ? Color.FromArgb(0xFF, 0xF5, 0xF5, 0xF7)
        : Color.FromArgb(0xFF, 0x1F, 0x1C, 0x1A);

    public static Color TextSecondary => IsDark
        ? Color.FromArgb(0xFF, 0xA5, 0xA5, 0xB0)
        : Color.FromArgb(0xFF, 0x6F, 0x66, 0x60);

    public static Color GlassBorder => IsDark
        ? Color.FromArgb(0x33, 0xFF, 0xFF, 0xFF)
        : Color.FromArgb(0x26, 0x1F, 0x1C, 0x1A);

    public static Color GlassTint => IsDark
        ? Color.FromArgb(0xF9, 0x0D, 0x0D, 0x11)
        : Color.FromArgb(0xEE, 0xFF, 0xFC, 0xF9);

    public static Color GlassFallback => IsDark
        ? Color.FromArgb(0xF2, 0x13, 0x13, 0x18)
        : Color.FromArgb(0xF2, 0xF7, 0xF5, 0xF2);

    public static Color ShellGradientA => IsDark
        ? Color.FromArgb(0x33, 0x06, 0x0D, 0x16)
        : Color.FromArgb(0x33, 0xF7, 0xF5, 0xF2);

    public static Color ShellGradientB => IsDark
        ? Color.FromArgb(0x33, 0x11, 0x1D, 0x2B)
        : Color.FromArgb(0x33, 0xEE, 0xE7, 0xE2);

    public static Color ShellGradientC => IsDark
        ? Color.FromArgb(0x33, 0x28, 0x33, 0x1D)
        : Color.FromArgb(0x33, 0xE6, 0xD4, 0xC8);

    public static Color NavActiveBg => IsDark
        ? Color.FromArgb(0x33, 0xFF, 0x55, 0x00)
        : Color.FromArgb(0x26, 0xFF, 0x55, 0x00);

    public static Color NavIdleBg => IsDark
        ? Color.FromArgb(0x66, 0x14, 0x1A, 0x24)
        : Color.FromArgb(0x66, 0xEE, 0xE7, 0xE2);

    public static Color NavActiveBorder => IsDark
        ? Color.FromArgb(0xFF, 0xFF, 0x9D, 0x5C)
        : Color.FromArgb(0xFF, 0xC4, 0x3C, 0x00);

    public static Color NavIdleBorder => IsDark
        ? Color.FromArgb(0x55, 0xA0, 0xAB, 0xB8)
        : Color.FromArgb(0x55, 0x8F, 0x83, 0x7A);
}
