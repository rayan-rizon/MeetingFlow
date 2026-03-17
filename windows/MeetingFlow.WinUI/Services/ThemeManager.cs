using System;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.Win32;
using WinRT.Interop;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Theme management for WinUI 3.
/// Uses ElementTheme for per-window theming (no resource dictionary swap needed in WinUI 3).
/// </summary>
internal static class ThemeManager
{
    private static Window? _mainWindow;

    public static void Initialize(Window mainWindow)
    {
        _mainWindow = mainWindow;
        ApplyCurrentTheme();
    }

    /// <summary>Apply theme based on user preference or system setting.</summary>
    public static void ApplyCurrentTheme()
    {
        if (_mainWindow?.Content is FrameworkElement rootElement)
        {
            rootElement.RequestedTheme = ShouldUseLightTheme()
                ? ElementTheme.Light
                : ElementTheme.Dark;
        }
    }

    /// <summary>Toggle between light and dark theme.</summary>
    public static void ToggleTheme()
    {
        var current = AppPreferences.Shared.Theme;
        var newTheme = current switch
        {
            "light" => "dark",
            "dark" => "light",
            _ => IsWindowsLightTheme() ? "dark" : "light"
        };

        AppPreferences.Shared.Theme = newTheme;
        ApplyCurrentTheme();
    }

    /// <summary>Set theme explicitly to light, dark, or system.</summary>
    public static void SetTheme(string theme)
    {
        AppPreferences.Shared.Theme = theme;
        ApplyCurrentTheme();
    }

    public static ElementTheme CurrentElementTheme =>
        ShouldUseLightTheme() ? ElementTheme.Light : ElementTheme.Dark;

    private static bool ShouldUseLightTheme()
    {
        var pref = AppPreferences.Shared.Theme;
        return pref switch
        {
            "light" => true,
            "dark" => false,
            _ => IsWindowsLightTheme()
        };
    }

    private static bool IsWindowsLightTheme()
    {
        const string personalizeKey = @"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";
        object? value = Registry.CurrentUser.OpenSubKey(personalizeKey)?.GetValue("AppsUseLightTheme");
        return value is int intValue ? intValue > 0 : true;
    }
}
