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
            var handle = new WindowInteropHelper(window).Handle;
            if (handle == IntPtr.Zero)
            {
                return;
            }

            SetWindowDisplayAffinity(handle, enabled ? WdaExcludeFromCapture : WdaNone);
        }
        catch (Exception ex)
        {
            AppLogger.UI.Debug($"Stealth mode unavailable: {ex.Message}");
        }
    }

    [DllImport("user32.dll")]
    private static extern bool SetWindowDisplayAffinity(IntPtr hWnd, uint dwAffinity);
}
