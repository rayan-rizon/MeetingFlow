using System;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Dot grid overlay matching macOS DotGridOverlay.swift.
/// Creates a subtle grid of dots for visual texture.
/// </summary>
public sealed class DotGridOverlay : Canvas
{
    public static readonly DependencyProperty SpacingProperty =
        DependencyProperty.Register(nameof(Spacing), typeof(double), typeof(DotGridOverlay),
            new PropertyMetadata(26.0, OnPropertyChanged));

    public static readonly DependencyProperty DotSizeProperty =
        DependencyProperty.Register(nameof(DotSize), typeof(double), typeof(DotGridOverlay),
            new PropertyMetadata(1.0, OnPropertyChanged));

    public static readonly DependencyProperty DotOpacityProperty =
        DependencyProperty.Register(nameof(DotOpacity), typeof(double), typeof(DotGridOverlay),
            new PropertyMetadata(0.05, OnPropertyChanged));

    public double Spacing
    {
        get => (double)GetValue(SpacingProperty);
        set => SetValue(SpacingProperty, value);
    }

    public double DotSize
    {
        get => (double)GetValue(DotSizeProperty);
        set => SetValue(DotSizeProperty, value);
    }

    public double DotOpacity
    {
        get => (double)GetValue(DotOpacityProperty);
        set => SetValue(DotOpacityProperty, value);
    }

    public DotGridOverlay()
    {
        Loaded += (_, _) => BuildGrid();
        SizeChanged += (_, _) => BuildGrid();
    }

    private static void OnPropertyChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is DotGridOverlay grid)
            grid.BuildGrid();
    }

    private void BuildGrid()
    {
        Children.Clear();

        if (ActualWidth < 1 || ActualHeight < 1) return;

        var cols = (int)(ActualWidth / Spacing) + 2;
        var rows = (int)(ActualHeight / Spacing) + 2;
        var offset = DotSize / 2;

        var dotBrush = new SolidColorBrush(Microsoft.UI.Colors.White) { Opacity = DotOpacity };

        for (var row = 0; row < rows; row++)
        {
            for (var col = 0; col < cols; col++)
            {
                var dot = new Ellipse
                {
                    Width = DotSize,
                    Height = DotSize,
                    Fill = dotBrush
                };

                var x = col * Spacing - offset;
                var y = row * Spacing - offset;

                Canvas.SetLeft(dot, x);
                Canvas.SetTop(dot, y);

                Children.Add(dot);
            }
        }
    }
}
