using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using WinRT.Interop;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Fades a whole top-level window in or out, background and all. macOS parity: the
/// <c>NSAnimationContext</c> <c>alphaValue</c> fades <c>AppearancePreviewController</c> uses to step
/// Settings out of the way (0.15 s) while a slider is held.
/// </summary>
/// <remarks>
/// Windows has no window-level opacity in WinUI, so this uses a layered window's alpha. A new fade on a
/// window replaces the one still running, so a quick press-release never leaves it half-transparent.
/// </remarks>
internal static class WindowFader
{
    private const int GWL_EXSTYLE = -20;
    private const int WS_EX_LAYERED = 0x00080000;
    private const uint LWA_ALPHA = 0x2;

    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")]
    private static extern int GetWindowLong(IntPtr hWnd, int nIndex);

    [DllImport("user32.dll", EntryPoint = "SetWindowLongW")]
    private static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);

    [DllImport("user32.dll")]
    private static extern bool SetLayeredWindowAttributes(IntPtr hwnd, uint crKey, byte bAlpha, uint dwFlags);

    private static readonly Dictionary<IntPtr, DispatcherQueueTimer> Running = [];

    /// <summary>Sets the window's opacity at once (0 invisible, 255 opaque).</summary>
    public static void SetAlpha(Window window, byte alpha)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        if (hwnd == IntPtr.Zero) return;
        var style = GetWindowLong(hwnd, GWL_EXSTYLE);
        if ((style & WS_EX_LAYERED) == 0) SetWindowLong(hwnd, GWL_EXSTYLE, style | WS_EX_LAYERED);
        SetLayeredWindowAttributes(hwnd, 0, alpha, LWA_ALPHA);
    }

    /// <summary>Eases the window from one opacity to another over <paramref name="milliseconds"/>.</summary>
    public static void Fade(Window window, byte from, byte to, int milliseconds, Action? done = null)
    {
        var hwnd = WindowNative.GetWindowHandle(window);
        if (hwnd == IntPtr.Zero) { done?.Invoke(); return; }
        if (Running.Remove(hwnd, out var previous)) previous.Stop();

        var queue = window.DispatcherQueue;
        if (milliseconds <= 0 || !new Windows.UI.ViewManagement.UISettings().AnimationsEnabled)
        {
            SetAlpha(window, to);
            done?.Invoke();
            return;
        }

        SetAlpha(window, from);
        var timer = queue.CreateTimer();
        timer.Interval = TimeSpan.FromMilliseconds(15);
        timer.IsRepeating = true;
        var started = Environment.TickCount64;
        timer.Tick += (_, _) =>
        {
            var t = Math.Clamp((Environment.TickCount64 - started) / (double)milliseconds, 0, 1);
            var eased = 1 - Math.Pow(1 - t, 3); // strong ease-out, like the rest of the app's motion
            SetAlpha(window, (byte)Math.Round(from + (to - from) * eased));
            if (t < 1) return;
            timer.Stop();
            Running.Remove(hwnd);
            done?.Invoke();
        };
        Running[hwnd] = timer;
        timer.Start();
    }
}
