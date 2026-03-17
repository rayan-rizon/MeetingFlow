using System;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Interop;

namespace MeetingFlow.Windows.Services;

internal static class WindowStealthManager
{
    private const uint WdaNone = 0x0;
    private const uint WdaExcludeFromCapture = 0x11;
    private const int MaxRetries = 3;
    private const int InitialDelayMs = 50;

    public static void Apply(Window window, bool enabled)
    {
        _ = ApplyAsync(window, enabled);
    }

    /// <summary>
    /// Asynchronously applies stealth mode with retry logic and exponential backoff.
    /// Returns true if successful, false if all retries failed.
    /// </summary>
    public static async Task<bool> ApplyAsync(Window window, bool enabled)
    {
        try
        {
            var helper = new WindowInteropHelper(window);
            var handle = helper.EnsureHandle();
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

    /// <summary>
    /// Attempts to apply stealth mode with exponential backoff retry logic.
    /// </summary>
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
                delayMs *= 2;  // Exponential backoff
            }
        }

        AppLogger.UI.Error($"Stealth mode {action} failed for {windowName} after {MaxRetries} retries. Window may appear in screen captures.");
        return false;
    }

    /// <summary>
    /// Re-applies the current stealth mode preference to every open application window.
    /// Call this whenever the StealthMode preference changes (settings page, popover, etc.).
    /// </summary>
    public static void ApplyToAll()
    {
        bool enabled = AppPreferences.Shared.StealthMode;
        if (Application.Current is null) return;

        foreach (Window window in Application.Current.Windows)
        {
            _ = ApplyAsync(window, enabled);
        }
    }

    /// <summary>
    /// Converts Win32 error codes to human-readable descriptions for logging.
    /// </summary>
    private static string GetWin32ErrorDescription(int errorCode)
    {
        return errorCode switch
        {
            0 => "No error",
            8 => "Insufficient memory or invalid window handle",
            5 => "Access denied",
            87 => "Invalid parameter",
            1400 => "Invalid window handle",
            _ => $"Unknown error {errorCode}"
        };
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool SetWindowDisplayAffinity(IntPtr hWnd, uint dwAffinity);
}
