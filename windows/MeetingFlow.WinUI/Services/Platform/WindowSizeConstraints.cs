using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.UI.Xaml;

namespace MeetingFlow.WinUI.Services;

/// <summary>Enforces client-area resize bounds at the native sizing boundary.</summary>
internal sealed class WindowSizeConstraints : IDisposable
{
    private const uint GetMinMaxInfo = 0x0024;
    private const uint NonClientDestroy = 0x0082;
    private static readonly UIntPtr SubclassId = new(0x4D465349);
    private readonly SubclassProc _callback;
    private readonly int _minWidth, _minHeight, _maxWidth, _maxHeight;
    private IntPtr _hwnd;

    public WindowSizeConstraints(Window window, int minWidth, int minHeight, int maxWidth, int maxHeight)
    {
        _minWidth = minWidth;
        _minHeight = minHeight;
        _maxWidth = maxWidth;
        _maxHeight = maxHeight;
        _hwnd = WinRT.Interop.WindowNative.GetWindowHandle(window);
        // The native ABI supplies two subclass bookkeeping values that sizing does not use.
        _callback = (hwnd, message, wParam, lParam, _, _) => HandleMessage(hwnd, message, wParam, lParam);
        if (!SetWindowSubclass(_hwnd, _callback, SubclassId, UIntPtr.Zero))
            throw new Win32Exception(Marshal.GetLastWin32Error(), "Could not enforce window size constraints.");
    }

    private IntPtr HandleMessage(IntPtr hwnd, uint message, IntPtr wParam, IntPtr lParam)
    {
        if (message == NonClientDestroy) Dispose();
        var result = DefSubclassProc(hwnd, message, wParam, lParam);
        if (message != GetMinMaxInfo || lParam == IntPtr.Zero) return result;

        // Preserve the system's maximized position; only replace tracking bounds.
        var bounds = Marshal.PtrToStructure<MinMaxInfo>(lParam);
        GetWindowRect(hwnd, out var outer);
        GetClientRect(hwnd, out var client);
        int frameWidth = Math.Max(0, outer.Right - outer.Left - client.Right);
        int frameHeight = Math.Max(0, outer.Bottom - outer.Top - client.Bottom);
        double scale = Math.Max(96, GetDpiForWindow(hwnd)) / 96d;
        bounds.MinTrackSize = new Point((int)Math.Ceiling(_minWidth * scale) + frameWidth,
            (int)Math.Ceiling(_minHeight * scale) + frameHeight);
        bounds.MaxTrackSize = new Point((int)Math.Ceiling(_maxWidth * scale) + frameWidth,
            (int)Math.Ceiling(_maxHeight * scale) + frameHeight);
        Marshal.StructureToPtr(bounds, lParam, false);
        return IntPtr.Zero;
    }

    public void Dispose()
    {
        if (_hwnd == IntPtr.Zero) return;
        RemoveWindowSubclass(_hwnd, _callback, SubclassId);
        _hwnd = IntPtr.Zero;
        GC.KeepAlive(_callback);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Point(int x, int y) { public int X = x; public int Y = y; }

    [StructLayout(LayoutKind.Sequential)]
    private struct Rect { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    private struct MinMaxInfo
    {
        public Point Reserved, MaxSize, MaxPosition, MinTrackSize, MaxTrackSize;
    }

    [UnmanagedFunctionPointer(CallingConvention.Winapi)]
    private delegate IntPtr SubclassProc(IntPtr hwnd, uint message, IntPtr wParam, IntPtr lParam, UIntPtr id, UIntPtr data);

    [DllImport("comctl32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetWindowSubclass(IntPtr hwnd, SubclassProc callback, UIntPtr id, UIntPtr data);

    [DllImport("comctl32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool RemoveWindowSubclass(IntPtr hwnd, SubclassProc callback, UIntPtr id);

    [DllImport("comctl32.dll")]
    private static extern IntPtr DefSubclassProc(IntPtr hwnd, uint message, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern uint GetDpiForWindow(IntPtr hwnd);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetClientRect(IntPtr hwnd, out Rect rect);
}
