using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using Rectangle = System.Drawing.Rectangle;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// The screenshot stack (macOS AreaCaptureService): captures kept for the next question, or
/// read together as one screen.
///
/// Every capture — area, window or full screen — is picked in the one capture picker
/// (<see cref="CaptureSelectionWindow"/>). One taken in "add to stack" mode (Ctrl+Alt+A, or
/// Space in the picker) lands here instead of being read at once. From the stack the user
/// types a question in the composer, or reads the whole stack as one screen (Ctrl+Alt+Enter or
/// Read as one) — which is how a long problem scrolled in pieces becomes one problem.
///
/// Grabbing pixels is free. Credits, the capture cooldown and the hourly cap apply when the
/// stack is sent (<see cref="CaptureBilling"/>): the old code took the cooldown per grab, so a
/// second quick grab for the same question was refused.
/// </summary>
public sealed class AreaCaptureService
{
    public static readonly AreaCaptureService Shared = new();
    private AreaCaptureService() { }

    /// <summary>Up to four captures go with the next question (macOS maximumAttachments).</summary>
    public const int MaximumAttachments = 4;
    private readonly List<byte[]> _attachments = new();
    public IReadOnlyList<byte[]> Attachments => _attachments;
    public bool CanAddAttachment => _attachments.Count < MaximumAttachments;
    /// <summary>The latest capture, for the tray thumbnail.</summary>
    public byte[]? AttachmentJpeg => _attachments.Count == 0 ? null : _attachments[^1];
    /// <summary>
    /// What the vision request sends: one capture as it is, several stacked top to bottom
    /// on one numbered sheet (macOS combinedBase64), because the route takes one image.
    /// </summary>
    public string? AttachmentBase64 => _attachments.Count switch
    {
        0 => null,
        1 => Convert.ToBase64String(_attachments[0]),
        _ => CombinedBase64(),
    };
    public bool IsSelecting { get; private set; }
    public string? ErrorMessage { get; private set; }

    /// <summary>Raised on the UI thread whenever the attachment, selection state or error changes.</summary>
    public event Action? Changed;

    public void Clear()
    {
        _attachments.Clear();
        ErrorMessage = null;
        Changed?.Invoke();
    }

    /// <summary>Removes one screenshot from the stack by index (macOS AreaCaptureService.remove).</summary>
    public void RemoveAt(int index)
    {
        if (index < 0 || index >= _attachments.Count) return;
        _attachments.RemoveAt(index);
        ErrorMessage = null;
        Changed?.Invoke();
    }

    /// <summary>Shown when a capture is tried with no meeting running.</summary>
    public const string NoMeetingReason = "Start a meeting first. Screenshots work during a meeting.";

    /// <summary>
    /// Captures belong to a meeting: with none running there is nothing to ask about, so nothing
    /// is grabbed. The plan's vision tier is checked before a grab; credits are taken on send.
    /// </summary>
    public static string? BlockReason() =>
        !MeetingFlow.WinUI.ViewModels.ScreenCaptureViewModel.Shared.IsMeetingActive ? NoMeetingReason
        : SubscriptionService.Shared.CanUseVision ? null
        : "Screen capture is not included in this plan.";

    /// <summary>Adds a captured image to the stack. Returns false when the stack is full.</summary>
    public bool Append(System.Drawing.Image image)
    {
        if (IsFull()) return false;
        var jpeg = ScreenCaptureService.EncodeDownscaledJpeg(image);
        if (jpeg.Length == 0)
        {
            Report("That capture could not be prepared. Try again.");
            return false;
        }
        ErrorMessage = null;
        _attachments.Add(jpeg);
        Changed?.Invoke();
        return true;
    }

    /// <summary>Shows a capture failure where the composer shows it.</summary>
    public void Report(string message)
    {
        ErrorMessage = message;
        Changed?.Invoke();
    }

    /// <summary>Marks the picker open or closed, for the composer and the phone.</summary>
    public void SetSelecting(bool selecting)
    {
        IsSelecting = selecting;
        Changed?.Invoke();
    }

    /// <summary>The monitor under the pointer, frozen, and its bounds in screen pixels.</summary>
    internal static (Bitmap Frozen, Rectangle Monitor) FreezeMonitorUnderCursor()
    {
        var monitor = MonitorUnderCursor();
        return (FreezeMonitor(monitor), monitor);
    }

    /// <summary>All connected monitors, frozen, with their bounds in virtual screen pixels (macOS NSScreen.screens parity).</summary>
    internal static List<(Bitmap Frozen, Rectangle Monitor)> FreezeAllMonitors()
    {
        var bounds = new List<Rectangle>();
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (IntPtr hMonitor, IntPtr hdc, ref RECT rect, IntPtr data) =>
        {
            var info = new MONITORINFO { cbSize = Marshal.SizeOf<MONITORINFO>() };
            if (GetMonitorInfo(hMonitor, ref info))
            {
                var r = Rectangle.FromLTRB(info.rcMonitor.Left, info.rcMonitor.Top, info.rcMonitor.Right, info.rcMonitor.Bottom);
                if (r.Width > 0 && r.Height > 0) bounds.Add(r);
            }
            return true;
        }, IntPtr.Zero);

        if (bounds.Count == 0)
            return new List<(Bitmap, Rectangle)> { FreezeMonitorUnderCursor() };

        var cursor = MonitorUnderCursor();
        // Put the cursor monitor first so primary/focused display opens first.
        bounds = bounds.OrderByDescending(b => b == cursor).ToList();
        var frozen = new List<(Bitmap, Rectangle)>(bounds.Count);
        foreach (var b in bounds)
        {
            try { frozen.Add((FreezeMonitor(b), b)); }
            catch (Exception ex) { AppLogger.Core.Warning($"FreezeMonitor failed for {b}: {ex.Message}"); }
        }
        if (frozen.Count == 0) frozen.Add(FreezeMonitorUnderCursor());
        return frozen;
    }

    internal static Bitmap FreezeMonitor(Rectangle monitor)
    {
        var frozen = new Bitmap(monitor.Width, monitor.Height, PixelFormat.Format32bppArgb);
        using var graphics = Graphics.FromImage(frozen);
        graphics.CopyFromScreen(monitor.Left, monitor.Top, 0, 0, monitor.Size);
        return frozen;
    }

    private bool IsFull()
    {
        if (CanAddAttachment) return false;
        ErrorMessage = $"Up to {MaximumAttachments} screenshots per question. Remove them to add more.";
        Changed?.Invoke();
        return true;
    }

    internal string? CombinedBase64()
    {
        try
        {
            var images = _attachments.Select(bytes => new Bitmap(new MemoryStream(bytes))).ToList();
            const int gap = 24;
            int width = Math.Min(1600, images.Max(image => image.Width));
            var sizes = images.Select(image =>
            {
                var scale = Math.Min(1.0, (double)width / image.Width);
                return new System.Drawing.Size((int)(image.Width * scale), (int)(image.Height * scale));
            }).ToList();
            int height = sizes.Sum(size => size.Height) + gap * (images.Count + 1);
            using var sheet = new Bitmap(width + gap * 2, height, PixelFormat.Format24bppRgb);
            using (var graphics = Graphics.FromImage(sheet))
            using (var badge = new SolidBrush(System.Drawing.Color.FromArgb(255, 255, 85, 0)))
            using (var font = new Font("Segoe UI", 12, System.Drawing.FontStyle.Bold))
            {
                graphics.Clear(System.Drawing.Color.FromArgb(31, 31, 31));
                int top = gap;
                for (int i = 0; i < images.Count; i++)
                {
                    graphics.DrawImage(images[i], new Rectangle(gap, top, sizes[i].Width, sizes[i].Height));
                    graphics.FillEllipse(badge, gap + 8, top + 8, 28, 28);
                    var label = (i + 1).ToString();
                    var measured = graphics.MeasureString(label, font);
                    graphics.DrawString(label, font, Brushes.White, gap + 22 - measured.Width / 2, top + 22 - measured.Height / 2);
                    top += sizes[i].Height + gap;
                }
            }
            images.ForEach(image => image.Dispose());
            // The sheet is tall; squeezing it into the single-capture bound
            // made four stacked shots unreadable, so only its width is bounded here.
            var jpeg = ScreenCaptureService.EncodeDownscaledJpeg(sheet, maxDimension: 4096);
            return jpeg.Length == 0 ? null : Convert.ToBase64String(jpeg);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Combining screenshots failed: {ex.Message}");
            return Convert.ToBase64String(_attachments[^1]);
        }
    }

    /// <summary>Ctrl+Alt+A, Add screenshot and the + tile: the capture picker in "add to stack" mode.</summary>
    public void SelectArea()
    {
        if (IsSelecting || IsFull()) return;
        _ = MeetingFlow.WinUI.ViewModels.ScreenCaptureViewModel.Shared.BeginCaptureAsync(stackOnly: true);
    }

    /// <summary>
    /// The phone's Capture button (macOS captureFullScreen): the whole monitor under the
    /// pointer, no dragging. The overlay is excluded from capture, so it is never in the shot.
    /// </summary>
    public void CaptureFullScreen()
    {
        if (IsSelecting || IsFull()) return;
        if (BlockReason() is { } reason)
        {
            ErrorMessage = reason;
            Changed?.Invoke();
            return;
        }
        ErrorMessage = null;
        try
        {
            var monitor = MonitorUnderCursor();
            using var shot = new Bitmap(monitor.Width, monitor.Height, PixelFormat.Format32bppArgb);
            using (var graphics = Graphics.FromImage(shot))
                graphics.CopyFromScreen(monitor.Left, monitor.Top, 0, 0, monitor.Size);
            var jpeg = ScreenCaptureService.EncodeDownscaledJpeg(shot);
            if (jpeg.Length == 0)
            {
                ErrorMessage = "The screen could not be prepared. Try again.";
                return;
            }
            _attachments.Add(jpeg);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Full-screen capture failed", ex);
            ErrorMessage = "Couldn't capture the screen. Try again.";
        }
        finally
        {
            Changed?.Invoke();
        }
    }

    private static Rectangle MonitorUnderCursor()
    {
        GetCursorPos(out var point);
        var monitor = MonitorFromPoint(point, 2 /* MONITOR_DEFAULTTONEAREST */);
        var info = new MONITORINFO { cbSize = Marshal.SizeOf<MONITORINFO>() };
        GetMonitorInfo(monitor, ref info);
        return Rectangle.FromLTRB(info.rcMonitor.Left, info.rcMonitor.Top, info.rcMonitor.Right, info.rcMonitor.Bottom);
    }

    [StructLayout(LayoutKind.Sequential)] private struct POINT { public int X; public int Y; }
    [StructLayout(LayoutKind.Sequential)] private struct RECT { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)]
    private struct MONITORINFO { public int cbSize; public RECT rcMonitor; public RECT rcWork; public uint dwFlags; }

    private delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdcMonitor, ref RECT lprcMonitor, IntPtr dwData);

    [DllImport("user32.dll")] private static extern bool GetCursorPos(out POINT point);
    [DllImport("user32.dll")] private static extern IntPtr MonitorFromPoint(POINT point, uint flags);
    [DllImport("user32.dll")] private static extern bool GetMonitorInfo(IntPtr monitor, ref MONITORINFO info);
    [DllImport("user32.dll")] private static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr lprcClip, MonitorEnumProc lpfnEnum, IntPtr dwData);
}
