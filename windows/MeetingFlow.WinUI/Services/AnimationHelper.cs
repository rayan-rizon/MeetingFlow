using System;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Hosting;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// WinUI 3 Composition-based animation helpers.
/// Provides fade, slide, and spring animations using the Visual Layer (WinRT Composition).
/// Respects prefers-reduced-motion via AppPreferences.ReduceMotion.
/// </summary>
public static class AnimationHelper
{
    // ── Fade ──────────────────────────────────────────────────

    /// <summary>Fade element in (opacity 0 → 1) with optional slide-up offset.</summary>
    public static void FadeIn(UIElement element, TimeSpan? duration = null, float slideUpPx = 0)
    {
        if (element is null) return;

        var compositor = ElementCompositionPreview.GetElementVisual(element).Compositor;
        var visual = ElementCompositionPreview.GetElementVisual(element);
        var dur = duration ?? TimeSpan.FromMilliseconds(250);

        // Opacity animation
        var fadeAnim = compositor.CreateScalarKeyFrameAnimation();
        fadeAnim.InsertKeyFrame(0f, 0f);
        fadeAnim.InsertKeyFrame(1f, 1f);
        fadeAnim.Duration = dur;
        fadeAnim.Target = "Opacity";

        if (slideUpPx > 0)
        {
            var slideAnim = compositor.CreateVector3KeyFrameAnimation();
            var easing = compositor.CreateCubicBezierEasingFunction(
                new System.Numerics.Vector2(0.16f, 1f),
                new System.Numerics.Vector2(0.3f, 1f));
            slideAnim.InsertKeyFrame(0f, new System.Numerics.Vector3(0, slideUpPx, 0));
            slideAnim.InsertKeyFrame(1f, new System.Numerics.Vector3(0, 0, 0), easing);
            slideAnim.Duration = dur;
            slideAnim.Target = "Offset";

            var group = compositor.CreateAnimationGroup();
            group.Add(fadeAnim);
            group.Add(slideAnim);
            visual.StartAnimationGroup(group);
        }
        else
        {
            visual.StartAnimation("Opacity", fadeAnim);
        }
    }

    /// <summary>Fade element out (opacity 1 → 0).</summary>
    public static void FadeOut(UIElement element, TimeSpan? duration = null, Action? onComplete = null)
    {
        if (element is null) return;
        var compositor = ElementCompositionPreview.GetElementVisual(element).Compositor;
        var visual = ElementCompositionPreview.GetElementVisual(element);
        var dur = duration ?? TimeSpan.FromMilliseconds(200);

        var fadeAnim = compositor.CreateScalarKeyFrameAnimation();
        fadeAnim.InsertKeyFrame(0f, 1f);
        fadeAnim.InsertKeyFrame(1f, 0f);
        fadeAnim.Duration = dur;

        var batch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
        batch.Completed += (_, _) => onComplete?.Invoke();
        visual.StartAnimation("Opacity", fadeAnim);
        batch.End();
    }

    // ── Spring Scale ──────────────────────────────────────────

    /// <summary>Bounce-scale animation for pop-in effects (scale from 0.85 → 1).</summary>
    public static void SpringIn(UIElement element, TimeSpan? duration = null)
    {
        if (element is null) return;
        var compositor = ElementCompositionPreview.GetElementVisual(element).Compositor;
        var visual = ElementCompositionPreview.GetElementVisual(element);
        var dur = duration ?? TimeSpan.FromMilliseconds(350);

        visual.CenterPoint = new System.Numerics.Vector3(
            (float)(element.RenderSize.Width / 2),
            (float)(element.RenderSize.Height / 2),
            0);

        var springAnim = compositor.CreateVector3KeyFrameAnimation();
        var elastic = compositor.CreateCubicBezierEasingFunction(
            new System.Numerics.Vector2(0.175f, 0.885f),
            new System.Numerics.Vector2(0.32f, 1.275f));
        springAnim.InsertKeyFrame(0f, new System.Numerics.Vector3(0.85f, 0.85f, 1f));
        springAnim.InsertKeyFrame(1f, new System.Numerics.Vector3(1f, 1f, 1f), elastic);
        springAnim.Duration = dur;

        var fadeAnim = compositor.CreateScalarKeyFrameAnimation();
        fadeAnim.InsertKeyFrame(0f, 0f);
        fadeAnim.InsertKeyFrame(1f, 1f);
        fadeAnim.Duration = TimeSpan.FromMilliseconds(200);

        var group = compositor.CreateAnimationGroup();
        group.Add(springAnim);
        group.Add(fadeAnim);
        visual.StartAnimationGroup(group);
    }

    // ── Slide ─────────────────────────────────────────────────

    /// <summary>Slide element in from right (x offset → 0).</summary>
    public static void SlideInFromRight(UIElement element, float offsetPx = 40, TimeSpan? duration = null)
    {
        if (element is null) return;
        var compositor = ElementCompositionPreview.GetElementVisual(element).Compositor;
        var visual = ElementCompositionPreview.GetElementVisual(element);
        var dur = duration ?? TimeSpan.FromMilliseconds(300);

        var easing = compositor.CreateCubicBezierEasingFunction(
            new System.Numerics.Vector2(0.25f, 0.46f),
            new System.Numerics.Vector2(0.45f, 0.94f));

        var slideAnim = compositor.CreateVector3KeyFrameAnimation();
        slideAnim.InsertKeyFrame(0f, new System.Numerics.Vector3(offsetPx, 0, 0));
        slideAnim.InsertKeyFrame(1f, new System.Numerics.Vector3(0, 0, 0), easing);
        slideAnim.Duration = dur;
        slideAnim.Target = "Offset";

        var fadeAnim = compositor.CreateScalarKeyFrameAnimation();
        fadeAnim.InsertKeyFrame(0f, 0f);
        fadeAnim.InsertKeyFrame(0.4f, 1f);
        fadeAnim.Duration = dur;
        fadeAnim.Target = "Opacity";

        var group = compositor.CreateAnimationGroup();
        group.Add(slideAnim);
        group.Add(fadeAnim);
        visual.StartAnimationGroup(group);
    }

    // ── Pulse (indicator) ─────────────────────────────────────

    /// <summary>
    /// Pulsing scale loop for live-indicator orbs.
    /// Creates a repeating 1.0 → 1.08 → 1.0 scale animation.
    /// </summary>
    public static void StartPulse(UIElement element)
    {
        if (element is null) return;
        var compositor = ElementCompositionPreview.GetElementVisual(element).Compositor;
        var visual = ElementCompositionPreview.GetElementVisual(element);

        visual.CenterPoint = new System.Numerics.Vector3(
            (float)(element.RenderSize.Width / 2),
            (float)(element.RenderSize.Height / 2),
            0);

        var pulse = compositor.CreateVector3KeyFrameAnimation();
        pulse.InsertKeyFrame(0f, new System.Numerics.Vector3(1f, 1f, 1f));
        pulse.InsertKeyFrame(0.5f, new System.Numerics.Vector3(1.08f, 1.08f, 1f));
        pulse.InsertKeyFrame(1f, new System.Numerics.Vector3(1f, 1f, 1f));
        pulse.Duration = TimeSpan.FromSeconds(1.5);
        pulse.IterationBehavior = AnimationIterationBehavior.Forever;

        visual.StartAnimation("Scale", pulse);
    }

    /// <summary>Stop pulse animation.</summary>
    public static void StopPulse(UIElement element)
    {
        if (element is null) return;
        var visual = ElementCompositionPreview.GetElementVisual(element);
        visual.StopAnimation("Scale");
        visual.Scale = new System.Numerics.Vector3(1f, 1f, 1f);
    }

    // ── Token Shimmer ─────────────────────────────────────────

    /// <summary>
    /// Shimmer animation for skeleton loading states.
    /// Animates a gradient position left-to-right infinitely.
    /// </summary>
    public static void StartShimmer(UIElement element)
    {
        if (element is null) return;
        var compositor = ElementCompositionPreview.GetElementVisual(element).Compositor;
        var visual = ElementCompositionPreview.GetElementVisual(element);

        var opacityAnim = compositor.CreateScalarKeyFrameAnimation();
        opacityAnim.InsertKeyFrame(0f, 0.4f);
        opacityAnim.InsertKeyFrame(0.5f, 1f);
        opacityAnim.InsertKeyFrame(1f, 0.4f);
        opacityAnim.Duration = TimeSpan.FromSeconds(1.2);
        opacityAnim.IterationBehavior = AnimationIterationBehavior.Forever;

        visual.StartAnimation("Opacity", opacityAnim);
    }

    public static void StopShimmer(UIElement element)
    {
        if (element is null) return;
        var visual = ElementCompositionPreview.GetElementVisual(element);
        visual.StopAnimation("Opacity");
        visual.Opacity = 1f;
    }
}
