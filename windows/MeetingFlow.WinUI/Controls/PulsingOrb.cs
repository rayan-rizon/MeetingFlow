using System;
using System.Numerics;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Multi-ring animated status indicator matching macOS PulsingOrb.swift.
/// Uses WinUI 3 Composition animations for smooth breathing effects.
/// </summary>
public sealed class PulsingOrb : Canvas
{
    private Ellipse? _outerRing;
    private Ellipse? _middleRing;
    private Ellipse? _coreRing;

    public enum OrbStateEnum { Idle, Listening, Processing, Error, Offline }

    public static readonly DependencyProperty OrbStateProperty =
        DependencyProperty.Register(nameof(OrbState), typeof(OrbStateEnum), typeof(PulsingOrb),
            new PropertyMetadata(OrbStateEnum.Idle, OnOrbStateChanged));

    public OrbStateEnum OrbState
    {
        get => (OrbStateEnum)GetValue(OrbStateProperty);
        set => SetValue(OrbStateProperty, value);
    }

    public static readonly DependencyProperty OrbSizeProperty =
        DependencyProperty.Register(nameof(OrbSize), typeof(double), typeof(PulsingOrb),
            new PropertyMetadata(10.0, OnSizeChanged));

    public double OrbSize
    {
        get => (double)GetValue(OrbSizeProperty);
        set => SetValue(OrbSizeProperty, value);
    }

    public PulsingOrb()
    {
        Loaded += (_, _) => Rebuild();
        Unloaded += (_, _) => StopBreathing();
    }

    private static void OnOrbStateChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is PulsingOrb orb) orb.UpdateVisual();
    }

    private static void OnSizeChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is PulsingOrb orb) orb.Rebuild();
    }

    private void Rebuild()
    {
        Children.Clear();
        var size = OrbSize;
        Width = size;
        Height = size;

        _outerRing = CreateRing(size, 0.25);
        _middleRing = CreateRing(size * 0.75, 0.45);
        _coreRing = CreateRing(size * 0.5, 1.0);

        CenterRing(_outerRing, size);
        CenterRing(_middleRing, size);
        CenterRing(_coreRing, size);

        Children.Add(_outerRing);
        Children.Add(_middleRing);
        Children.Add(_coreRing);

        UpdateVisual();
    }

    private static Ellipse CreateRing(double diameter, double opacity)
    {
        return new Ellipse
        {
            Width = diameter,
            Height = diameter,
            Opacity = opacity
        };
    }

    private void CenterRing(Ellipse ring, double containerSize)
    {
        var offset = (containerSize - ring.Width) / 2;
        Canvas.SetLeft(ring, offset);
        Canvas.SetTop(ring, offset);
    }

    private void UpdateVisual()
    {
        var (color, shouldAnimate) = OrbState switch
        {
            OrbStateEnum.Listening => (Microsoft.UI.Colors.MediumSeaGreen, true),
            OrbStateEnum.Processing => (Microsoft.UI.Colors.DodgerBlue, true),
            OrbStateEnum.Error => (Microsoft.UI.Colors.Tomato, false),
            OrbStateEnum.Offline => (Microsoft.UI.Colors.Gray, false),
            _ => (Microsoft.UI.Colors.DimGray, false)
        };

        var brush = new SolidColorBrush(color);
        if (_outerRing != null) _outerRing.Fill = brush;
        if (_middleRing != null) _middleRing.Fill = brush;
        if (_coreRing != null) _coreRing.Fill = brush;

        if (shouldAnimate)
            StartBreathing();
        else
            StopBreathing();
    }

    private void StartBreathing()
    {
        if (_coreRing == null) return;

        var visual = ElementCompositionPreview.GetElementVisual(_coreRing);
        var compositor = visual.Compositor;

        visual.CenterPoint = new Vector3((float)(_coreRing.Width / 2), (float)(_coreRing.Height / 2), 0);

        var scaleAnim = compositor.CreateVector3KeyFrameAnimation();
        scaleAnim.InsertKeyFrame(0f, new Vector3(1f, 1f, 1f));
        scaleAnim.InsertKeyFrame(0.5f, new Vector3(1.15f, 1.15f, 1f));
        scaleAnim.InsertKeyFrame(1f, new Vector3(1f, 1f, 1f));
        scaleAnim.Duration = TimeSpan.FromSeconds(1.4);
        scaleAnim.IterationBehavior = AnimationIterationBehavior.Forever;
        visual.StartAnimation("Scale", scaleAnim);

        var opacityAnim = compositor.CreateScalarKeyFrameAnimation();
        opacityAnim.InsertKeyFrame(0f, 0.65f);
        opacityAnim.InsertKeyFrame(0.5f, 1f);
        opacityAnim.InsertKeyFrame(1f, 0.65f);
        opacityAnim.Duration = TimeSpan.FromSeconds(1.4);
        opacityAnim.IterationBehavior = AnimationIterationBehavior.Forever;
        visual.StartAnimation("Opacity", opacityAnim);

        // Outer ring pulse
        if (_outerRing != null)
        {
            var outerVisual = ElementCompositionPreview.GetElementVisual(_outerRing);
            outerVisual.CenterPoint = new Vector3((float)(_outerRing.Width / 2), (float)(_outerRing.Height / 2), 0);
            var outerScale = compositor.CreateVector3KeyFrameAnimation();
            outerScale.InsertKeyFrame(0f, new Vector3(1f, 1f, 1f));
            outerScale.InsertKeyFrame(0.5f, new Vector3(1.08f, 1.08f, 1f));
            outerScale.InsertKeyFrame(1f, new Vector3(1f, 1f, 1f));
            outerScale.Duration = TimeSpan.FromSeconds(1.8);
            outerScale.IterationBehavior = AnimationIterationBehavior.Forever;
            outerVisual.StartAnimation("Scale", outerScale);
        }
    }

    private void StopBreathing()
    {
        StopAnimationOn(_coreRing);
        StopAnimationOn(_outerRing);
        StopAnimationOn(_middleRing);
    }

    private static void StopAnimationOn(UIElement? element)
    {
        if (element == null) return;
        var visual = ElementCompositionPreview.GetElementVisual(element);
        visual.StopAnimation("Scale");
        visual.StopAnimation("Opacity");
        visual.Scale = new Vector3(1f, 1f, 1f);
        visual.Opacity = 1f;
    }
}
