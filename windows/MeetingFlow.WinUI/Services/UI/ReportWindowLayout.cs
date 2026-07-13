using System;

namespace MeetingFlow.WinUI.Services;

internal static class ReportWindowLayout
{
    internal const double PreferredHeight = 640;
    internal const double ScreenMargin = 20;

    internal static WindowGeometry ExpandedFrame(
        WindowGeometry current,
        WindowGeometry workArea)
    {
        double maximumWidth = Math.Max(56, workArea.Width - ScreenMargin * 2);
        double targetWidth = Math.Min(current.Width, maximumWidth);
        double maximumHeight = Math.Max(56, workArea.Height - ScreenMargin * 2);
        double targetHeight = Math.Min(
            Math.Max(current.Height, PreferredHeight),
            maximumHeight);
        double maximumX = workArea.Right - ScreenMargin - targetWidth;
        double maximumY = workArea.Bottom - ScreenMargin - targetHeight;
        double targetX = Math.Clamp(
            current.X,
            workArea.X + ScreenMargin,
            Math.Max(workArea.X + ScreenMargin, maximumX));
        double targetY = Math.Clamp(
            current.Y,
            workArea.Y + ScreenMargin,
            Math.Max(workArea.Y + ScreenMargin, maximumY));

        return current with
        {
            X = targetX,
            Y = targetY,
            Width = targetWidth,
            Height = targetHeight
        };
    }

    internal static WindowGeometry Constrain(
        WindowGeometry frame,
        WindowGeometry workArea)
    {
        double width = Math.Min(frame.Width, workArea.Width);
        double height = Math.Min(frame.Height, workArea.Height);
        double x = Math.Clamp(frame.X, workArea.X, workArea.Right - width);
        double y = Math.Clamp(frame.Y, workArea.Y, workArea.Bottom - height);
        return new WindowGeometry(x, y, width, height);
    }
}

internal readonly record struct WindowGeometry(
    double X,
    double Y,
    double Width,
    double Height)
{
    internal double Right => X + Width;
    internal double Bottom => Y + Height;
}
