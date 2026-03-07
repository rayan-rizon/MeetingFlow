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

    public static void ApplyCurrentTheme(ResourceDictionary resources)
    {
        EnsureSharedDictionary(resources);
        ReplaceThemeDictionary(resources, IsLightTheme() ? LightDictionaryUri : DarkDictionaryUri);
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

    private static bool IsLightTheme()
    {
        const string personalizeKey = @"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";
        object? value = Registry.CurrentUser.OpenSubKey(personalizeKey)?.GetValue("AppsUseLightTheme");
        return value is int intValue ? intValue > 0 : true;
    }
}
