using System;
using System.Diagnostics;
using Microsoft.Win32;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Registers the meetingflow:// URL scheme with Windows so OAuth callbacks
/// from the browser can launch the app. macOS handles this automatically via
/// CFBundleURLSchemes in Info.plist; on Windows we must write to HKEY_CURRENT_USER.
/// </summary>
public static class UrlSchemeRegistrar
{
    private const string Scheme = "meetingflow";
    internal const string OpenAppUri = "meetingflow://open/";

    internal static bool IsOpenAppActivation(Uri? uri) =>
        uri is { IsAbsoluteUri: true } && uri.AbsoluteUri == OpenAppUri;

    /// <summary>
    /// Register the meetingflow:// URL scheme for the current user.
    /// Safe to call on every startup — it's a no-op if already registered with the same exe path.
    /// </summary>
    public static void RegisterIfNeeded()
    {
        try
        {
            var exePath = Process.GetCurrentProcess().MainModule?.FileName;
            if (string.IsNullOrEmpty(exePath)) return;

            // Check if already registered with the correct exe path.
            using var existing = Registry.CurrentUser.OpenSubKey(
                $@"Software\Classes\{Scheme}\shell\open\command", writable: false);
            if (existing?.GetValue("") is string current)
            {
                var expected = $"\"{exePath}\" \"%1\"";
                if (string.Equals(current, expected, StringComparison.OrdinalIgnoreCase))
                    return;
            }

            // Write registry keys under HKEY_CURRENT_USER (no admin required).
            using var schemeKey = Registry.CurrentUser.CreateSubKey($@"Software\Classes\{Scheme}");
            schemeKey?.SetValue("", "URL:Meeting Flow Protocol");
            schemeKey?.SetValue("URL Protocol", "");

            using var iconKey = Registry.CurrentUser.CreateSubKey($@"Software\Classes\{Scheme}\DefaultIcon");
            iconKey?.SetValue("", $"\"{exePath}\",0");

            using var commandKey = Registry.CurrentUser.CreateSubKey(
                $@"Software\Classes\{Scheme}\shell\open\command");
            commandKey?.SetValue("", $"\"{exePath}\" \"%1\"");

            AppLogger.Core.Info($"Registered URL scheme {Scheme}:// → {exePath}");
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Failed to register {Scheme}:// URL scheme: {ex.Message}");
        }
    }
}
