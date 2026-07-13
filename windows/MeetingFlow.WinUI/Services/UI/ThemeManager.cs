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
        bool useLightTheme = ShouldUseLightTheme();
        SwapPaletteDictionary(useLightTheme);
        var theme = useLightTheme ? ElementTheme.Light : ElementTheme.Dark;
        foreach (var wr in _windows.ToList())
        {
            try
            {
                if (wr.TryGetTarget(out var w) && w.Content is FrameworkElement fe)
                    fe.RequestedTheme = theme;
                else
                    _windows.Remove(wr);
            }
            catch
            {
                // The target window was closed (touching .Content throws "The WinUI Desktop
                // Window object has already been closed"). A lingering closed window here is
                // exactly what broke re-opening Settings — drop it and carry on.
                _windows.Remove(wr);
            }
        }
    }

    private static void SwapPaletteDictionary(bool useLightTheme)
    {
        var dictionaries = Application.Current?.Resources.MergedDictionaries;
        if (dictionaries is null)
        {
            return;
        }

        for (int index = dictionaries.Count - 1; index >= 0; index--)
        {
            string source = dictionaries[index].Source?.OriginalString ?? string.Empty;
            if (source.EndsWith("/Themes/Dark.xaml", StringComparison.OrdinalIgnoreCase) ||
                source.EndsWith("/Themes/Light.xaml", StringComparison.OrdinalIgnoreCase))
            {
                dictionaries.RemoveAt(index);
            }
        }

        dictionaries.Add(new ResourceDictionary
        {
            Source = new Uri(
                useLightTheme
                    ? "ms-appx:///Themes/Light.xaml"
                    : "ms-appx:///Themes/Dark.xaml")
        });
    }

    /// <summary>Stop tracking a window (call when it closes) so its closed COM object is
    /// never touched again by a later ApplyCurrentTheme().</summary>
    public static void Unregister(Window window)
    {
        _windows.RemoveAll(wr => !wr.TryGetTarget(out var w) || ReferenceEquals(w, window));
    }

    /// <summary>Toggle between light and dark theme.</summary>
    public static void ToggleTheme()
    {
        var current = AppPreferences.Shared.Theme;
        var newTheme = current.Equals("light", StringComparison.OrdinalIgnoreCase)
            ? "Dark"
            : current.Equals("dark", StringComparison.OrdinalIgnoreCase)
                ? "Light"
                : IsWindowsLightTheme() ? "Dark" : "Light";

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
        if (pref.Equals("light", StringComparison.OrdinalIgnoreCase))
        {
            return true;
        }
        if (pref.Equals("dark", StringComparison.OrdinalIgnoreCase))
        {
            return false;
        }
        return IsWindowsLightTheme();
    }

    private static bool IsWindowsLightTheme()
    {
        const string personalizeKey = @"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";
        object? value = Registry.CurrentUser.OpenSubKey(personalizeKey)?.GetValue("AppsUseLightTheme");
        return value is int intValue ? intValue > 0 : true;
    }
}
