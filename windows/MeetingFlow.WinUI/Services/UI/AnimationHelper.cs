using System;
using System.Numerics;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// WinUI 3 Composition-based animation helpers.
/// Provides fade, slide, and spring animations using the Visual Layer (WinRT Composition).
/// Uses the Windows animation preference for reduced motion.
/// </summary>
public static class AnimationHelper
{
    // ── Fade ──────────────────────────────────────────────────

    /// <summary>Fade element in (opacity 0 → 1) with optional slide-up offset.</summary>
    public static bool ReducedMotion => !new Windows.UI.ViewManagement.UISettings().AnimationsEnabled;

    public static void Reveal(UIElement element, TimeSpan duration, int delayMs = 0, float rise = 8, float startOpacity = 0f)
    {
        if (element is null) return;
        ElementCompositionPreview.SetIsTranslationEnabled(element, true);
        var visual = ElementCompositionPreview.GetElementVisual(element);
        visual.StopAnimation("Opacity");
        visual.StopAnimation("Translation.Y");
        visual.Properties.InsertVector3("Translation", Vector3.Zero);
        visual.Opacity = 1;
        if (ReducedMotion) return;
        var compositor = visual.Compositor;
        var easing = compositor.CreateCubicBezierEasingFunction(new Vector2(.23f, 1), new Vector2(.32f, 1));
        var opacity = compositor.CreateScalarKeyFrameAnimation();
        opacity.InsertKeyFrame(0, startOpacity); opacity.InsertKeyFrame(1, 1, easing);
        opacity.Duration = duration; opacity.DelayTime = TimeSpan.FromMilliseconds(delayMs);
        var translation = compositor.CreateScalarKeyFrameAnimation();
        translation.InsertKeyFrame(0, rise); translation.InsertKeyFrame(1, 0, easing);
        translation.Duration = duration; translation.DelayTime = opacity.DelayTime;
        visual.StartAnimation("Opacity", opacity);
        visual.StartAnimation("Translation.Y", translation);
    }

    /// <summary>
    /// macOS <c>SettingsSectionEntrance</c>: a section starts at 65 % opacity, 6 pt low, and settles over
    /// 200 ms on cubic-bezier(.23, 1, .32, 1). <paramref name="delayMs"/> is the Mac's
    /// <c>min(order, 3) × 25 ms</c> stagger, so a whole page is settled within 275 ms.
    /// </summary>
    public static void RevealSettingsSection(UIElement element, int delayMs = 0, bool animate = true)
    {
        if (element is null) return;
        ElementCompositionPreview.SetIsTranslationEnabled(element, true);
        var visual = ElementCompositionPreview.GetElementVisual(element);
        visual.StopAnimation("Opacity");
        visual.StopAnimation("Translation.Y");
        visual.Properties.InsertVector3("Translation", new Vector3(0, 3, 0));
        visual.Opacity = ReducedMotion || !animate ? 1f : 0.85f;
        if (ReducedMotion || !animate)
        {
            visual.Properties.InsertVector3("Translation", Vector3.Zero);
            return;
        }

        var compositor = visual.Compositor;
        var easing = compositor.CreateCubicBezierEasingFunction(new Vector2(.23f, 1), new Vector2(.32f, 1));
        var opacity = compositor.CreateScalarKeyFrameAnimation();
        opacity.InsertKeyFrame(0, 0.85f);
        opacity.InsertKeyFrame(1, 1f, easing);
        opacity.Duration = TimeSpan.FromMilliseconds(140);
        opacity.DelayTime = TimeSpan.FromMilliseconds(Math.Clamp(delayMs, 0, 30));

        var translation = compositor.CreateScalarKeyFrameAnimation();
        translation.InsertKeyFrame(0, 3f);
        translation.InsertKeyFrame(1, 0f, easing);
        translation.Duration = opacity.Duration;
        translation.DelayTime = opacity.DelayTime;
        visual.StartAnimation("Opacity", opacity);
        visual.StartAnimation("Translation.Y", translation);
    }

    /// <summary>Natural period of the sidebar pill's spring. Critically damped (~150ms settle) so rapid tab clicks retarget without lag.</summary>
    private const int SettingsPillPeriodMs = 36;

    /// <summary>
    /// The shared sidebar pill: a critically damped spring (no overshoot) that retargets smoothly
    /// in GPU composition without mutating layout margins.
    /// </summary>
    public static void MoveSettingsSelection(UIElement element, double targetX, double targetY, bool animate)
    {
        ElementCompositionPreview.SetIsTranslationEnabled(element, true);
        var visual = ElementCompositionPreview.GetElementVisual(element);
        var target = new Vector3((float)targetX, (float)targetY, 0);
        if (!animate || ReducedMotion) { visual.Properties.StopAnimation("Translation"); visual.Properties.InsertVector3("Translation", target); return; }
        var motion = visual.Compositor.CreateSpringVector3Animation();
        motion.FinalValue = target;
        motion.DampingRatio = 1f;
        motion.Period = TimeSpan.FromMilliseconds(SettingsPillPeriodMs);
        visual.Properties.StartAnimation("Translation", motion);
    }

    /// <summary>Smoothly animates a UIElement's visual opacity with a cubic ease-out curve.</summary>
    public static void AnimateOpacity(UIElement element, float toOpacity, int durationMs = 140)
    {
        if (element is null) return;
        var visual = ElementCompositionPreview.GetElementVisual(element);
        if (ReducedMotion)
        {
            visual.StopAnimation("Opacity");
            visual.Opacity = toOpacity;
            return;
        }
        var compositor = visual.Compositor;
        var easing = compositor.CreateCubicBezierEasingFunction(new Vector2(0.22f, 1f), new Vector2(0.36f, 1f));
        var anim = compositor.CreateScalarKeyFrameAnimation();
        anim.InsertKeyFrame(1f, toOpacity, easing);
        anim.Duration = TimeSpan.FromMilliseconds(durationMs);
        visual.StartAnimation("Opacity", anim);
    }
    /// <summary>A glyph arriving in a rolling number: from <paramref name="fromY"/> below to rest, fading in (280 ms, SwiftUI smooth).</summary>
    public static void RollIn(UIElement element, float fromY)
    {
        if (element is null || ReducedMotion) return;
        ElementCompositionPreview.SetIsTranslationEnabled(element, true);
        var visual = ElementCompositionPreview.GetElementVisual(element);
        var compositor = visual.Compositor;
        var easing = compositor.CreateCubicBezierEasingFunction(new Vector2(.22f, 1), new Vector2(.36f, 1));
        var opacity = compositor.CreateScalarKeyFrameAnimation();
        opacity.InsertKeyFrame(0, 0f); opacity.InsertKeyFrame(1, 1f, easing);
        opacity.Duration = TimeSpan.FromMilliseconds(280);
        var rise = compositor.CreateScalarKeyFrameAnimation();
        rise.InsertKeyFrame(0, fromY); rise.InsertKeyFrame(1, 0f, easing);
        rise.Duration = opacity.Duration;
        visual.Properties.InsertVector3("Translation", new Vector3(0, fromY, 0));
        visual.StartAnimation("Opacity", opacity);
        visual.StartAnimation("Translation.Y", rise);
    }

    /// <summary>A glyph leaving a rolling number: fades while moving to <paramref name="toY"/>, then reports completion.</summary>
    public static void RollOut(UIElement element, float toY, Action onComplete)
    {
        if (element is null) { onComplete(); return; }
        if (ReducedMotion) { onComplete(); return; }
        ElementCompositionPreview.SetIsTranslationEnabled(element, true);
        var visual = ElementCompositionPreview.GetElementVisual(element);
        var compositor = visual.Compositor;
        var easing = compositor.CreateCubicBezierEasingFunction(new Vector2(.22f, 1), new Vector2(.36f, 1));
        var opacity = compositor.CreateScalarKeyFrameAnimation();
        opacity.InsertKeyFrame(0, 1f); opacity.InsertKeyFrame(1, 0f, easing);
        opacity.Duration = TimeSpan.FromMilliseconds(220);
        var lift = compositor.CreateScalarKeyFrameAnimation();
        lift.InsertKeyFrame(0, 0f); lift.InsertKeyFrame(1, toY, easing);
        lift.Duration = opacity.Duration;
        var batch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
        batch.Completed += (_, _) => onComplete();
        visual.StartAnimation("Opacity", opacity);
        visual.StartAnimation("Translation.Y", lift);
        batch.End();
    }
    public static void FadeIn(UIElement element, TimeSpan? duration = null, float slideUpPx = 0) =>
        Reveal(element, duration ?? TimeSpan.FromMilliseconds(400), rise: slideUpPx);

    /// <summary>Fade element out (opacity 1 → 0).</summary>
    public static void FadeOut(UIElement element, TimeSpan? duration = null, Action? onComplete = null)
    {
        if (element is null) return;
        var compositor = ElementCompositionPreview.GetElementVisual(element).Compositor;
        var visual = ElementCompositionPreview.GetElementVisual(element);
        if (ReducedMotion) { visual.StopAnimation("Opacity"); visual.Opacity = 0; onComplete?.Invoke(); return; }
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
    public static void SpringIn(UIElement element, TimeSpan? duration = null) =>
        Reveal(element, duration ?? TimeSpan.FromMilliseconds(350));

    // ── Slide ─────────────────────────────────────────────────

    /// <summary>Slide element in from right (x offset → 0).</summary>
    public static void SlideInFromRight(UIElement element, float offsetPx = 40, TimeSpan? duration = null) =>
        Reveal(element, duration ?? TimeSpan.FromMilliseconds(300), rise: ReducedMotion ? 0 : 8);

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

        if (ReducedMotion) { visual.StopAnimation("Opacity"); visual.Opacity = 1; return; }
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
    /// Critically damped spring (dampingRatio 1) with the macOS periods: press 200 ms, hover 250 ms.
    /// </summary>
    private static readonly System.Runtime.CompilerServices.ConditionalWeakTable<UIElement, object> HoverScaleWired = new();

    public static void ApplyHoverScale(UIElement element, float hoverScale = 1.02f, float pressScale = 0.95f)
    {
        if (element is null) return;
        if (element.OpacityTransition != null || element.ScaleTransition != null || element.TranslationTransition != null || element.RotationTransition != null) return;
        // A second wiring would fight the first over the same spring; the first one wins.
        if (HoverScaleWired.TryGetValue(element, out _)) return;
        HoverScaleWired.Add(element, new object());
        Microsoft.UI.Composition.Visual visual;
        try
        {
            visual = ElementCompositionPreview.GetElementVisual(element);
        }
        catch (UnauthorizedAccessException)
        {
            return;
        }
        var compositor = visual.Compositor;

        void AnimateScale(float target, int milliseconds)
        {
            if (ReducedMotion || element is Control { IsEnabled: false })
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

        // macOS: press and release use .spring(response: 0.2, dampingFraction: 1), hover in and out
        // .spring(response: 0.25, dampingFraction: 1). Same critically damped springs, same periods.
        element.PointerCanceled += (_, _) => AnimateScale(1f, OverlayMotionPolicy.PressSpringMs);
        element.PointerCaptureLost += (_, _) => AnimateScale(1f, OverlayMotionPolicy.PressSpringMs);
        element.PointerEntered += (_, _) => AnimateScale(hoverScale, OverlayMotionPolicy.HoverSpringMs);
        element.PointerExited  += (_, _) => AnimateScale(1.0f, OverlayMotionPolicy.HoverSpringMs);
        element.PointerPressed += (_, _) => AnimateScale(pressScale, OverlayMotionPolicy.PressSpringMs);
        element.PointerReleased += (_, e) =>
        {
            var pt = e.GetCurrentPoint(element);
            var inBounds = pt.Position.X >= 0 && pt.Position.Y >= 0
                           && pt.Position.X <= element.RenderSize.Width
                           && pt.Position.Y <= element.RenderSize.Height;
            AnimateScale(inBounds ? hoverScale : 1.0f, OverlayMotionPolicy.PressSpringMs);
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
            if (ReducedMotion) { timer?.Stop(); brush.Color = target; return; }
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

    private static readonly System.Runtime.CompilerServices.ConditionalWeakTable<Microsoft.UI.Xaml.Controls.Border, Action> _glassCapsuleRefreshers = new();

    /// <summary>
    /// Refreshes a glass capsule border's gradient stops for the current <see cref="ThemeManager.OverlayIsDark"/> state.
    /// </summary>
    public static void RefreshGlassCapsuleHover(Microsoft.UI.Xaml.Controls.Border? border)
    {
        if (border is not null && _glassCapsuleRefreshers.TryGetValue(border, out var refresh))
            refresh();
    }

    /// <summary>
    /// Theme-aware glass capsule fill, lit from above (<see cref="GlassFill"/>): a three-stop gradient whose stops
    /// brighten together on hover. Automatically follows the theme when ActualTheme or OverlayAppearance changes.
    /// </summary>
    public static void ApplyGlassCapsuleHover(Microsoft.UI.Xaml.Controls.Border border, bool quiet = false)
    {
        if (border is null) return;
        Func<bool, bool, byte[]> alphas = quiet ? GlassFill.QuietAlphas : GlassFill.Alphas;
        static Windows.UI.Color White(byte alpha) => Windows.UI.Color.FromArgb(alpha, 0xFF, 0xFF, 0xFF);
        static Windows.UI.Color RimColor(bool dark, byte alpha) => dark
            ? Windows.UI.Color.FromArgb(alpha, 0xFF, 0xFF, 0xFF)
            : Windows.UI.Color.FromArgb(alpha, 0x11, 0x18, 0x27);
        static byte[] RimAlphas(bool dark, bool hovered) => (dark, hovered) switch
        {
            (true, false) => [34, 14],
            (true, true) => [76, 28],
            (false, false) => [28, 14],
            (false, true) => [56, 24],
        };

        var brush = new Microsoft.UI.Xaml.Media.LinearGradientBrush
        {
            StartPoint = new Windows.Foundation.Point(0.5, 0),
            EndPoint = new Windows.Foundation.Point(0.5, 1),
        };
        var edgeBrush = new Microsoft.UI.Xaml.Media.LinearGradientBrush
        {
            StartPoint = new Windows.Foundation.Point(0.5, 0),
            EndPoint = new Windows.Foundation.Point(0.5, 1),
        };
        var isDark = ThemeManager.OverlayIsDark;
        var rest = alphas(isDark, false);
        var restRim = RimAlphas(isDark, false);
        double[] offsets = [0, 0.5, 1];
        for (var i = 0; i < 3; i++)
            brush.GradientStops.Add(new Microsoft.UI.Xaml.Media.GradientStop { Color = White(rest[i]), Offset = offsets[i] });
        edgeBrush.GradientStops.Add(new Microsoft.UI.Xaml.Media.GradientStop { Color = RimColor(isDark, restRim[0]), Offset = 0 });
        edgeBrush.GradientStops.Add(new Microsoft.UI.Xaml.Media.GradientStop { Color = RimColor(isDark, restRim[1]), Offset = 1 });
        border.Background = brush;
        border.BorderBrush = edgeBrush;

        Microsoft.UI.Xaml.DispatcherTimer? timer = null;
        var from = new double[3];
        var to = new double[3];
        var rimFrom = new double[2];
        var rimTo = new double[2];
        var clock = new System.Diagnostics.Stopwatch();
        var duration = TimeSpan.FromMilliseconds(140);

        void Paint(double[] fillAlphas, double[] edgeAlphas, bool dark)
        {
            for (var i = 0; i < 3; i++) brush.GradientStops[i].Color = White((byte)Math.Clamp(fillAlphas[i], 0, 255));
            for (var i = 0; i < 2; i++) edgeBrush.GradientStops[i].Color = RimColor(dark, (byte)Math.Clamp(edgeAlphas[i], 0, 255));
        }

        void StartTween(bool hovered)
        {
            var dark = ThemeManager.OverlayIsDark;
            var targetFill = alphas(dark, hovered);
            var targetRim = RimAlphas(dark, hovered);
            for (var i = 0; i < 3; i++) { from[i] = brush.GradientStops[i].Color.A; to[i] = targetFill[i]; }
            for (var i = 0; i < 2; i++) { rimFrom[i] = edgeBrush.GradientStops[i].Color.A; rimTo[i] = targetRim[i]; }
            if (ReducedMotion) { timer?.Stop(); Paint(to, rimTo, dark); return; }
            clock.Restart();
            if (timer is null)
            {
                timer = new Microsoft.UI.Xaml.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(16) };
                timer.Tick += (_, _) =>
                {
                    var t = Math.Clamp(clock.Elapsed.TotalMilliseconds / duration.TotalMilliseconds, 0.0, 1.0);
                    var e = 1.0 - Math.Pow(1.0 - t, 3.0);
                    Paint(
                        [from[0] + (to[0] - from[0]) * e, from[1] + (to[1] - from[1]) * e, from[2] + (to[2] - from[2]) * e],
                        [rimFrom[0] + (rimTo[0] - rimFrom[0]) * e, rimFrom[1] + (rimTo[1] - rimFrom[1]) * e],
                        ThemeManager.OverlayIsDark);
                    if (t >= 1.0) timer!.Stop();
                };
            }
            timer.Start();
        }

        void SyncRestTheme()
        {
            timer?.Stop();
            var dark = ThemeManager.OverlayIsDark;
            var now = alphas(dark, false);
            var nowRim = RimAlphas(dark, false);
            Paint([now[0], now[1], now[2]], [nowRim[0], nowRim[1]], dark);
        }

        _glassCapsuleRefreshers.Remove(border);
        _glassCapsuleRefreshers.Add(border, SyncRestTheme);
        border.PointerEntered += (_, _) => StartTween(hovered: true);
        border.PointerExited += (_, _) => StartTween(hovered: false);
        border.Loaded += (_, _) => SyncRestTheme();
        border.ActualThemeChanged += (_, _) => SyncRestTheme();
    }

    /// <summary>
    /// Plays the macOS StealthRim 0.9s white-silver light sweep across the perimeter border when Stealth Mode turns on.
    /// </summary>
    public static void PlayStealthRimSweep(Microsoft.UI.Xaml.Controls.Border? sweepBorder)
    {
        if (sweepBorder is null) return;
        if (ReducedMotion)
        {
            sweepBorder.Opacity = 0;
            sweepBorder.Visibility = Visibility.Collapsed;
            return;
        }

        var brush = new Microsoft.UI.Xaml.Media.LinearGradientBrush
        {
            StartPoint = new Windows.Foundation.Point(-0.8, -0.3),
            EndPoint = new Windows.Foundation.Point(0.0, 0.3)
        };
        brush.GradientStops.Add(new Microsoft.UI.Xaml.Media.GradientStop { Color = Windows.UI.Color.FromArgb(0x00, 0xCC, 0xDE, 0xFF), Offset = 0.0 });
        brush.GradientStops.Add(new Microsoft.UI.Xaml.Media.GradientStop { Color = Windows.UI.Color.FromArgb(0xB8, 0xCC, 0xDE, 0xFF), Offset = 0.35 });
        brush.GradientStops.Add(new Microsoft.UI.Xaml.Media.GradientStop { Color = Windows.UI.Color.FromArgb(0xE6, 0xFF, 0xFF, 0xFF), Offset = 0.50 });
        brush.GradientStops.Add(new Microsoft.UI.Xaml.Media.GradientStop { Color = Windows.UI.Color.FromArgb(0xB8, 0xCC, 0xDE, 0xFF), Offset = 0.65 });
        brush.GradientStops.Add(new Microsoft.UI.Xaml.Media.GradientStop { Color = Windows.UI.Color.FromArgb(0x00, 0xCC, 0xDE, 0xFF), Offset = 1.0 });

        sweepBorder.BorderBrush = brush;
        sweepBorder.Opacity = 1.0;
        sweepBorder.Visibility = Visibility.Visible;

        var clock = System.Diagnostics.Stopwatch.StartNew();
        var timer = new Microsoft.UI.Xaml.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(16) };
        timer.Tick += (_, _) =>
        {
            double elapsed = clock.Elapsed.TotalMilliseconds;
            double t = Math.Clamp(elapsed / 900.0, 0.0, 1.0);
            // Ease-in-out cubic matching SwiftUI .easeInOut(duration: 0.9)
            double eased = t < 0.5 ? 4 * t * t * t : 1 - Math.Pow(-2 * t + 2, 3) / 2;
            double pos = -0.8 + eased * 2.0;
            brush.StartPoint = new Windows.Foundation.Point(pos, pos * 0.5);
            brush.EndPoint = new Windows.Foundation.Point(pos + 0.8, (pos + 0.8) * 0.5);

            if (elapsed > 650.0)
            {
                sweepBorder.Opacity = Math.Clamp(1.0 - (elapsed - 650.0) / 300.0, 0.0, 1.0);
            }

            if (elapsed >= 950.0)
            {
                timer.Stop();
                sweepBorder.Opacity = 0;
                sweepBorder.Visibility = Visibility.Collapsed;
            }
        };
        timer.Start();
    }

    // Current macOS gear has a short scale highlight, without rotation.
    public static void ApplyGearHoverAnimation(UIElement element)
    {
        if (element is null) return;
        var visual = ElementCompositionPreview.GetElementVisual(element);
        void Animate(float scale)
        {
            visual.CenterPoint = new Vector3((float)element.RenderSize.Width / 2, (float)element.RenderSize.Height / 2, 0);
            visual.StopAnimation("Scale"); visual.RotationAngleInDegrees = 0;
            if (ReducedMotion) { visual.Scale = Vector3.One; return; }
            var animation = visual.Compositor.CreateVector3KeyFrameAnimation();
            animation.InsertKeyFrame(1, new Vector3(scale, scale, 1), visual.Compositor.CreateCubicBezierEasingFunction(new Vector2(0, 0), new Vector2(.58f, 1)));
            animation.Duration = TimeSpan.FromMilliseconds(120);
            visual.StartAnimation("Scale", animation);
        }
        element.PointerEntered += (_, _) => Animate(1.05f);
        element.PointerExited += (_, _) => Animate(1f);
        element.PointerPressed += (_, _) => Animate(.95f);
        element.PointerReleased += (_, e) => { var p = e.GetCurrentPoint(element).Position; Animate(p.X >= 0 && p.Y >= 0 && p.X <= element.RenderSize.Width && p.Y <= element.RenderSize.Height ? 1.05f : 1f); };
        element.PointerCanceled += (_, _) => Animate(1);
        element.PointerCaptureLost += (_, _) => Animate(1);
    }

    // ── Slide from Top (macOS .move(edge: .top).combined(with: .opacity)) ─

    /// <summary>
    /// Slide element in from top with opacity — matching macOS overlay expand transition:
    /// .move(edge: .top).combined(with: .opacity), spring response=0.4, damping=0.8.
    /// </summary>
    public static void SlideInFromTop(UIElement element, float offsetPx = 12, TimeSpan? duration = null) =>
        Reveal(element, duration ?? TimeSpan.FromMilliseconds(280), rise: -offsetPx);
}
