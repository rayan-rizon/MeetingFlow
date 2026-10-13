using System;

namespace MeetingFlow.WinUI.Services;

internal static class OverlayMotionPolicy
{
    // Mac OverlayMotion.surface: cubic-bezier(.22, 1, .36, 1).
    // Native AppWindow and content height use the same time-to-progress mapping.
    internal static double SurfaceProgress(double progress)
    {
        double x = Math.Clamp(progress, 0, 1);
        if (x is 0 or 1) return x;
        double low = 0, high = 1;
        for (int i = 0; i < 24; i++)
        {
            double t = (low + high) / 2;
            double curveX = 3 * (1 - t) * (1 - t) * t * .22 + 3 * (1 - t) * t * t * .36 + t * t * t;
            if (curveX < x) low = t; else high = t;
        }
        double parameter = (low + high) / 2;
        return 1 - Math.Pow(1 - parameter, 3);
    }
}
