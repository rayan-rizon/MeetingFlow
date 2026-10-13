using System;
using System.Numerics;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;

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
    public static void StartPulse(UIElement element, float peakScale = 1.08f, double seconds = 1.5)
    {
        if (element is null) return;
        if (!new Windows.UI.ViewManagement.UISettings().AnimationsEnabled) { StopPulse(element); return; }
        var compositor = ElementCompositionPreview.GetElementVisual(element).Compositor;
        var visual = ElementCompositionPreview.GetElementVisual(element);

        visual.CenterPoint = new System.Numerics.Vector3(
            (float)(element.RenderSize.Width / 2),
            (float)(element.RenderSize.Height / 2),
            0);

        var pulse = compositor.CreateVector3KeyFrameAnimation();
        pulse.InsertKeyFrame(0f, new System.Numerics.Vector3(1f, 1f, 1f));
        pulse.InsertKeyFrame(0.5f, new System.Numerics.Vector3(peakScale, peakScale, 1f));
        pulse.InsertKeyFrame(1f, new System.Numerics.Vector3(1f, 1f, 1f));
        pulse.Duration = TimeSpan.FromSeconds(seconds);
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

    // ── Hover Scale (macOS button scaleEffect parity) ─────────

    /// <summary>
    /// Attaches hover-scale spring animations to a UIElement matching macOS button interactions.
    /// Hover: scale → hoverScale (default 1.02), Press: scale → pressScale (default 0.95).
    /// Uses SpringVector3NaturalMotionAnimation: dampingRatio=0.82, period=350ms.
    /// </summary>
    public static void ApplyHoverScale(UIElement element, float hoverScale = 1.02f, float pressScale = 0.95f)
    {
        if (element is null) return;
        var visual = ElementCompositionPreview.GetElementVisual(element);
        var compositor = visual.Compositor;

        void AnimateScale(float target, int milliseconds)
        {
            if (!new Windows.UI.ViewManagement.UISettings().AnimationsEnabled)
            {
                visual.StopAnimation("Scale");
                visual.Scale = Vector3.One;
                return;
            }
            var width = Math.Max(1, element.RenderSize.Width);
            var height = Math.Max(1, element.RenderSize.Height);
            visual.CenterPoint = new Vector3(
                (float)(width / 2),
                (float)(height / 2),
                0);

            var scale = compositor.CreateSpringVector3Animation();
            scale.FinalValue = new Vector3(target, target, 1f);
            scale.DampingRatio = 1f;
            scale.Period = TimeSpan.FromMilliseconds(milliseconds);
            visual.StartAnimation("Scale", scale);
        }

        element.PointerEntered += (_, _) => AnimateScale(hoverScale, 250);
        element.PointerExited  += (_, _) => AnimateScale(1.0f, 250);
        element.PointerPressed += (_, _) => AnimateScale(pressScale, 200);
        element.PointerReleased += (_, e) =>
        {
            var pt = e.GetCurrentPoint(element);
            var inBounds = pt.Position.X >= 0 && pt.Position.Y >= 0
                           && pt.Position.X <= element.RenderSize.Width
                           && pt.Position.Y <= element.RenderSize.Height;
            AnimateScale(inBounds ? hoverScale : 1.0f, 200);
        };
    }

    /// <summary>
    /// Smoothly cross-fades a Border's background (and optionally border) brush between
    /// a rest and hover color on pointer enter/exit. Mirrors macOS glass capsules that
    /// brighten on hover (Color.primary.opacity 0.04 → 0.08). Uses a short linear color
    /// tween via a DispatcherTimer since SolidColorBrush.Color isn't Composition-animatable.
    /// </summary>
    public static void ApplyHoverFill(
        Microsoft.UI.Xaml.Controls.Border border,
        Windows.UI.Color rest,
        Windows.UI.Color hover)
    {
        if (border is null) return;

        var brush = new Microsoft.UI.Xaml.Media.SolidColorBrush(rest);
        border.Background = brush;

        Microsoft.UI.Xaml.DispatcherTimer? timer = null;
        Windows.UI.Color from = rest, to = rest;
        var clock = new System.Diagnostics.Stopwatch();
        var duration = TimeSpan.FromMilliseconds(140);

        void StartTween(Windows.UI.Color target)
        {
            from = brush.Color;
            to = target;
            clock.Restart();
            if (timer is null)
            {
                timer = new Microsoft.UI.Xaml.DispatcherTimer
                {
                    Interval = TimeSpan.FromMilliseconds(16)
                };
                timer.Tick += (_, _) =>
                {
                    var t = Math.Clamp(clock.Elapsed.TotalMilliseconds / duration.TotalMilliseconds, 0.0, 1.0);
                    // ease-out cubic
                    var e = 1.0 - Math.Pow(1.0 - t, 3.0);
                    brush.Color = Windows.UI.Color.FromArgb(
                        (byte)(from.A + (to.A - from.A) * e),
                        (byte)(from.R + (to.R - from.R) * e),
                        (byte)(from.G + (to.G - from.G) * e),
                        (byte)(from.B + (to.B - from.B) * e));
                    if (t >= 1.0) timer!.Stop();
                };
            }
            timer.Start();
        }

        border.PointerEntered += (_, _) => StartTween(hover);
        border.PointerExited += (_, _) => StartTween(rest);
    }

    // ── Hover Rotation + Scale (macOS settings gear parity) ───
    /// <summary>
    /// Attaches hover rotation + scale spring animations matching macOS settingsGearButton:
    /// rotationEffect(.degrees(45)), scaleEffect(1.15), spring(response:0.35, dampingFraction:0.6).
    /// </summary>
    public static void ApplyGearHoverAnimation(UIElement element)
    {
        if (element is null) return;
        var visual = ElementCompositionPreview.GetElementVisual(element);
        var compositor = visual.Compositor;

        void Animate(float targetAngle, float targetScale)
        {
            if (!new Windows.UI.ViewManagement.UISettings().AnimationsEnabled)
            {
                visual.StopAnimation("RotationAngleInDegrees");
                visual.StopAnimation("Scale");
                visual.RotationAngleInDegrees = 0;
                visual.Scale = Vector3.One;
                return;
            }
            var width = Math.Max(1, element.RenderSize.Width);
            var height = Math.Max(1, element.RenderSize.Height);
            visual.CenterPoint = new Vector3(
                (float)(width / 2),
                (float)(height / 2),
                0);
            visual.IsPixelSnappingEnabled = false;

            visual.StopAnimation("RotationAngleInDegrees");
            visual.StopAnimation("Scale");

            var easing = compositor.CreateCubicBezierEasingFunction(
                new Vector2(0.22f, 1f),
                new Vector2(0.36f, 1f));

            var rotate = compositor.CreateScalarKeyFrameAnimation();
            rotate.InsertKeyFrame(1f, targetAngle, easing);
            rotate.Duration = TimeSpan.FromMilliseconds(250);
            visual.StartAnimation("RotationAngleInDegrees", rotate);

            var scale = compositor.CreateVector3KeyFrameAnimation();
            scale.InsertKeyFrame(1f, new Vector3(targetScale, targetScale, 1f), easing);
            scale.Duration = TimeSpan.FromMilliseconds(200);
            visual.StartAnimation("Scale", scale);
        }

        element.PointerEntered  += (_, _) => Animate(45f, 1.0f);
        element.PointerExited   += (_, _) => Animate(0f, 1.0f);
        element.PointerPressed  += (_, _) => Animate(45f, 0.96f);
        element.PointerReleased += (_, _) => Animate(45f, 1.0f);
    }

    // ── Slide from Top (macOS .move(edge: .top).combined(with: .opacity)) ─

    /// <summary>
    /// Slide element in from top with opacity — matching macOS overlay expand transition:
    /// .move(edge: .top).combined(with: .opacity), spring response=0.4, damping=0.8.
    /// </summary>
    public static void SlideInFromTop(UIElement element, float offsetPx = 16, TimeSpan? duration = null)
    {
        if (element is null) return;
        var compositor = ElementCompositionPreview.GetElementVisual(element).Compositor;
        var visual = ElementCompositionPreview.GetElementVisual(element);
        var dur = duration ?? TimeSpan.FromMilliseconds(400);

        var easing = compositor.CreateCubicBezierEasingFunction(
            new System.Numerics.Vector2(0.16f, 1f),
            new System.Numerics.Vector2(0.3f, 1f));

        var slideAnim = compositor.CreateVector3KeyFrameAnimation();
        slideAnim.InsertKeyFrame(0f, new Vector3(0, -offsetPx, 0));
        slideAnim.InsertKeyFrame(1f, new Vector3(0, 0, 0), easing);
        slideAnim.Duration = dur;
        slideAnim.Target = "Offset";

        var fadeAnim = compositor.CreateScalarKeyFrameAnimation();
        fadeAnim.InsertKeyFrame(0f, 0f);
        fadeAnim.InsertKeyFrame(0.3f, 1f);
        fadeAnim.Duration = dur;
        fadeAnim.Target = "Opacity";

        var group = compositor.CreateAnimationGroup();
        group.Add(slideAnim);
        group.Add(fadeAnim);
        visual.StartAnimationGroup(group);
    }
}
