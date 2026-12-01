using System;
using System.Collections.Generic;
using System.ComponentModel;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
using Windows.Graphics;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;


public sealed partial class OverlayWindow
{
    private Microsoft.UI.Xaml.Media.Animation.Storyboard? _undoCountdown;

    private void StartUndoCountdown()
    {
        _undoCountdown?.Stop();
        if (UndoToast.Visibility != Visibility.Visible) return;
        UndoCountdownScale.ScaleX = 1;
        var drain = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimation
        {
            From = 1,
            To = 0,
            Duration = new Duration(TimeSpan.FromSeconds(5)),
            EnableDependentAnimation = false,
        };
        Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(drain, UndoCountdownScale);
        Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(drain, "ScaleX");
        _undoCountdown = new Microsoft.UI.Xaml.Media.Animation.Storyboard();
        _undoCountdown.Children.Add(drain);
        _undoCountdown.Begin();
    }


    private void AnimateContentTransition(bool expanded)
    {
        Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.SetIsTranslationEnabled(OverlayContentBorder, true);
        var visual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(OverlayContentBorder);
        visual.StopAnimation("Opacity");
        visual.StopAnimation("Translation");
        visual.StopAnimation("Scale");

        if (MotionIsInstant)
        {
            visual.Opacity = expanded ? 1f : 0f;
            visual.Properties.InsertVector3("Translation", new System.Numerics.Vector3(0, expanded ? 0f : -10f, 0));
            visual.Scale = System.Numerics.Vector3.One;
            OverlayContentBorder.Opacity = 1;
            return;
        }

        // Single unified Composition animation on OverlayMotion.surface (cubic-bezier(.22, 1, .36, 1))
        // so XAML Storyboard and RefinedMotion never fight over the same visual properties.
        var compositor = visual.Compositor;
        var ease = compositor.CreateCubicBezierEasingFunction(new System.Numerics.Vector2(0.22f, 1f), new System.Numerics.Vector2(0.36f, 1f));
        var duration = TimeSpan.FromMilliseconds(OverlayMotionPolicy.FastMs);

        var startOpacity = expanded && visual.Opacity >= 0.99f ? 0f : visual.Opacity;
        var currentTranslation = System.Numerics.Vector3.Zero;
        visual.Properties.TryGetVector3("Translation", out currentTranslation);
        var startY = expanded && currentTranslation.Y == 0f ? -10f : currentTranslation.Y;

        var fade = compositor.CreateScalarKeyFrameAnimation();
        fade.InsertKeyFrame(0f, startOpacity);
        fade.InsertKeyFrame(1f, expanded ? 1f : 0f, ease);
        fade.Duration = duration;
        visual.StartAnimation("Opacity", fade);

        var slide = compositor.CreateVector3KeyFrameAnimation();
        slide.InsertKeyFrame(0f, new System.Numerics.Vector3(0, startY, 0));
        slide.InsertKeyFrame(1f, new System.Numerics.Vector3(0, expanded ? 0f : -10f, 0), ease);
        slide.Duration = duration;
        visual.StartAnimation("Translation", slide);

        if (expanded && IsRefinedLayout)
        {
            visual.CenterPoint = new System.Numerics.Vector3((float)OverlayContentBorder.ActualWidth / 2f, 0f, 0f);
            var scale = compositor.CreateVector3KeyFrameAnimation();
            scale.InsertKeyFrame(0f, new System.Numerics.Vector3(0.97f, 0.97f, 1f));
            scale.InsertKeyFrame(1f, System.Numerics.Vector3.One, ease);
            scale.Duration = duration;
            visual.StartAnimation("Scale", scale);
        }
        else
        {
            visual.Scale = System.Numerics.Vector3.One;
        }
    }

    private double? _animatedSurfaceHeight;

    // MainContainer lays out exactly 1px shorter than the window (43 vs 44, 35 vs 36). A
    // "< 1" settle test therefore never passed, so the pill's 36px override stayed
    // latched after restoring the bar and clipped the bottom of the 44px capsule.
    private const double SurfaceSettleTolerance = 2;

    /// <summary>
    /// True while a global-hotkey change is applied: showing or hiding the overlay by hotkey skips the resize and fade
    /// (mouse clicks keep the 280 ms ease-out).
    /// </summary>
    private bool _instantMotion;

    /// <summary>Runs <paramref name="change"/> with every resize and fade in it settling at once.</summary>
    public void RunInstant(Action change)
    {
        var previous = _instantMotion;
        _instantMotion = true;
        try { change(); }
        finally { _instantMotion = previous; }
    }

    private bool MotionIsInstant => _instantMotion || !new Windows.UI.ViewManagement.UISettings().AnimationsEnabled;

    /// <param name="targetHeight">The window's height when the tween ends.</param>
    /// <param name="targetWidth">The window's width when the tween ends (default: unchanged).</param>
    /// <param name="morph">
    /// The visible surface the tween draws, when that is not the window (a Refined floating bar is narrower than its
    /// window): it runs from <see cref="SurfaceMorph.FromWidth"/> to <see cref="SurfaceMorph.ToWidth"/> while the window
    /// is allocated once and set to <paramref name="targetWidth"/> x <paramref name="targetHeight"/> at the end.
    /// </param>
    private void AnimateWindowHeight(int targetHeight, TimeSpan duration, Action? onCompleted = null, int? targetWidth = null, SurfaceMorph? morph = null)
    {
        var windowWidth = (int)Math.Round(AppWindow.Size.Width / RasterizationScale);
        var windowEndWidth = targetWidth ?? windowWidth;
        var wasAnimating = _isAnimatingHeight;
        var wasMorphingWidth = wasAnimating && _heightAnimWidthTarget != _heightAnimWidthStart;
        // A morph that interrupts another continues from where the surface is now rather than from its own start.
        var startWidth = morph is { } m ? (wasMorphingWidth ? _heightAnimWidth : m.FromWidth) : windowWidth;
        var endWidth = morph?.ToWidth ?? windowEndWidth;
        var tweenTargetHeight = morph?.ToHeight ?? targetHeight;
        if (morph?.HoldChrome != true) ReleaseChromeHold();
        if (MotionIsInstant || duration == TimeSpan.Zero)
        {
            StopHeightAnimation();
            _animatedSurfaceHeight = targetHeight;
            SetLogicalWindowSize(windowEndWidth, targetHeight);
            onCompleted?.Invoke();
            return;
        }
        // Stop any in-flight animation but DO NOT invoke its onCompleted — that callback
        // belongs to the previous direction (e.g. it would hide OverlayContentBorder when
        // the user starts an EXPAND mid-COLLAPSE, breaking the show/hide toggle).
        if (_isRenderingHeight)
        {
            CompositionTarget.Rendering -= HeightAnimTick;
            _isRenderingHeight = false;
        }
        _heightAnimClock = null;
        _heightAnimCompleted = null; // drop stale callback without invoking it
        _isAnimatingHeight = false;

        var currentHeight = (wasAnimating ? _animatedSurfaceHeight : null) is { } animatedHeight && morph is not null
            ? animatedHeight
            : morph?.FromHeight ?? _animatedSurfaceHeight ?? AppWindow.Size.Height / RasterizationScale;
        if (Math.Abs(currentHeight - tweenTargetHeight) < 0.5 && endWidth == startWidth)
        {
            _animatedSurfaceHeight = targetHeight;
            SetLogicalWindowSize(windowEndWidth, targetHeight);
            onCompleted?.Invoke();
            return;
        }

        _heightAnimStart = currentHeight;
        _heightAnimTarget = tweenTargetHeight;
        _heightAnimWindowWidth = windowEndWidth;
        _heightAnimWindowHeight = targetHeight;
        // Snapshot the width at the START of the animation so concurrent resize
        // events (e.g. bar minimize firing mid-tween) can't be undone by a tick
        // that reads back a stale AppWindow.Size.Width.
        _heightAnimWidth = startWidth;
        _heightAnimWidthStart = startWidth;
        _heightAnimWidthTarget = endWidth;
        _heightAnimDuration = duration;
        _heightAnimCompleted = onCompleted;
        // Start the clock on the first rendered tick so Frame-0 XAML layout cost does not
        // consume the initial 50-90ms of the tween and cause a visible jump.
        _heightAnimFirstTickPending = true;
        _heightAnimClock = System.Diagnostics.Stopwatch.StartNew();
        _isAnimatingHeight = true;
        _animatedSurfaceHeight = currentHeight;

        // Allocate the outer viewport ONCE at the larger of start/target bounds so we never
        // invoke synchronous Win32 AppWindow.MoveAndResize per frame during the animation.
        var viewportWidth = Math.Max(Math.Max(startWidth, endWidth), Math.Max(windowWidth, windowEndWidth));
        var viewportHeight = Math.Max(targetHeight, (int)Math.Round(AppWindow.Size.Height / RasterizationScale));
        _heightAnimViewport = viewportHeight;
        // The surface is centred in the viewport from the first frame (pinned just below), so a grow must not
        // show the old, left-anchored layout for a frame first.
        ResizeKeepingCenteredContent(viewportWidth, viewportHeight);
        MainContainer.VerticalAlignment = VerticalAlignment.Top;
        MainContainer.Height = currentHeight;
        if (_heightAnimWidthTarget != _heightAnimWidthStart)
        {
            MainContainer.HorizontalAlignment = HorizontalAlignment.Center;
            MainContainer.Width = startWidth;
            // In Classic layout, pin ExpandedBar to full target width during width morph so inner
            // CrispBorder capsules do not re-measure and re-allocate 2x VisualSurfaces on every frame.
            // Refined layout already auto-sizes ExpandedBar centered with BarSpacerColumn = Auto.
            if (!IsFloatingPill)
                ExpandedBar.Width = Math.Max(startWidth, endWidth);
        }

        _isRenderingHeight = true;
        CompositionTarget.Rendering += HeightAnimTick;
    }

    private bool _heightAnimFirstTickPending;

    private void HeightAnimTick(object? sender, object e)
    {
        if (_closed || _heightAnimClock is null)
        {
            StopHeightAnimation();
            return;
        }

        if (_growPending) return; // the window is still growing under a hidden root (ResizeKeepingCenteredContent)

        if (_heightAnimFirstTickPending)
        {
            _heightAnimFirstTickPending = false;
            _heightAnimClock.Restart();
        }

        var t = Math.Min(1.0, _heightAnimClock.Elapsed.TotalMilliseconds / _heightAnimDuration.TotalMilliseconds);
        // Ease-out cubic — approximates the slope of macOS spring(0.4, 0.8).
        var eased = OverlayMotionPolicy.SurfaceProgress(t);
        var current = _heightAnimStart + (_heightAnimTarget - _heightAnimStart) * eased;
        _animatedSurfaceHeight = current;
        MainContainer.Height = current;
        if (_heightAnimWidthTarget != _heightAnimWidthStart)
        {
            // Width rides the same curve and clock without Win32 MoveAndResize churn.
            var w = _heightAnimWidthStart + (_heightAnimWidthTarget - _heightAnimWidthStart) * eased;
            _heightAnimWidth = (int)Math.Round(w);
            MainContainer.Width = w;
        }
        ApplyPanelCornerRadius(CurrentCornerRadius);

        // A shrinking surface spends its last 120 ms crawling the final pixels (the ease-out tail). The window
        // resize that ends it clears the window's surface for a frame, so do it as soon as the capsule is within
        // 24 px, while the content is still just empty glass, and let the pill arrive afterwards (BarMorph). The
        // few pixels left snap inside that blank frame, so nothing is seen to jump.
        var settledEarly = _heightAnimWidthTarget < _heightAnimWidthStart
            && _heightAnimWindowWidth == _heightAnimWidthTarget
            && Math.Abs(MainContainer.Width - _heightAnimWidthTarget) <= 24
            && Math.Abs(current - _heightAnimTarget) <= 2;
        if (t >= 1.0 || settledEarly)
        {
            if (settledEarly && t < 1.0)
            {
                MainContainer.Width = _heightAnimWidthTarget;
                MainContainer.Height = _heightAnimTarget;
            }
            _heightAnimWidth = _heightAnimWindowWidth;
            // Shrink the HWND while the surface is still pinned to its final size and centred, holding the
            // content where it is on screen until XAML has re-centred it (see ResizeKeepingCenteredContent).
            // Releasing the pins first (the old order) left the pill clipped away for a frame and back late.
            ResizeKeepingCenteredContent(_heightAnimWindowWidth, _heightAnimWindowHeight);
            StopHeightAnimation(invokeCompleted: true);
            BarSurfaceSettled();
            _animatedSurfaceHeight = null;
            ApplyPanelCornerRadius(CurrentCornerRadius);
        }
    }

    private bool _isRenderingHeight;

    private int _heightAnimWindowWidth;
    private int _heightAnimWindowHeight;

    private void StopHeightAnimation(bool invokeCompleted = false)
    {
        ReleaseChromeHold();
        if (_isRenderingHeight)
        {
            CompositionTarget.Rendering -= HeightAnimTick;
            _isRenderingHeight = false;
        }
        MainContainer.ClearValue(FrameworkElement.HeightProperty);
        MainContainer.ClearValue(FrameworkElement.WidthProperty);
        MainContainer.ClearValue(FrameworkElement.HorizontalAlignmentProperty);
        MainContainer.ClearValue(FrameworkElement.VerticalAlignmentProperty);
        var widthMorphed = _heightAnimWidthTarget != _heightAnimWidthStart;
        ExpandedBar.ClearValue(FrameworkElement.WidthProperty);
        _heightAnimClock = null;
        _isAnimatingHeight = false;
        var done = _heightAnimCompleted;
        _heightAnimCompleted = null;
        if (invokeCompleted)
            done?.Invoke();
        if (widthMorphed)
            InvalidateBarFit();
    }

    private void FollowUpBorder_Loaded(object sender, RoutedEventArgs e)
    {
        // macOS: silence coach fades in with .transition(.opacity.combined(with: .move(edge: .bottom)))
        AnimationHelper.FadeIn(FollowUpBorder, TimeSpan.FromMilliseconds(400), slideUpPx: 8);
    }


    private static void RevealOverlayElement(UIElement element, bool arrivingRow = false)
    {
        if (!new Windows.UI.ViewManagement.UISettings().AnimationsEnabled) return;
        Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.SetIsTranslationEnabled(element, true);
        var visual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(element);
        var compositor = visual.Compositor;
        var easing = compositor.CreateCubicBezierEasingFunction(new System.Numerics.Vector2(0.22f, 1), new System.Numerics.Vector2(0.36f, 1));
        var translation = compositor.CreateScalarKeyFrameAnimation();
        translation.InsertKeyFrame(0, arrivingRow ? -8 : 8);
        translation.InsertKeyFrame(1, 0, easing);
        translation.Duration = TimeSpan.FromMilliseconds(arrivingRow ? 280 : 400);
        translation.DelayTime = TimeSpan.FromMilliseconds(arrivingRow ? 80 : 0);
        var opacity = compositor.CreateScalarKeyFrameAnimation();
        opacity.InsertKeyFrame(0, 0);
        opacity.InsertKeyFrame(1, 1, easing);
        opacity.Duration = translation.Duration;
        opacity.DelayTime = translation.DelayTime;
        visual.StartAnimation("Translation.Y", translation);
        visual.StartAnimation("Opacity", opacity);
    }

}
