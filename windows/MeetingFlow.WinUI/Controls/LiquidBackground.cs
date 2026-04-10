using System;
using Windows.Foundation;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Shapes;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Organic floating blob background matching macOS LiquidBackground.swift.
/// Uses XAML-based approach with Canvas and Storyboard animations.
/// </summary>
public sealed class LiquidBackground : Canvas
{
    private readonly System.Collections.Generic.List<Ellipse> _blobs = new();
    private readonly System.Collections.Generic.List<Storyboard> _animations = new();

    public enum LiquidStyleEnum
    {
        Onboarding,
        Overlay
    }

    public static readonly DependencyProperty LiquidStyleProperty =
        DependencyProperty.Register(nameof(LiquidStyle), typeof(LiquidStyleEnum), typeof(LiquidBackground),
            new PropertyMetadata(LiquidStyleEnum.Onboarding, OnStyleChanged));

    public LiquidStyleEnum LiquidStyle
    {
        get => (LiquidStyleEnum)GetValue(LiquidStyleProperty);
        set => SetValue(LiquidStyleProperty, value);
    }

    public LiquidBackground()
    {
        Loaded += OnLoaded;
        Unloaded += OnUnloaded;
        SizeChanged += OnSizeChanged;
        IsHitTestVisible = false;
    }

    private void OnLoaded(object sender, RoutedEventArgs e)
    {
        CreateBlobs();
    }

    private void OnUnloaded(object sender, RoutedEventArgs e)
    {
        StopAnimations();
        Children.Clear();
        _blobs.Clear();
        _animations.Clear();
    }

    private void OnSizeChanged(object sender, SizeChangedEventArgs e)
    {
        if (e.PreviousSize.Width == 0 || e.PreviousSize.Height == 0)
            return;

        StopAnimations();
        Children.Clear();
        _blobs.Clear();
        _animations.Clear();
        CreateBlobs();
    }

    private static void OnStyleChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is LiquidBackground background)
        {
            background.StopAnimations();
            background.Children.Clear();
            background._blobs.Clear();
            background._animations.Clear();
            background.CreateBlobs();
        }
    }

    private void CreateBlobs()
    {
        if (ActualWidth < 1 || ActualHeight < 1) return;

        var blobs = LiquidStyle == LiquidStyleEnum.Onboarding
            ? GetOnboardingBlobs()
            : GetOverlayBlobs();

        foreach (var blob in blobs)
        {
            var ellipse = new Ellipse
            {
                Width = blob.Radius * 2,
                Height = blob.Radius * 2,
                Opacity = blob.Opacity,
                IsHitTestVisible = false
            };

            // Create radial gradient brush for the blob
            var brush = new RadialGradientBrush
            {
                Center = new Point(0.5, 0.5),
                RadiusX = 0.5,
                RadiusY = 0.5,
                GradientStops =
                {
                    new GradientStop { Color = blob.Color, Offset = 0.0 },
                    new GradientStop { Color = Windows.UI.Color.FromArgb(0, 0, 0, 0), Offset = 1.0 }
                }
            };

            ellipse.Fill = brush;

            // Apply blur effect via Win2D-style opacity falloff (simulated with gradient)
            // Set initial position
            Canvas.SetLeft(ellipse, blob.BaseX - blob.Radius);
            Canvas.SetTop(ellipse, blob.BaseY - blob.Radius);

            Children.Add(ellipse);
            _blobs.Add(ellipse);

            // Create floating animation
            var storyboard = CreateFloatAnimation(ellipse, blob);
            storyboard.Begin();
            _animations.Add(storyboard);
        }
    }

    private Storyboard CreateFloatAnimation(Ellipse ellipse, BlobConfig blob)
    {
        var storyboard = new Storyboard();

        // X animation
        var xAnim = new DoubleAnimation
        {
            From = blob.BaseX - blob.Radius,
            To = blob.BaseX - blob.Radius + Math.Sin(blob.Phase) * blob.Amplitude,
            Duration = TimeSpan.FromSeconds(blob.Duration / 2),
            AutoReverse = true,
            RepeatBehavior = RepeatBehavior.Forever,
            EasingFunction = new SineEase { EasingMode = EasingMode.EaseInOut }
        };
        Storyboard.SetTarget(xAnim, ellipse);
        Storyboard.SetTargetProperty(xAnim, "(Canvas.Left)");
        storyboard.Children.Add(xAnim);

        // Y animation
        var yAnim = new DoubleAnimation
        {
            From = blob.BaseY - blob.Radius,
            To = blob.BaseY - blob.Radius + Math.Cos(blob.Phase * 0.7) * blob.Amplitude * 0.6,
            Duration = TimeSpan.FromSeconds(blob.Duration / 2 * 0.8), // Slightly different timing
            AutoReverse = true,
            RepeatBehavior = RepeatBehavior.Forever,
            EasingFunction = new SineEase { EasingMode = EasingMode.EaseInOut }
        };
        Storyboard.SetTarget(yAnim, ellipse);
        Storyboard.SetTargetProperty(yAnim, "(Canvas.Top)");
        storyboard.Children.Add(yAnim);

        return storyboard;
    }

    private void StopAnimations()
    {
        foreach (var storyboard in _animations)
        {
            storyboard.Stop();
        }
    }

    private System.Collections.Generic.List<BlobConfig> GetOnboardingBlobs()
    {
        var width = ActualWidth;
        var height = ActualHeight;

        // Match macOS LiquidBackground.swift onboarding blobs
        return new System.Collections.Generic.List<BlobConfig>
        {
            new()
            {
                BaseX = width * 0.12,
                BaseY = height * 0.12,
                Radius = 160,
                Amplitude = 36,
                Phase = 0,
                Duration = 12,
                Opacity = 0.28,
                // Blue-ish: hue 0.54, saturation 0.65, brightness 0.5, opacity 0.28
                Color = Windows.UI.Color.FromArgb(72, 60, 100, 180)
            },
            new()
            {
                BaseX = width * 0.90,
                BaseY = height * 0.85,
                Radius = 180,
                Amplitude = 32,
                Phase = 2.1,
                Duration = 14,
                Opacity = 0.26,
                // Purple-ish: hue 0.76, saturation 0.60, brightness 0.42, opacity 0.26
                Color = Windows.UI.Color.FromArgb(66, 120, 80, 180)
            },
            new()
            {
                BaseX = width * 0.50,
                BaseY = height * 0.93,
                Radius = 130,
                Amplitude = 40,
                Phase = 3.8,
                Duration = 10,
                Opacity = 0.20,
                // Teal-ish: hue 0.60, saturation 0.55, brightness 0.48, opacity 0.20
                Color = Windows.UI.Color.FromArgb(51, 80, 140, 160)
            }
        };
    }

    private System.Collections.Generic.List<BlobConfig> GetOverlayBlobs()
    {
        var width = ActualWidth;
        var height = ActualHeight;

        // Match macOS LiquidBackground.swift overlay blob
        return new System.Collections.Generic.List<BlobConfig>
        {
            new()
            {
                BaseX = width * 0.85,
                BaseY = height * 0.15,
                Radius = 70,
                Amplitude = 16,
                Phase = 0,
                Duration = 16,
                Opacity = 0.06,
                Color = Windows.UI.Color.FromArgb(15, 64, 128, 255) // Blue with low opacity
            }
        };
    }

    private class BlobConfig
    {
        public double BaseX { get; set; }
        public double BaseY { get; set; }
        public double Radius { get; set; }
        public double Amplitude { get; set; }
        public double Phase { get; set; }
        public double Duration { get; set; }
        public double Opacity { get; set; }
        public Windows.UI.Color Color { get; set; }
    }
}
