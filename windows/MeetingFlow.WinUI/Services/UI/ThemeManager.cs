using System;
using System.Collections.Generic;
using System.Linq;
using Microsoft.UI.Dispatching;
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
    // Windows that pin themselves dark whatever the system theme is (the overlay's "dark" appearance).
    private static readonly System.Runtime.CompilerServices.ConditionalWeakTable<Window, Func<bool>> _darkPins = new();

    // Held for the process lifetime: UISettings stops raising events once collected.
    private static Windows.UI.ViewManagement.UISettings? _uiSettings;
    private static DispatcherQueue? _dispatcher;
    private static bool _watchingSystemTheme;

    /// <param name="pinsDark">When it returns true the window is Dark whatever the system theme is.</param>
    public static void Initialize(Window window, Func<bool>? pinsDark = null)
    {
        if (pinsDark is not null) { _darkPins.Remove(window); _darkPins.Add(window, pinsDark); }
        _windows.Add(new WeakReference<Window>(window));
        StartWatchingSystemTheme();
        ApplyCurrentTheme();
    }

    /// <summary>
    /// Follow Windows' light/dark setting for as long as the app is running, not just at launch.
    /// </summary>
    /// <remarks>
    /// The theme used to be read exactly once per window, at construction. Switching Windows
    /// between light and dark left every open window painted for the old appearance until the
    /// app was restarted. macOS repaints immediately because SwiftUI republishes
    /// <c>colorScheme</c>; this is the Windows equivalent.
    ///
    /// <c>ColorValuesChanged</c> arrives on a background thread, so the repaint is marshalled
    /// back to the UI thread before touching any window.
    /// </remarks>
    private static void StartWatchingSystemTheme()
    {
        if (_watchingSystemTheme) return;

        try
        {
            _dispatcher ??= DispatcherQueue.GetForCurrentThread();
            _uiSettings = new Windows.UI.ViewManagement.UISettings();
            _uiSettings.ColorValuesChanged += (_, _) =>
            {
                // Only a "system" preference should react; an explicit Light/Dark choice is the
                // user overriding Windows on purpose.
                if (!IsFollowingSystem) return;
                _dispatcher?.TryEnqueue(() =>
                {
                    try { ApplyCurrentTheme(); } catch { /* a window closed mid-repaint */ }
                });
            };
            _watchingSystemTheme = true;
        }
        catch
        {
            // Without the watcher the app still picks up the theme at launch; it just will not
            // follow a change made while it is running.
        }
    }

    /// <summary>True when the app defers to the Windows setting rather than an explicit choice.</summary>
    public static bool IsFollowingSystem
    {
        get
        {
            var pref = AppPreferences.Shared.Theme;
            return !pref.Equals("light", StringComparison.OrdinalIgnoreCase)
                && !pref.Equals("dark", StringComparison.OrdinalIgnoreCase);
        }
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
                {
                    var pinned = _darkPins.TryGetValue(w, out var pins) && pins();
                    fe.RequestedTheme = pinned ? ElementTheme.Dark : theme;
                    WindowHelper.ApplyBrandIcon(w, pinned || !useLightTheme);
                }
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

    /// <summary>
    /// Whether the overlay paints dark: always with the "dark" appearance (the default), the system theme
    /// with "system". The overlay reads this, the rest of the app reads <see cref="IsDark"/>.
    /// </summary>
    public static bool OverlayIsDark => OverlayReadability.IsDark(AppPreferences.Shared.OverlayAppearance, IsDark);

    /// <summary>What Windows itself is set to, ignoring any app-level override.</summary>
    public static bool IsWindowsDark => !IsWindowsLightTheme();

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
