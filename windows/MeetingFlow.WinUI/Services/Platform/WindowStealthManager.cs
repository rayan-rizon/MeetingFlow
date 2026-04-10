using System;
using System.Runtime.InteropServices;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Controls window display affinity to hide the overlay from screen captures.
/// WinUI 3 version — uses raw HWND from WinUI window.
/// Port of StealthWindowModifier.swift (macOS).
/// </summary>
internal static class WindowStealthManager
{
    private const uint WdaNone = 0x0;
    private const uint WdaExcludeFromCapture = 0x11;
    private const int MaxRetries = 3;
    private const int InitialDelayMs = 50;

    public static void Apply(Microsoft.UI.Xaml.Window window, bool enabled)
    {
        _ = ApplyAsync(window, enabled);
    }

    public static async Task<bool> ApplyAsync(Microsoft.UI.Xaml.Window window, bool enabled)
    {
        try
        {
            var handle = WinRT.Interop.WindowNative.GetWindowHandle(window);
            if (handle == IntPtr.Zero)
            {
                AppLogger.UI.Warning("Stealth mode: unable to obtain window handle");
                return false;
            }

            return await ApplyWithRetryAsync(handle, enabled, window.Title);
        }
        catch (Exception ex)
        {
            AppLogger.UI.Warning($"Stealth mode error: {ex.Message}");
            return false;
        }
    }

    /// <summary>Apply stealth mode directly using an HWND.</summary>
    public static async Task<bool> ApplyAsync(IntPtr hwnd, bool enabled, string windowName = "")
    {
        if (hwnd == IntPtr.Zero) return false;
        return await ApplyWithRetryAsync(hwnd, enabled, windowName);
    }

    private static async Task<bool> ApplyWithRetryAsync(IntPtr handle, bool enabled, string windowName)
    {
        int delayMs = InitialDelayMs;
        uint affinity = enabled ? WdaExcludeFromCapture : WdaNone;
        string action = enabled ? "enabled" : "disabled";

        for (int attempt = 1; attempt <= MaxRetries; attempt++)
        {
            bool success = SetWindowDisplayAffinity(handle, affinity);
            if (success)
            {
                AppLogger.UI.Info($"Stealth mode {action} for {windowName} (attempt {attempt})");
                return true;
            }

            int error = Marshal.GetLastWin32Error();
            string errorDesc = GetWin32ErrorDescription(error);
            AppLogger.UI.Warning($"Stealth mode {action} FAILED for {windowName}. Win32 Error: {error} ({errorDesc}) [attempt {attempt}/{MaxRetries}]");

            if (attempt < MaxRetries)
            {
                await Task.Delay(delayMs);
                delayMs *= 2;
            }
        }

        AppLogger.UI.Error($"Stealth mode {action} failed for {windowName} after {MaxRetries} retries.");
        return false;
    }

    private static string GetWin32ErrorDescription(int errorCode) => errorCode switch
    {
        0 => "No error",
        8 => "Insufficient memory or invalid window handle",
        5 => "Access denied",
        87 => "Invalid parameter",
        1400 => "Invalid window handle",
        _ => $"Unknown error {errorCode}"
    };

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool SetWindowDisplayAffinity(IntPtr hWnd, uint dwAffinity);
}
