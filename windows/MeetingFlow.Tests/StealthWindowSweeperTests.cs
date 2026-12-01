using System.Runtime.InteropServices;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

[CollectionDefinition("Stealth native windows", DisableParallelization = true)]
public sealed class StealthNativeWindowCollection { }

[Collection("Stealth native windows")]
public sealed class StealthWindowSweeperTests
{
    [Fact]
    public void HiddenPopupIsExcludedBeforeItsFirstVisibleFrame()
    {
        var popup = CreateHiddenPopup();
        try
        {
            StealthWindowSweeper.SetActive(true);
            StealthWindowSweeper.Sweep();
            Assert.True(GetWindowDisplayAffinity(popup, out var affinity));
            Assert.Equal(0x11u, affinity);
        }
        finally
        {
            StealthWindowSweeper.SetActive(false);
            DestroyWindow(popup);
        }
    }

    [Fact]
    public void DisablingStealthRestoresOnlyWindowsChangedByTheSweep()
    {
        var popup = CreateHiddenPopup();
        var independentlyProtected = CreateHiddenPopup();
        try
        {
            Assert.True(SetWindowDisplayAffinity(independentlyProtected, 0x11));
            StealthWindowSweeper.SetActive(true);
            StealthWindowSweeper.Sweep();
            StealthWindowSweeper.SetActive(false);
            Assert.True(GetWindowDisplayAffinity(popup, out var restored));
            Assert.Equal(0u, restored);
            Assert.True(GetWindowDisplayAffinity(independentlyProtected, out var preserved));
            Assert.Equal(0x11u, preserved);
        }
        finally
        {
            StealthWindowSweeper.SetActive(false);
            DestroyWindow(popup);
            DestroyWindow(independentlyProtected);
        }
    }

    [Fact]
    public void HiddenOverlappedWindowIsSkippedBySweep()
    {
        // Mirrors MediaPlayer SMTC / unactivated overlapped hosts: !IsWindowVisible and not WS_POPUP.
        var overlapped = CreateWindowEx(0x00000100, "STATIC", "Hidden Overlapped Host",
            0x04CF0000, 0, 0, 136, 39, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
        Assert.NotEqual(IntPtr.Zero, overlapped);
        try
        {
            Assert.False(StealthWindowSweeper.ShouldProtectWindow(overlapped));
            StealthWindowSweeper.SetActive(true);
            StealthWindowSweeper.Sweep();
            Assert.True(GetWindowDisplayAffinity(overlapped, out var affinity));
            Assert.Equal(0u, affinity);
        }
        finally
        {
            StealthWindowSweeper.SetActive(false);
            DestroyWindow(overlapped);
        }
    }

    [Fact]
    public void HelperWindowClassesAreExcludedFromSweep()
    {
        Assert.False(StealthWindowSweeper.ShouldProtectWindow(IntPtr.Zero));
        Assert.False(StealthWindowSweeper.ShouldProtectClassName("MediaPlayer SMTC window - {00000000}"));
        Assert.False(StealthWindowSweeper.ShouldProtectClassName("H.NotifyIcon_1234"));
        Assert.False(StealthWindowSweeper.ShouldProtectClassName("IME"));
        Assert.False(StealthWindowSweeper.ShouldProtectClassName("MSCTFIME UI"));
        Assert.True(StealthWindowSweeper.ShouldProtectClassName("Microsoft.UI.Content.PopupWindowSiteBridge"));
        Assert.True(StealthWindowSweeper.ShouldProtectClassName("WinUIDesktopWin32WindowClass"));
    }

    private static IntPtr CreateHiddenPopup()
    {
        // A layered, non-activating tool popup owned by this test process. It is
        // never shown, so the regression cannot expose or interact with user UI.
        var handle = CreateWindowEx(0x08080080, "STATIC", "Meeting Flow stealth regression",
            0x80000000, 0, 0, 120, 80, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
        Assert.NotEqual(IntPtr.Zero, handle);
        Assert.True(SetLayeredWindowAttributes(handle, 0, 255, 2));
        return handle;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr CreateWindowEx(uint extendedStyle, string className, string title, uint style,
        int x, int y, int width, int height, IntPtr parent, IntPtr menu, IntPtr instance, IntPtr parameter);
    [DllImport("user32.dll")] private static extern bool DestroyWindow(IntPtr window);
    [DllImport("user32.dll")] private static extern bool SetLayeredWindowAttributes(IntPtr window, uint key, byte alpha, uint flags);
    [DllImport("user32.dll")] private static extern bool GetWindowDisplayAffinity(IntPtr window, out uint affinity);
    [DllImport("user32.dll")] private static extern bool SetWindowDisplayAffinity(IntPtr window, uint affinity);
}
