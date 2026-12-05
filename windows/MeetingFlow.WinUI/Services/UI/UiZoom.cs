using System;
using System.Runtime.CompilerServices;
using MeetingFlow.WinUI.Controls;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Applies <see cref="UiZoomPolicy"/> to a window: its content is wrapped in a <see cref="ZoomPanel"/>, and
/// <see cref="WindowHelper.GetRasterizationScale"/> reports the display scale times the zoom for that window,
/// so every DIP-to-pixel conversion (window size, position, rounded mask) grows with the content.
/// Set MF_UI_ZOOM to a number (1.0-1.5) to force a zoom, e.g. MF_UI_ZOOM=1 to turn it off.
/// </summary>
public static class UiZoom
{
    private sealed class State
    {
        public required ZoomPanel Panel { get; init; }
        public double Zoom { get; set; } = 1.0;
    }

    private static readonly ConditionalWeakTable<Window, State> States = new();
    private static readonly ConditionalWeakTable<XamlRoot, State> RootStates = new();
    private static readonly ConditionalWeakTable<Flyout, object> PreparedFlyouts = new();
    private static readonly double? Override = UiZoomPolicy.ParseOverride(Environment.GetEnvironmentVariable("MF_UI_ZOOM"));

    /// <summary>Raised after a window's zoom changes (moved to another display, display scale changed).</summary>
    public static event Action<Window>? ZoomChanged;

    /// <summary>The zoom applied to this window's content (1 when it has none).</summary>
    public static double For(Window window) => States.TryGetValue(window, out var state) ? state.Zoom : 1.0;

    /// <summary>Physical pixels per local DIP for content under this XamlRoot (display scale x zoom).</summary>
    public static double ScaleFor(XamlRoot? root)
    {
        if (root is null) return 1.0;
        return root.RasterizationScale * (RootStates.TryGetValue(root, out var state) ? state.Zoom : 1.0);
    }

    /// <summary>The zoom to give a flyout or popup opened from content under this XamlRoot.</summary>
    public static double ZoomFor(XamlRoot? root) =>
        root is not null && RootStates.TryGetValue(root, out var state) ? state.Zoom : 1.0;

    /// <summary>Wraps the window's content in a ZoomPanel and keeps its zoom in step with the display.</summary>
    public static void Attach(Window window)
    {
        if (States.TryGetValue(window, out _) || window.Content is not UIElement content) return;
        var panel = new ZoomPanel();
        window.Content = null;
        panel.Children.Add(content);
        window.Content = panel;
        var state = new State { Panel = panel };
        States.Add(window, state);
        Update(window, state, notify: false);
        panel.Loaded += (_, _) =>
        {
            if (panel.XamlRoot is not { } root) return;
            RootStates.AddOrUpdate(root, state);
            root.Changed += (_, _) => Update(window, state, notify: true);
            PrepareFlyoutsUnder(panel);
        };
        window.AppWindow.Changed += (_, args) =>
        {
            if (args.DidPositionChange) Update(window, state, notify: true);
            if (args.DidSizeChange) RecomposeAfterResize(panel);
        };
    }

    /// <summary>
    /// A window resize clears its surface for a frame. When nothing in the tree changes after that (a bar
    /// that finished its fade before the resize landed), no new frame is composed and the window stays
    /// blank: measured 2 of 13 minimizes showed an empty pill while every element reported opacity 1 at
    /// the right size and place. A one-frame opacity nudge on the root, two frames after the resize,
    /// makes the compositor draw the retained tree again.
    /// </summary>
    private static void RecomposeAfterResize(ZoomPanel panel)
    {
        var visual = ElementCompositionPreview.GetElementVisual(panel);
        var frames = 0;
        void OnRendering(object? sender, object e)
        {
            frames++;
            if (frames == 2) visual.Opacity = 0.999f;
            else if (frames >= 3)
            {
                visual.Opacity = 1f;
                CompositionTarget.Rendering -= OnRendering;
            }
        }
        CompositionTarget.Rendering += OnRendering;
    }

    private static void Update(Window window, State state, bool notify)
    {
        var zoom = Override ?? Compute(window);
        if (Math.Abs(zoom - state.Zoom) < 0.0001 && Math.Abs(state.Panel.Zoom - zoom) < 0.0001) return;
        state.Zoom = zoom;
        state.Panel.Zoom = zoom;
        if (notify) ZoomChanged?.Invoke(window);
    }

    private static double Compute(Window window)
    {
        try
        {
            var dpiScale = WindowHelper.GetDisplayScale(window);
            var area = DisplayArea.GetFromWindowId(window.AppWindow.Id, DisplayAreaFallback.Nearest);
            return UiZoomPolicy.Zoom(dpiScale, area.WorkArea.Width, area.WorkArea.Height);
        }
        catch
        {
            return 1.0;
        }
    }

    /// <summary>
    /// Zooms a content flyout with the window it opens from: its content is wrapped in a ZoomPanel when it
    /// opens. Menus and dialogs are left at Windows' own sizes (their 14px text is already sized for 100%).
    /// </summary>
    public static void Prepare(FlyoutBase? flyoutBase)
    {
        if (flyoutBase is not Flyout flyout || PreparedFlyouts.TryGetValue(flyout, out _)) return;
        PreparedFlyouts.Add(flyout, new object());
        flyout.Opening += (_, _) =>
        {
            var zoom = ZoomFor(flyout.Target?.XamlRoot ?? flyout.XamlRoot);
            if (flyout.Content is ZoomPanel wrapped) { wrapped.Zoom = zoom; return; }
            if (zoom <= 1.0 || flyout.Content is not UIElement content) return;
            flyout.Content = null;
            var panel = new ZoomPanel { Zoom = zoom };
            panel.Children.Add(content);
            flyout.Content = panel;
        };
    }

    private static void PrepareFlyoutsUnder(DependencyObject root)
    {
        var count = VisualTreeHelper.GetChildrenCount(root);
        for (var i = 0; i < count; i++)
        {
            var child = VisualTreeHelper.GetChild(root, i);
            if (child is Button { Flyout: { } flyout }) Prepare(flyout);
            if (child is FrameworkElement element && FlyoutBase.GetAttachedFlyout(element) is { } attached) Prepare(attached);
            PrepareFlyoutsUnder(child);
        }
    }
}
