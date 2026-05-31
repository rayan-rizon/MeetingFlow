using System;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// Tests for WindowStealthManager error handling.
///
/// WinUI 3 <see cref="Microsoft.UI.Xaml.Window"/> instances cannot be constructed off a
/// UI thread, so these tests exercise the HWND-based <c>ApplyAsync</c> overload, which is
/// the same code path used at runtime and is safe to call with a sentinel handle.
///
/// They verify:
/// 1. ApplyAsync with a null/zero HWND returns false instead of throwing.
/// 2. ApplyAsync with an invalid HWND is handled gracefully (no exception).
/// </summary>
public sealed class WindowStealthManagerTests
{
    [Fact]
    public async Task ApplyAsync_ZeroHwnd_ReturnsFalse()
    {
        var result = await WindowStealthManager.ApplyAsync(IntPtr.Zero, enabled: true);
        Assert.False(result);
    }

    [Fact]
    public async Task ApplyAsync_ZeroHwnd_Disable_ReturnsFalse()
    {
        var result = await WindowStealthManager.ApplyAsync(IntPtr.Zero, enabled: false);
        Assert.False(result);
    }

    [Fact]
    public async Task ApplyAsync_InvalidHwnd_DoesNotThrow()
    {
        // A bogus, non-zero handle should be handled internally without throwing.
        var bogus = new IntPtr(0x0BAD_F00D);
        var ex = await Record.ExceptionAsync(() =>
            WindowStealthManager.ApplyAsync(bogus, enabled: true, windowName: "UnitTest"));
        Assert.Null(ex);
    }

    [Fact]
    public async Task ApplyAsync_ReturnsCompletedTask()
    {
        var task = WindowStealthManager.ApplyAsync(IntPtr.Zero, true);
        var completed = await Task.WhenAny(task, Task.Delay(5000));
        Assert.Equal(task, completed);
    }
}
