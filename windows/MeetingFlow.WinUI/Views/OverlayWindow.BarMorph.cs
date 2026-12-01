using System;
using MeetingFlow.WinUI.Services;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Hosting;

namespace MeetingFlow.WinUI.Views;

/// <summary>
/// The control bar and the minimized pill trade places as one surface (macOS ControlBarView:
/// <c>Group { if isMinimized { minimizedBar } else { expandedBar } }.animation(surface)</c>, a cross-fade
/// inside the morphing glass).
/// </summary>
/// <remarks>
/// Visibility used to be a binding, so the old bar vanished and the new one appeared on the first frame.
/// The pill was laid out stretched across the still-wide surface and flew inward as it shrank, and a
/// second fade plus scale pulse on top of that read as a flash. Here both bars stay in the tree for the
/// length of the resize, each pinned at its own natural size and centred (so neither reflows against the
/// moving edge; the surface's clip does the cropping), and they cross-fade in sequence: the outgoing bar
/// leaves while the surface is still big, the incoming one arrives once it has nearly settled.
/// </remarks>
public sealed partial class OverlayWindow
{
    private const int BarFadeOutMs = 100;
    private const int BarFadeInDelayMs = 90;

    /// <summary>The bar currently presented: null until first applied, then the minimized flag it was last set to.</summary>
    private bool? _barPresenceMinimized;
    private double _lastExpandedBarWidth;
    private int _barCrossfadeToken;

    /// <summary>
    /// The visible surface a width tween draws when it is not the whole window. A Refined floating bar is its own
    /// capsule, narrower than the window around it, so the morph runs between the capsule's size and the pill's while
    /// the window is resized once, around it.
    /// </summary>
    private readonly record struct SurfaceMorph(int FromWidth, int FromHeight, int ToWidth, int ToHeight, bool HoldChrome = false);

    /// <summary>
    /// While a Refined bar grows out of the pill, the container (not the bar's own capsule) is the surface that
    /// grows, and it is also the shape the glass is masked to. The floating chrome therefore waits until the tween
    /// ends: the bar's own capsule is hidden, the container's layers show, and the acrylic mask follows the tween.
    /// </summary>
    private bool _chromeHeld;

    private void HoldContainerChrome()
    {
        if (_chromeHeld) return;
        _chromeHeld = true;
        UpdateChromeLayerMargins(false);
        WindowHelper.SetShapedBackdropFloating(this, false, 0, default);
        ExpandedBar.Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(Microsoft.UI.Colors.Transparent);
        ExpandedBar.BorderThickness = new Thickness(0);
    }

    private void ReleaseChromeHold()
    {
        if (!_chromeHeld) return;
        _chromeHeld = false;
        ApplyFloatingPill();
    }

    /// <summary>How wide the floating bar is at rest, measured (its state may have changed while it was a pill).</summary>
    private int MeasureFloatingBarWidth()
    {
        ExpandedBar.Measure(new Windows.Foundation.Size(double.PositiveInfinity, double.PositiveInfinity));
        var measured = ExpandedBar.DesiredSize.Width;
        return (int)Math.Ceiling(measured > 0 ? measured : _lastExpandedBarWidth);
    }

    private bool _islandShiftPending;
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _islandShiftTimer;

    /// <summary>
    /// Resizes the HWND around a centred surface without the one-to-two frame glitch a plain resize shows.
    /// </summary>
    /// <remarks>
    /// The window changes size immediately, but XAML only learns the new root size a frame or two later
    /// (measured: <c>AppWindow.Size</c> is already 68 while <c>RootGrid.ActualWidth</c> still reads 640 and
    /// <c>UpdateLayout()</c> does not help). For those frames the content sits at its old island x: a
    /// grow draws the pill against the left edge before it jumps to the middle (seen on screen as the logo
    /// at the window's left edge for one sample); a shrink clears the window's surface for a frame, which
    /// <see cref="BarSurfaceSettled"/> schedules around. Neither can be made atomic with a translation,
    /// so the grow hides the root for that frame and shows it again in the layout pass that re-centres it.
    /// </remarks>
    private void ResizeKeepingCenteredContent(int width, int height)
    {
        var oldWidth = AppWindow.Size.Width / RasterizationScale;
        var grows = width - oldWidth > 0.5;
        if (!grows || _compositor is null)
        {
            // A shrink needs nothing here: the window blanks whatever was in it anyway (see BarSurfaceSettled).
            _growToken++; // a grow this one replaces must not run, nor keep the tween waiting
            _growPending = false;
            SetLogicalWindowSize(width, height);
            return;
        }

        // Hide the stale layout first, let that reach the compositor, and only then grow the window: set after the
        // resize (and a composition translation likewise) it lands a frame late, so the pill showed against the
        // window's left edge for a frame before it jumped to the middle. The tween waits for the grow.
        ElementCompositionPreview.GetElementVisual(RootGrid).Opacity = 0f;
        _islandShiftPending = true;
        _growPending = true;
        var token = ++_growToken;
        // XAML normally restores it from RootGrid.SizeChanged; this covers a layout that never reports one.
        _islandShiftTimer ??= CreateIslandShiftTimer();
        _islandShiftTimer.Stop();
        _islandShiftTimer.Interval = TimeSpan.FromMilliseconds(400);
        _islandShiftTimer.Start();

        void Grow()
        {
            if (_closed || token != _growToken) return;
            SetLogicalWindowSize(width, height);
            _growPending = false;
            _heightAnimFirstTickPending = true; // the tween's clock starts once the window is ready
        }

        try
        {
            _compositor.RequestCommitAsync().Completed = (_, _) => DispatcherQueue.TryEnqueue(Grow);
        }
        catch
        {
            Grow();
        }
    }

    private bool _growPending;
    private int _growToken;

    private Microsoft.UI.Dispatching.DispatcherQueueTimer CreateIslandShiftTimer()
    {
        var timer = DispatcherQueue.CreateTimer();
        timer.Interval = TimeSpan.FromMilliseconds(400);
        timer.IsRepeating = false;
        timer.Tick += (_, _) => { if (_growPending) _growToken++; _growPending = false; ClearIslandShift(); };
        return timer;
    }

    private void ClearIslandShift()
    {
        if (!_islandShiftPending) return;
        _islandShiftPending = false;
        _islandShiftTimer?.Stop();
        ElementCompositionPreview.GetElementVisual(RootGrid).Opacity = 1f;
    }

    private void InitializeBarPresence()
    {
        RootGrid.SizeChanged += (_, _) => ClearIslandShift();
        ExpandedBar.SizeChanged += (_, e) =>
        {
            // The width the bar has at rest is what the minimize cross-fade pins it to while it fades out.
            if (_barPresenceMinimized != true && e.NewSize.Width > 0)
                _lastExpandedBarWidth = e.NewSize.Width;
        };
        SyncBarPresence();
    }

    /// <summary>Shows the bar the view model asks for; animates only when it is a change from one already on screen.</summary>
    private void SyncBarPresence()
    {
        var minimized = ViewModel.IsBarMinimized;
        if (_barPresenceMinimized == minimized) return;

        var animate = _barPresenceMinimized.HasValue && !_closed && _compositor is not null && !MotionIsInstant;
        _barPresenceMinimized = minimized;
        if (animate) StartBarCrossfade(minimized);
        else SetBarPresenceInstant(minimized);
    }

    private void SetBarPresenceInstant(bool minimized)
    {
        _barCrossfadeToken++;
        ResetBarVisual(ExpandedBar);
        ResetBarVisual(MinimizedBar);
        ExpandedBar.Visibility = minimized ? Visibility.Collapsed : Visibility.Visible;
        MinimizedBar.Visibility = minimized ? Visibility.Visible : Visibility.Collapsed;
        ReleaseBarPins();
    }

    private void StartBarCrossfade(bool toMinimized)
    {
        FrameworkElement outgoing = toMinimized ? ExpandedBar : MinimizedBar;
        FrameworkElement incoming = toMinimized ? MinimizedBar : ExpandedBar;
        var outgoingVisual = ElementCompositionPreview.GetElementVisual(outgoing);
        var incomingVisual = ElementCompositionPreview.GetElementVisual(incoming);
        outgoingVisual.StopAnimation("Opacity");
        incomingVisual.StopAnimation("Opacity");

        // Where each one stands right now, so reversing mid-fade continues from there instead of popping.
        var outgoingFrom = outgoing.Visibility == Visibility.Visible ? outgoingVisual.Opacity : 1f;
        var incomingFrom = incoming.Visibility == Visibility.Visible ? incomingVisual.Opacity : 0f;

        PinBarsForCrossfade(toMinimized);
        outgoing.Visibility = Visibility.Visible;
        incoming.Visibility = Visibility.Visible;

        var token = ++_barCrossfadeToken;
        var compositor = incomingVisual.Compositor;
        var ease = compositor.CreateCubicBezierEasingFunction(new System.Numerics.Vector2(0.22f, 1f), new System.Numerics.Vector2(0.36f, 1f));
        var total = TimeSpan.FromMilliseconds(OverlayMotionPolicy.FastMs);

        // Shrinking: the bar leaves while the surface is still wide and the pill arrives once it has nearly settled.
        // Growing: the surface opens fast, so the bar starts arriving early instead of leaving a hollow capsule.
        var fadeOutMs = toMinimized ? BarFadeOutMs : 70;
        var fadeInDelayMs = toMinimized ? BarFadeInDelayMs : 50;

        var fadeOut = compositor.CreateScalarKeyFrameAnimation();
        fadeOut.InsertKeyFrame(0f, outgoingFrom);
        fadeOut.InsertKeyFrame(1f, 0f, ease);
        fadeOut.Duration = TimeSpan.FromMilliseconds(fadeOutMs);

        outgoingVisual.StartAnimation("Opacity", fadeOut);
        incomingVisual.Opacity = incomingFrom;

        void StartIncoming(TimeSpan delay, TimeSpan duration)
        {
            if (_closed || token != _barCrossfadeToken) return;
            var fadeIn = compositor.CreateScalarKeyFrameAnimation();
            fadeIn.InsertKeyFrame(0f, incomingFrom);
            fadeIn.InsertKeyFrame(1f, 1f, ease);
            fadeIn.DelayTime = delay;
            fadeIn.DelayBehavior = AnimationDelayBehavior.SetInitialValueBeforeDelay;
            fadeIn.Duration = duration;

            var batch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
            incomingVisual.StartAnimation("Opacity", fadeIn);
            batch.End();
            batch.Completed += (_, _) =>
            {
                // Enqueue so the XAML tree is touched on the UI thread, and drop a fade a newer toggle replaced.
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_closed || token != _barCrossfadeToken) return;
                    FinishBarCrossfade(toMinimized);
                });
            };
        }

        if (!toMinimized)
        {
            StartIncoming(TimeSpan.FromMilliseconds(fadeInDelayMs), total - TimeSpan.FromMilliseconds(fadeInDelayMs));
            return;
        }

        // The pill waits for the window to finish shrinking (the resize blanks the surface for a frame, which
        // should land on empty glass, not on the pill). BarSurfaceSettled starts it; the timer is the net for a
        // resize that never reports one.
        var arrive = TimeSpan.FromMilliseconds(110);
        _startIncomingFade = () => StartIncoming(TimeSpan.Zero, arrive);
        _barFallbackTimer ??= CreateBarFallbackTimer();
        _barFallbackTimer.Stop();
        _barFallbackTimer.Start();
    }

    private Action? _startIncomingFade;
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _barFallbackTimer;

    private Microsoft.UI.Dispatching.DispatcherQueueTimer CreateBarFallbackTimer()
    {
        var timer = DispatcherQueue.CreateTimer();
        timer.Interval = TimeSpan.FromMilliseconds(OverlayMotionPolicy.FastMs + 60);
        timer.IsRepeating = false;
        timer.Tick += (_, _) => ReleaseIncomingFade(0);
        return timer;
    }

    /// <summary>The surface has reached its final size and the window has been resized to it.</summary>
    private void BarSurfaceSettled()
    {
        if (_startIncomingFade is null) return;
        // Two frames: the one the resize blanks and the one XAML repaints in.
        ReleaseIncomingFade(34);
    }

    private void ReleaseIncomingFade(int afterMs)
    {
        var start = _startIncomingFade;
        _startIncomingFade = null;
        _barFallbackTimer?.Stop();
        if (start is null) return;
        if (afterMs <= 0) { start(); return; }
        var timer = DispatcherQueue.CreateTimer();
        timer.Interval = TimeSpan.FromMilliseconds(afterMs);
        timer.IsRepeating = false;
        timer.Tick += (_, _) => start();
        timer.Start();
    }

    private void FinishBarCrossfade(bool minimized)
    {
        // The pins stay until the surface itself has stopped moving; SetBarPresenceInstant releases them
        // immediately, which is right here too (the fade was timed to the same 280 ms as the resize).
        SetBarPresenceInstant(minimized);
    }

    /// <summary>
    /// Fixes the outgoing and incoming bars at their natural widths, centred, so the moving surface edge crops them
    /// rather than squeezing them. Runs after the chrome switch (which resets the bar's alignment).
    /// </summary>
    private void PinBarsForCrossfade(bool toMinimized)
    {
        // The pill is as wide as it will be (arriving) or as wide as it is (leaving), whichever applies.
        MinimizedBar.Width = toMinimized || MinimizedBar.ActualWidth <= 0 ? MinimizedBarWidth : MinimizedBar.ActualWidth;
        MinimizedBar.HorizontalAlignment = HorizontalAlignment.Center;
        // Only the leaving bar is pinned. An arriving bar is already sized by its chrome (a floating pill hugs its
        // buttons) or by the width tween (Classic), and is cropped by the growing surface exactly as before.
        if (toMinimized && _lastExpandedBarWidth > 0)
        {
            ExpandedBar.Width = _lastExpandedBarWidth;
            ExpandedBar.HorizontalAlignment = HorizontalAlignment.Center;
            _expandedBarPinned = true;
        }
    }

    private void ReleaseBarPins()
    {
        MinimizedBar.ClearValue(FrameworkElement.WidthProperty);
        MinimizedBar.ClearValue(FrameworkElement.HorizontalAlignmentProperty);
        if (!_expandedBarPinned) return;
        _expandedBarPinned = false;
        // Put back what the chrome would have set: centred as a floating pill, stretched in Classic.
        ExpandedBar.ClearValue(FrameworkElement.WidthProperty);
        if (IsFloatingPill) ExpandedBar.HorizontalAlignment = HorizontalAlignment.Center;
        else ExpandedBar.ClearValue(FrameworkElement.HorizontalAlignmentProperty);
    }

    private bool _expandedBarPinned;

    private static void ResetBarVisual(FrameworkElement bar)
    {
        var visual = ElementCompositionPreview.GetElementVisual(bar);
        visual.StopAnimation("Opacity");
        visual.Opacity = 1f;
        visual.StopAnimation("Scale");
        visual.Scale = System.Numerics.Vector3.One;
    }
}
