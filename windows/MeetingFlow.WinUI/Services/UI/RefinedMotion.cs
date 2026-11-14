using System;
using System.Numerics;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Hosting;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Motion for the Refined overlay layout (macOS OverlayMotion / UnifiedView transitions). One ease-out curve
/// (cubic-bezier .22, 1, .36, 1), short durations, and with Reduce Motion (the Windows animation preference off)
/// only the fade is kept: no travel and no scale.
/// </summary>
public static class RefinedMotion
{
    /// <summary>Fade (and optionally travel / scale) an element in. <paramref name="scaleFrom"/> below 1 scales from the
    /// element's top-centre (a surface opening from the bar).</summary>
    public static void Enter(UIElement? element, int durationMs, float dx = 0, float dy = 0, float scaleFrom = 1f, int delayMs = 0)
    {
        if (element is null) return;
        ElementCompositionPreview.SetIsTranslationEnabled(element, true);
        var visual = ElementCompositionPreview.GetElementVisual(element);
        visual.StopAnimation("Opacity");
        visual.StopAnimation("Translation");
        visual.StopAnimation("Scale");
        visual.Properties.InsertVector3("Translation", Vector3.Zero);
        visual.Scale = Vector3.One;
        visual.Opacity = 1;
        var reduced = AnimationHelper.ReducedMotion;
        if (reduced) { dx = 0; dy = 0; scaleFrom = 1f; }
        var compositor = visual.Compositor;
        var ease = compositor.CreateCubicBezierEasingFunction(new Vector2(.22f, 1), new Vector2(.36f, 1));
        var duration = TimeSpan.FromMilliseconds(durationMs);
        var delay = TimeSpan.FromMilliseconds(delayMs);

        var fade = compositor.CreateScalarKeyFrameAnimation();
        fade.InsertKeyFrame(0, 0); fade.InsertKeyFrame(1, 1, ease);
        fade.Duration = duration; fade.DelayTime = delay;
        fade.DelayBehavior = AnimationDelayBehavior.SetInitialValueBeforeDelay;
        visual.StartAnimation("Opacity", fade);

        if (dx != 0 || dy != 0)
        {
            var move = compositor.CreateVector3KeyFrameAnimation();
            move.InsertKeyFrame(0, new Vector3(dx, dy, 0)); move.InsertKeyFrame(1, Vector3.Zero, ease);
            move.Duration = duration; move.DelayTime = delay;
            move.DelayBehavior = AnimationDelayBehavior.SetInitialValueBeforeDelay;
            visual.StartAnimation("Translation", move);
        }

        if (scaleFrom < 1f && element is FrameworkElement fe)
        {
            visual.CenterPoint = new Vector3((float)fe.ActualWidth / 2f, 0, 0);
            var scale = compositor.CreateVector3KeyFrameAnimation();
            scale.InsertKeyFrame(0, new Vector3(scaleFrom, scaleFrom, 1)); scale.InsertKeyFrame(1, Vector3.One, ease);
            scale.Duration = duration; scale.DelayTime = delay;
            scale.DelayBehavior = AnimationDelayBehavior.SetInitialValueBeforeDelay;
            visual.StartAnimation("Scale", scale);
        }
    }

    /// <summary>Hide/Show: the answer surface opens from the bar edge, 0.97 to 1 and a fade, 280 ms.</summary>
    public static void EnterFromTop(UIElement? element) => Enter(element, 280, scaleFrom: 0.97f);

    /// <summary>The transcript column arriving beside the answer: 12 px in from its own edge, 280 ms.</summary>
    public static void EnterFromEdge(UIElement? element, bool stacked = false) =>
        Enter(element, 280, dx: stacked ? 0 : -12, dy: stacked ? -10 : 0);

    /// <summary>The refine chips: a short cascade, 35 ms apart, each rising 5 px and fading in over 200 ms.</summary>
    public static void Cascade(System.Collections.Generic.IEnumerable<UIElement> elements)
    {
        var index = 0;
        foreach (var element in elements) Enter(element, 200, dy: 5, delayMs: index++ * 35);
    }

    /// <summary>A short notice: a 180 ms fade with a 4 px rise.</summary>
    public static void NoticeIn(UIElement? element) => Enter(element, 180, dy: 4);
}
