using System;
using System.Linq;
using System.Windows;
using Microsoft.Win32;

namespace MeetingFlow.Windows.Services;

internal static class ThemeManager
{
    private static readonly Uri SharedDictionaryUri = new("/MeetingFlow.Windows;component/Themes/Shared.xaml", UriKind.Relative);
    private static readonly Uri LightDictionaryUri = new("/MeetingFlow.Windows;component/Themes/Light.xaml", UriKind.Relative);
    private static readonly Uri DarkDictionaryUri = new("/MeetingFlow.Windows;component/Themes/Dark.xaml", UriKind.Relative);

    /// <summary>Apply theme based on user preference or system setting.</summary>
    public static void ApplyCurrentTheme(ResourceDictionary resources)
    {
        EnsureSharedDictionary(resources);
        ReplaceThemeDictionary(resources, ShouldUseLightTheme() ? LightDictionaryUri : DarkDictionaryUri);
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
        ApplyCurrentTheme(Application.Current.Resources);
    }

    /// <summary>Set theme explicitly to light, dark, or system.</summary>
    public static void SetTheme(string theme)
    {
        AppPreferences.Shared.Theme = theme;
        ApplyCurrentTheme(Application.Current.Resources);
    }

    private static void EnsureSharedDictionary(ResourceDictionary resources)
    {
        if (resources.MergedDictionaries.All(dictionary => dictionary.Source != SharedDictionaryUri))
        {
            resources.MergedDictionaries.Insert(0, new ResourceDictionary { Source = SharedDictionaryUri });
        }
    }

    private static void ReplaceThemeDictionary(ResourceDictionary resources, Uri source)
    {
        for (int i = resources.MergedDictionaries.Count - 1; i >= 0; i--)
        {
            var dictionary = resources.MergedDictionaries[i];
            if (dictionary.Source == LightDictionaryUri || dictionary.Source == DarkDictionaryUri)
            {
                resources.MergedDictionaries.RemoveAt(i);
            }
        }

        resources.MergedDictionaries.Add(new ResourceDictionary { Source = source });
    }

    private static bool ShouldUseLightTheme()
    {
        var pref = AppPreferences.Shared.Theme;
        return pref switch
        {
            "light" => true,
            "dark" => false,
            _ => IsWindowsLightTheme()  // "system" or unknown
        };
    }

    private static bool IsWindowsLightTheme()
    {
        const string personalizeKey = @"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";
        object? value = Registry.CurrentUser.OpenSubKey(personalizeKey)?.GetValue("AppsUseLightTheme");
        return value is int intValue ? intValue > 0 : true;
    }
}
