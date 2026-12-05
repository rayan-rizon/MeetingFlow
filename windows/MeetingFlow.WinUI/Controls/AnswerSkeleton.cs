using System;
using System.Collections.Generic;
using System.Numerics;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using MeetingFlow.WinUI.Services;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Placeholder lines shaped like the answer that is about to appear (macOS AnswerSkeleton): three capsules at
/// 100 / 90 / 62 percent of the width, sized to the answer font so the hand-over to real text barely moves the
/// card, each with a highlight sweeping across it every 1.4 s, a beat apart from top to bottom. Reduce Motion
/// keeps the quiet capsules and drops the sweep.
/// </summary>
public sealed class AnswerSkeleton : ContentControl
{
    private static readonly double[] Widths = { 1.0, 0.9, 0.62 };
    private const byte BaseAlpha = 0x1A;  // tint 0.10
    private const byte SweepAlpha = 0x38; // tint 0.22

    public static readonly DependencyProperty ResponseFontSizeProperty = DependencyProperty.Register(
        nameof(ResponseFontSize), typeof(double), typeof(AnswerSkeleton), new PropertyMetadata(13.0, (d, _) => ((AnswerSkeleton)d).Rebuild()));
    public double ResponseFontSize { get => (double)GetValue(ResponseFontSizeProperty); set => SetValue(ResponseFontSizeProperty, value); }

    private readonly StackPanel _lines = new();
    private readonly List<(Grid Line, Border Sweep, double Fraction)> _parts = new();
    private bool _running;
    private double _width;

    public AnswerSkeleton()
    {
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        IsTabStop = false;
        Content = _lines;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAccessibilityView(this, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
        SizeChanged += (_, e) =>
        {
            if (Math.Abs(e.NewSize.Width - _width) < 0.5) return;
            _width = e.NewSize.Width;
            Layout();
        };
        Rebuild();
    }

    private static Color Tint(byte alpha)
    {
        var color = Color.FromArgb(0xFF, 0x7D, 0xD3, 0xFC);
        if (Application.Current.Resources.TryGetValue("StatusInfo", out var resource) && resource is SolidColorBrush brush)
            color = brush.Color;
        return Color.FromArgb(alpha, color.R, color.G, color.B);
    }

    private void Rebuild()
    {
        var size = Math.Max(8, ResponseFontSize);
        var height = size * 0.7;
        _lines.Spacing = size * 0.55;
        _lines.Children.Clear();
        _parts.Clear();
        foreach (var fraction in Widths)
        {
            var sweep = new Border
            {
                HorizontalAlignment = HorizontalAlignment.Left,
                Opacity = 0,
                Background = new LinearGradientBrush
                {
                    StartPoint = new Windows.Foundation.Point(0, 0),
                    EndPoint = new Windows.Foundation.Point(1, 0),
                    GradientStops =
                    {
                        new GradientStop { Color = Tint(0), Offset = 0 },
                        new GradientStop { Color = Tint(SweepAlpha), Offset = 0.5 },
                        new GradientStop { Color = Tint(0), Offset = 1 },
                    },
                },
            };
            var line = new Grid
            {
                Height = height,
                HorizontalAlignment = HorizontalAlignment.Left,
                Background = new SolidColorBrush(Tint(BaseAlpha)),
                CornerRadius = new CornerRadius(height / 2),
            };
            line.Children.Add(sweep);
            _lines.Children.Add(line);
            _parts.Add((line, sweep, fraction));
        }
        Layout();
    }

    private void Layout()
    {
        if (_width <= 0) return;
        var height = Math.Max(8, ResponseFontSize) * 0.7;
        foreach (var (line, sweep, fraction) in _parts)
        {
            var width = _width * fraction;
            line.Width = width;
            sweep.Width = width * 0.45;
            ClipToCapsule(line, width, height);
        }
        if (_running) Start();
    }

    private static void ClipToCapsule(Grid line, double width, double height)
    {
        var visual = ElementCompositionPreview.GetElementVisual(line);
        var compositor = visual.Compositor;
        var geometry = compositor.CreateRoundedRectangleGeometry();
        geometry.Size = new Vector2((float)width, (float)height);
        geometry.CornerRadius = new Vector2((float)(height / 2));
        visual.Clip = compositor.CreateGeometricClip(geometry);
    }

    /// <summary>Start or stop the sweep. Safe to call before the control has a width: it starts on first layout.</summary>
    public void SetRunning(bool running)
    {
        _running = running;
        if (running) Start(); else Stop();
    }

    private void Start()
    {
        Stop();
        if (_width <= 0 || AnimationHelper.ReducedMotion) return;
        var period = TimeSpan.FromSeconds(OverlayMotionPolicy.SkeletonPeriodSeconds);
        for (var position = 0; position < _parts.Count; position++)
        {
            var (line, sweep, fraction) = _parts[position];
            var width = (float)(_width * fraction);
            ElementCompositionPreview.SetIsTranslationEnabled(sweep, true);
            var visual = ElementCompositionPreview.GetElementVisual(sweep);
            var compositor = visual.Compositor;
            var linear = compositor.CreateLinearEasingFunction();
            // The band starts a full band-width left of the capsule and ends at its right edge (macOS offset math).
            var move = compositor.CreateVector3KeyFrameAnimation();
            move.InsertKeyFrame(0, new Vector3(-width * 0.45f, 0, 0));
            move.InsertKeyFrame(1, new Vector3(width, 0, 0), linear);
            move.Duration = period;
            move.DelayTime = TimeSpan.FromSeconds(position * OverlayMotionPolicy.SkeletonLineStaggerSeconds * OverlayMotionPolicy.SkeletonPeriodSeconds);
            move.DelayBehavior = AnimationDelayBehavior.SetInitialValueBeforeDelay;
            move.IterationBehavior = AnimationIterationBehavior.Forever;
            sweep.Opacity = 1;
            visual.StartAnimation("Translation", move);
        }
    }

    private void Stop()
    {
        foreach (var (_, sweep, _) in _parts)
        {
            // Stop can run before Start ever enabled Translation on this band.
            ElementCompositionPreview.SetIsTranslationEnabled(sweep, true);
            var visual = ElementCompositionPreview.GetElementVisual(sweep);
            visual.StopAnimation("Translation");
            sweep.Opacity = 0;
        }
    }
}
