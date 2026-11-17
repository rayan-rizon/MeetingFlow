using System;
using System.Collections.Generic;
using System.Numerics;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Hosting;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.Views;

public sealed partial class OverlayWindow
{
    /// <summary>How a surface arrives and leaves (a SwiftUI transition): travel, fade, and an optional settle scale.</summary>
    /// <param name="EnterMs">Arrival time.</param>
    /// <param name="EnterRise">Starting offset in px (positive: from below).</param>
    /// <param name="ExitMs">Departure time.</param>
    /// <param name="ExitRise">Offset it leaves to, in px.</param>
    /// <param name="ExitScale">Scale it settles to while it fades, anchored at its bottom edge (1 for none).</param>
    private readonly record struct PresenceMotion(int EnterMs, float EnterRise, int ExitMs, float ExitRise, float ExitScale);

    /// <summary>macOS CodePanelView.transition: rises from the dock with a fade; leaves fading and settling to 0.97.</summary>
    private static PresenceMotion CapturePanelMotion(float rise) =>
        new(OverlayMotionPolicy.FastMs, rise, OverlayMotionPolicy.FastMs, 0, .97f);

    /// <summary>macOS UnifiedView.bannerTransition: 8 px down from under the bar in 0.2 s, back up and out in 0.15 s.</summary>
    private static readonly PresenceMotion BannerMotion = new(200, -OverlayMotionPolicy.EnterDistance, 150, -OverlayMotionPolicy.EnterDistance, 1f);

    private readonly Dictionary<FrameworkElement, int> _presenceGeneration = new();
    private readonly Dictionary<FrameworkElement, bool> _presenceWanted = new();

    /// <summary>The starting state of a code-driven surface: no motion, and later calls know what "unchanged" means.</summary>
    private void SetPresenceInitial(FrameworkElement host, bool visible)
    {
        host.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
        _presenceWanted[host] = visible;
    }

    private void PresentCapturePanel(bool visible) =>
        PresentWithMotion(CodePanelHost, visible, CapturePanelMotion((float)Math.Clamp(CodePanel?.WantedHeight ?? 0, 48, 220)));

    /// <summary>
    /// Shows or hides <paramref name="host"/> with its arrival and departure motion. The hidden state is applied when the
    /// departure ends; a newer call (shown again, hidden again) owns the element from then on. Reduce Motion and a hotkey
    /// toggle change it at once.
    /// </summary>
    private void PresentWithMotion(FrameworkElement host, bool visible, PresenceMotion motion)
    {
        // Several properties notify the same state (a banner's text changes while it is up): only a change of state moves it.
        if (_presenceWanted.TryGetValue(host, out var wanted) && wanted == visible) return;
        _presenceWanted[host] = visible;
        _presenceGeneration.TryGetValue(host, out var previous);
        var generation = _presenceGeneration[host] = previous + 1;
        // Translation must be enabled before it is animated or stopped: stopping an unregistered property is E_INVALIDARG.
        ElementCompositionPreview.SetIsTranslationEnabled(host, true);
        var visual = ElementCompositionPreview.GetElementVisual(host);
        visual.StopAnimation("Opacity");
        visual.StopAnimation("Scale");
        visual.StopAnimation("Translation");

        if (visible)
        {
            host.Visibility = Visibility.Visible;
            visual.Properties.InsertVector3("Translation", Vector3.Zero);
            visual.Scale = Vector3.One;
            visual.Opacity = 1;
            if (MotionIsInstant) return;
            RefinedMotion.Enter(host, motion.EnterMs, dy: motion.EnterRise);
            return;
        }

        if (host.Visibility != Visibility.Visible || MotionIsInstant)
        {
            host.Visibility = Visibility.Collapsed;
            return;
        }

        var compositor = visual.Compositor;
        var ease = compositor.CreateCubicBezierEasingFunction(new Vector2(.22f, 1), new Vector2(.36f, 1));
        var duration = TimeSpan.FromMilliseconds(motion.ExitMs);
        visual.CenterPoint = new Vector3((float)host.ActualWidth / 2f, (float)host.ActualHeight, 0);

        var fade = compositor.CreateScalarKeyFrameAnimation();
        fade.InsertKeyFrame(0, 1); fade.InsertKeyFrame(1, 0, ease);
        fade.Duration = duration;
        var batch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
        visual.StartAnimation("Opacity", fade);
        if (motion.ExitScale < 1f)
        {
            var settle = compositor.CreateVector3KeyFrameAnimation();
            settle.InsertKeyFrame(0, Vector3.One); settle.InsertKeyFrame(1, new Vector3(motion.ExitScale, motion.ExitScale, 1), ease);
            settle.Duration = duration;
            visual.StartAnimation("Scale", settle);
        }
        if (motion.ExitRise != 0)
        {
            var move = compositor.CreateVector3KeyFrameAnimation();
            move.InsertKeyFrame(0, Vector3.Zero); move.InsertKeyFrame(1, new Vector3(0, motion.ExitRise, 0), ease);
            move.Duration = duration;
            visual.StartAnimation("Translation", move);
        }
        batch.End();
        batch.Completed += (_, _) =>
        {
            if (_closed || _presenceGeneration.TryGetValue(host, out var current) && current != generation) return;
            host.Visibility = Visibility.Collapsed;
            visual.Opacity = 1;
            visual.Scale = Vector3.One;
            visual.Properties.InsertVector3("Translation", Vector3.Zero);
        };
    }
}
