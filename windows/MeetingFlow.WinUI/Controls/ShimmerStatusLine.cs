using System;
using System.Numerics;
using Microsoft.UI.Composition;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using MeetingFlow.WinUI.Services;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// The thinking status line (macOS ThinkingStatusLine + ShimmerText): muted text with a bright band sweeping
/// across the glyphs every 1.8 s, so "work is happening" without a spinner. When the phrase changes the old
/// line leaves up by 4 px while the new one rises in from 4 px below, 150 ms ease-in-out. Reduce Motion keeps
/// static secondary text and swaps without travel.
/// </summary>
public sealed class ShimmerStatusLine : ContentControl
{
    public static readonly DependencyProperty TextProperty = DependencyProperty.Register(
        nameof(Text), typeof(string), typeof(ShimmerStatusLine), new PropertyMetadata("", (d, e) => ((ShimmerStatusLine)d).OnTextChanged((string)e.OldValue, (string)e.NewValue)));
    public string Text { get => (string)GetValue(TextProperty); set => SetValue(TextProperty, value); }

    private readonly Grid _root = new() { HorizontalAlignment = HorizontalAlignment.Left };
    private readonly TextBlock _current = Line();
    private readonly TextBlock _outgoing = Line();
    private readonly LinearGradientBrush _currentBrush = Brush();
    private readonly LinearGradientBrush _outgoingBrush = Brush();
    private readonly Microsoft.UI.Xaml.DispatcherTimer _tick = new() { Interval = TimeSpan.FromMilliseconds(33) };
    private Color _secondary = Color.FromArgb(0xFF, 0xA5, 0xA5, 0xB0);
    private Color _primary = Color.FromArgb(0xFF, 0xFF, 0xFF, 0xFF);
    private bool _running;

    public ShimmerStatusLine()
    {
        IsTabStop = false;
        HorizontalContentAlignment = HorizontalAlignment.Left;
        _outgoing.Opacity = 0;
        _root.Children.Add(_outgoing);
        _root.Children.Add(_current);
        Content = _root;
        _tick.Tick += (_, _) => Paint();
        Loaded += (_, _) => { ReadColors(); if (_running) _tick.Start(); Paint(); };
        Unloaded += (_, _) => _tick.Stop();
        ActualThemeChanged += (_, _) => { ReadColors(); Paint(); };
    }

    private static TextBlock Line() => new()
    {
        FontSize = 11,
        FontWeight = FontWeights.Medium,
        HorizontalAlignment = HorizontalAlignment.Left,
        IsHitTestVisible = false,
    };

    private static LinearGradientBrush Brush() => new()
    {
        MappingMode = BrushMappingMode.RelativeToBoundingBox,
        StartPoint = new Windows.Foundation.Point(0, 0),
        EndPoint = new Windows.Foundation.Point(1, 0),
        GradientStops =
        {
            new GradientStop { Offset = 0 },
            new GradientStop { Offset = 0.5 },
            new GradientStop { Offset = 1 },
        },
    };

    private void ReadColors()
    {
        if (Application.Current.Resources.TryGetValue("TextSecondary", out var s) && s is SolidColorBrush secondary) _secondary = secondary.Color;
        if (Application.Current.Resources.TryGetValue("TextPrimary", out var p) && p is SolidColorBrush primary) _primary = primary.Color;
        if (Application.Current.Resources.TryGetValue("RoundedFont", out var f) && f is FontFamily family)
        {
            _current.FontFamily = family;
            _outgoing.FontFamily = family;
        }
    }

    /// <summary>Start or stop the sweep (the status line is only on screen while the answer is being thought about).</summary>
    public void SetRunning(bool running)
    {
        _running = running;
        if (running && IsLoaded && !AnimationHelper.ReducedMotion) _tick.Start();
        else _tick.Stop();
        Paint();
    }

    private void OnTextChanged(string oldText, string newText)
    {
        var hadText = !string.IsNullOrEmpty(oldText);
        _current.Text = newText ?? "";
        if (!hadText || !IsLoaded || AnimationHelper.ReducedMotion)
        {
            Settle(_current);
            _outgoing.Text = "";
            _outgoing.Opacity = 0;
            Paint();
            return;
        }
        _outgoing.Text = oldText;
        Swap(_outgoing, 1, 0, 0, -OverlayMotionPolicy.SwapDistance);
        Swap(_current, 0, 1, OverlayMotionPolicy.SwapDistance, 0);
        Paint();
    }

    private static void Settle(UIElement element)
    {
        // Translation must be enabled before it is touched: stopping it first threw "property not found",
        // which aborted the answer that changed this line.
        ElementCompositionPreview.SetIsTranslationEnabled(element, true);
        var visual = ElementCompositionPreview.GetElementVisual(element);
        visual.StopAnimation("Opacity");
        visual.StopAnimation("Translation");
        visual.Properties.InsertVector3("Translation", Vector3.Zero);
        visual.Opacity = 1;
    }

    /// <summary>One side of the swap: opacity and vertical travel, ease-in-out over the quick token.</summary>
    private static void Swap(UIElement element, float fromOpacity, float toOpacity, float fromY, float toY)
    {
        ElementCompositionPreview.SetIsTranslationEnabled(element, true);
        var visual = ElementCompositionPreview.GetElementVisual(element);
        var compositor = visual.Compositor;
        var ease = compositor.CreateCubicBezierEasingFunction(new Vector2(.42f, 0), new Vector2(.58f, 1));
        var duration = TimeSpan.FromMilliseconds(OverlayMotionPolicy.QuickMs);

        var fade = compositor.CreateScalarKeyFrameAnimation();
        fade.InsertKeyFrame(0, fromOpacity); fade.InsertKeyFrame(1, toOpacity, ease);
        fade.Duration = duration;

        var move = compositor.CreateVector3KeyFrameAnimation();
        move.InsertKeyFrame(0, new Vector3(0, fromY, 0)); move.InsertKeyFrame(1, new Vector3(0, toY, 0), ease);
        move.Duration = duration;

        visual.StopAnimation("Opacity");
        visual.StopAnimation("Translation");
        visual.StartAnimation("Opacity", fade);
        visual.StartAnimation("Translation", move);
    }

    /// <summary>One frame of the sweep: a band max(28, 35 percent of the text) wide, crossing the text once per period.</summary>
    private void Paint()
    {
        var reduced = AnimationHelper.ReducedMotion;
        PaintLine(_current, _currentBrush, reduced);
        PaintLine(_outgoing, _outgoingBrush, reduced);
    }

    private void PaintLine(TextBlock line, LinearGradientBrush brush, bool reduced)
    {
        var width = line.ActualWidth;
        if (reduced || !_running || width <= 1)
        {
            line.Foreground = new SolidColorBrush(_secondary);
            return;
        }
        var period = OverlayMotionPolicy.ShimmerPeriodSeconds;
        var phase = (Environment.TickCount64 / 1000.0 % period) / period;
        var band = OverlayMotionPolicy.ShimmerBandWidth(width);
        var left = OverlayMotionPolicy.ShimmerBandLeft(phase, band, width);
        brush.StartPoint = new Windows.Foundation.Point(left / width, 0);
        brush.EndPoint = new Windows.Foundation.Point((left + band) / width, 0);
        brush.GradientStops[0].Color = _secondary;
        brush.GradientStops[1].Color = _primary;
        brush.GradientStops[2].Color = _secondary;
        line.Foreground = brush;
    }
}
