using System;
using System.Collections.Generic;
using Microsoft.UI.Xaml;
using Microsoft.Win32;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Theme management for WinUI 3.
/// Uses ElementTheme for per-window theming (no resource dictionary swap needed in WinUI 3).
/// Tracks all active windows so theme changes propagate to every open window simultaneously.
/// </summary>
internal static class ThemeManager
{
    private static readonly List<WeakReference<Window>> _windows = new();

    public static void Initialize(Window window)
    {
        _windows.Add(new WeakReference<Window>(window));
        ApplyCurrentTheme();
    }

    /// <summary>Apply theme based on user preference or system setting.</summary>
    public static void ApplyCurrentTheme()
    {
        var theme = ShouldUseLightTheme() ? ElementTheme.Light : ElementTheme.Dark;
        foreach (var wr in _windows.ToList())
        {
            if (wr.TryGetTarget(out var w) && w.Content is FrameworkElement fe)
                fe.RequestedTheme = theme;
            else
                _windows.Remove(wr);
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

    public static bool IsDark => !ShouldUseLightTheme();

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
