using System;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;

namespace MeetingFlow.Windows.Services;

internal static class WindowStealthManager
{
    private const uint WdaNone = 0x0;
    private const uint WdaExcludeFromCapture = 0x11;

    public static void Apply(Window window, bool enabled)
    {
        try
        {
            var helper = new WindowInteropHelper(window);
            var handle = helper.EnsureHandle();
            if (handle == IntPtr.Zero)
            {
                AppLogger.UI.Warning("Stealth mode: unable to obtain window handle");
                return;
            }

            bool success = SetWindowDisplayAffinity(handle, enabled ? WdaExcludeFromCapture : WdaNone);
            if (!success)
            {
                int error = Marshal.GetLastWin32Error();
                AppLogger.UI.Warning($"SetWindowDisplayAffinity failed with Win32 error {error} (stealth={enabled})");
            }
        }
        catch (Exception ex)
        {
            AppLogger.UI.Warning($"Stealth mode unavailable: {ex.Message}");
        }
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
            Apply(window, enabled);
        }
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool SetWindowDisplayAffinity(IntPtr hWnd, uint dwAffinity);
}
