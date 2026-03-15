using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Shapes;

namespace MeetingFlow.Windows.Controls;

/// <summary>
/// Multi-ring animated status indicator matching macOS PulsingOrb.swift.
/// Provides visual breathing feedback reflecting the app's current state.
/// </summary>
public class PulsingOrb : Canvas
{
    private Ellipse? _outerRing;
    private Ellipse? _middleRing;
    private Ellipse? _coreRing;
    private Storyboard? _breatheStoryboard;

    public enum OrbStateEnum
    {
        Idle,
        Listening,
        Processing,
        Error,
        Offline
    }

    public static readonly DependencyProperty OrbStateProperty =
        DependencyProperty.Register(
            nameof(OrbState),
            typeof(OrbStateEnum),
            typeof(PulsingOrb),
            new PropertyMetadata(OrbStateEnum.Idle, OnOrbStateChanged));

    public OrbStateEnum OrbState
    {
        get => (OrbStateEnum)GetValue(OrbStateProperty);
        set => SetValue(OrbStateProperty, value);
    }

    public static readonly DependencyProperty OrbSizeProperty =
        DependencyProperty.Register(
            nameof(OrbSize),
            typeof(double),
            typeof(PulsingOrb),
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
        if (d is PulsingOrb orb && orb.IsLoaded) orb.ApplyState();
    }

    private static void OnSizeChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is PulsingOrb orb && orb.IsLoaded) orb.Rebuild();
    }

    private void Rebuild()
    {
        Children.Clear();
        var s = OrbSize;
        var totalSize = s * 2.5;

        Width = totalSize;
        Height = totalSize;

        _outerRing = MakeEllipse(totalSize, 0.4);
        _middleRing = MakeEllipse(s * 1.6, 0.3);
        _coreRing = MakeEllipse(s, 1.0);
        _coreRing.Stroke = new SolidColorBrush(Color.FromArgb(64, 255, 255, 255));
        _coreRing.StrokeThickness = 0.5;

        Children.Add(_outerRing);
        Children.Add(_middleRing);
        Children.Add(_coreRing);

        // Center all ellipses
        CenterEllipse(_outerRing, totalSize, totalSize);
        CenterEllipse(_middleRing, s * 1.6, totalSize);
        CenterEllipse(_coreRing, s, totalSize);

        ApplyState();
    }

    private static Ellipse MakeEllipse(double size, double opacity)
    {
        return new Ellipse
        {
            Width = size,
            Height = size,
            Opacity = opacity,
            RenderTransformOrigin = new Point(0.5, 0.5),
            RenderTransform = new ScaleTransform(1, 1)
        };
    }

    private static void CenterEllipse(Ellipse e, double eSize, double containerSize)
    {
        var offset = (containerSize - eSize) / 2;
        SetLeft(e, offset);
        SetTop(e, offset);
    }

    private Color GetColor()
    {
        return OrbState switch
        {
            OrbStateEnum.Idle => Color.FromRgb(128, 128, 128),
            OrbStateEnum.Listening => Color.FromRgb(56, 201, 120),    // Vibrant green (hue 0.36)
            OrbStateEnum.Processing => Color.FromRgb(91, 160, 242),   // Electric blue (hue 0.60)
            OrbStateEnum.Error => Color.FromRgb(230, 92, 92),         // Warm red (hue 0.02)
            OrbStateEnum.Offline => Color.FromRgb(217, 164, 74),      // Amber (hue 0.08)
            _ => Colors.Gray
        };
    }

    private void ApplyState()
    {
        if (_outerRing == null || _middleRing == null || _coreRing == null) return;

        var c = GetColor();

        _outerRing.Fill = new SolidColorBrush(Color.FromArgb(102, c.R, c.G, c.B));
        _middleRing.Fill = new SolidColorBrush(Color.FromArgb(77, c.R, c.G, c.B));
        _coreRing.Fill = new SolidColorBrush(c);
        _coreRing.Effect = new DropShadowEffect
        {
            Color = c,
            BlurRadius = IsAnimating ? 10 : 3,
            ShadowDepth = 0,
            Opacity = 0.8
        };

        if (IsAnimating) StartBreathing(); else StopBreathing();
    }

    private bool IsAnimating => OrbState is OrbStateEnum.Listening or OrbStateEnum.Processing;

    private void StartBreathing()
    {
        StopBreathing();
        _breatheStoryboard = new Storyboard();
        var dur = TimeSpan.FromSeconds(1.4);

        // Outer ring: scale 1→1.3, opacity 0.4→0.15
        AddScale(_outerRing!, 1.0, 1.3, dur);
        AddOpacity(_outerRing!, 0.4, 0.15, dur);

        // Middle ring: scale 1→1.15
        AddScale(_middleRing!, 1.0, 1.15, dur);

        _breatheStoryboard.Begin(this, true);
    }

    private void AddScale(Ellipse target, double from, double to, TimeSpan dur)
    {
        var ease = new SineEase { EasingMode = EasingMode.EaseInOut };
        foreach (var axis in new[] { "ScaleX", "ScaleY" })
        {
            var anim = new DoubleAnimation(from, to, new Duration(dur))
            {
                AutoReverse = true,
                RepeatBehavior = RepeatBehavior.Forever,
                EasingFunction = ease
            };
            Storyboard.SetTarget(anim, target);
            Storyboard.SetTargetProperty(anim,
                new PropertyPath($"(UIElement.RenderTransform).(ScaleTransform.{axis})"));
            _breatheStoryboard!.Children.Add(anim);
        }
    }

    private void AddOpacity(Ellipse target, double from, double to, TimeSpan dur)
    {
        var anim = new DoubleAnimation(from, to, new Duration(dur))
        {
            AutoReverse = true,
            RepeatBehavior = RepeatBehavior.Forever,
            EasingFunction = new SineEase { EasingMode = EasingMode.EaseInOut }
        };
        Storyboard.SetTarget(anim, target);
        Storyboard.SetTargetProperty(anim, new PropertyPath(OpacityProperty));
        _breatheStoryboard!.Children.Add(anim);
    }

    private void StopBreathing()
    {
        _breatheStoryboard?.Stop(this);
        _breatheStoryboard = null;

        if (_outerRing != null)
        {
            _outerRing.RenderTransform = new ScaleTransform(1, 1);
            _outerRing.Opacity = 0.4;
        }
        if (_middleRing != null)
        {
            _middleRing.RenderTransform = new ScaleTransform(1, 1);
        }
    }
}
