using System;

namespace MeetingFlow.WinUI.Services;

internal static class OverlayMotionPolicy
{
    // The macOS OverlayMotion token scale (Sources/MeetingFlow/UI/Components/OverlayMotion.swift), in one place.
    internal const int MicroMs = 80;        // sequencing beat
    internal const int QuickMs = 150;       // text swap (status line, thinking phrase)
    internal const int FastMs = 280;        // icon swap, card and window resize
    internal const int MediumMs = 350;      // panel close, earlier-answer card settling
    internal const int SlowMs = 400;        // skeleton to content reveal, panel open
    internal const int WordRevealMs = 350;  // how long a newly arrived word takes to resolve
    internal const float SwapDistance = 4f; // travel for an in-place text swap
    internal const float EnterDistance = 8f;// travel for a card entering a list
    internal const double WordRevealFloor = 0.15; // opacity a word starts from
    internal const int PressSpringMs = 200; // SwiftUI .spring(response: 0.2, dampingFraction: 1)
    internal const int HoverSpringMs = 250; // SwiftUI .spring(response: 0.25, dampingFraction: 1)
    internal const double ShimmerPeriodSeconds = 1.8;
    internal const double SkeletonPeriodSeconds = 1.4;
    internal const double SkeletonLineStaggerSeconds = 0.08;
    internal const int ThinkingHoldMs = 1600;

    /// <summary>Cubic ease-out, 1 - (1 - p)^3: how a word resolves (macOS WordRevealRenderer).</summary>
    internal static double WordProgress(double elapsedMs)
    {
        double p = Math.Clamp(elapsedMs / WordRevealMs, 0, 1);
        return 1 - Math.Pow(1 - p, 3);
    }

    /// <summary>Opacity of a word <paramref name="elapsedMs"/> after it arrived: 0.15 up to 1.</summary>
    internal static double WordOpacity(double elapsedMs) => WordRevealFloor + (1 - WordRevealFloor) * WordProgress(elapsedMs);

    /// <summary>Where the shimmer band's left edge sits, in px, for a phase 0..1 (macOS ShimmerText).</summary>
    internal static double ShimmerBandLeft(double phase, double bandWidth, double textWidth) =>
        -bandWidth + (textWidth + bandWidth) * phase;

    /// <summary>Shimmer band width: max(28, 0.35 x text width).</summary>
    internal static double ShimmerBandWidth(double textWidth) => Math.Max(28, textWidth * 0.35);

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
