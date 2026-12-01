using System;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Real-time speech delivery quality indicator matching macOS ConfidenceCoachView.swift.
/// Shows a colored ring + actionable tip based on speech confidence score.
/// </summary>
public sealed class ConfidenceCoachView : ContentControl
{
    private readonly Border _border = new();
    public static readonly DependencyProperty ScoreProperty =
        DependencyProperty.Register(nameof(Score), typeof(double), typeof(ConfidenceCoachView),
            new PropertyMetadata(0.0, OnScoreChanged));

    public double Score
    {
        get => (double)GetValue(ScoreProperty);
        set => SetValue(ScoreProperty, value);
    }

    public static readonly DependencyProperty DeliveryStateProperty =
        DependencyProperty.Register(nameof(DeliveryState), typeof(string), typeof(ConfidenceCoachView),
            new PropertyMetadata("good", OnStateChanged));

    public string DeliveryState
    {
        get => (string)GetValue(DeliveryStateProperty);
        set => SetValue(DeliveryStateProperty, value);
    }

    private readonly Ellipse _ring;
    private readonly TextBlock _scoreLabel;
    private readonly TextBlock _tipLabel;

    public ConfidenceCoachView()
    {
        _border.CornerRadius = new CornerRadius(16);
        _border.Padding = new Thickness(10, 6, 10, 6);
        CrispBorder.SetIsOn(_border, true);

        var panel = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 8
        };

        // Confidence ring
        _ring = new Ellipse
        {
            Width = 20,
            Height = 20,
            StrokeThickness = 3,
            Stroke = new SolidColorBrush(Colors.MediumSeaGreen),
            Fill = new SolidColorBrush(Windows.UI.Color.FromArgb(40, 98, 207, 145))
        };

        _scoreLabel = new TextBlock
        {
            FontSize = 12,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            VerticalAlignment = VerticalAlignment.Center
        };

        _tipLabel = new TextBlock
        {
            FontSize = 11,
            VerticalAlignment = VerticalAlignment.Center,
            MaxWidth = 200,
            TextTrimming = TextTrimming.CharacterEllipsis
        };

        panel.Children.Add(_ring);
        panel.Children.Add(_scoreLabel);
        panel.Children.Add(_tipLabel);
        _border.Child = panel;
        Content = _border;
        ApplyThemeBrushes();
        ActualThemeChanged += (_, _) => ApplyThemeBrushes();
    }

    private void ApplyThemeBrushes()
    {
        bool isLight = ActualTheme == ElementTheme.Light;
        _border.Background = new SolidColorBrush(isLight
            ? Windows.UI.Color.FromArgb(16, 0, 0, 0)
            : Windows.UI.Color.FromArgb(30, 255, 255, 255));
        _scoreLabel.Foreground = new SolidColorBrush(isLight
            ? Windows.UI.Color.FromArgb(255, 31, 28, 26)
            : Colors.White);
        _tipLabel.Foreground = new SolidColorBrush(isLight
            ? Windows.UI.Color.FromArgb(190, 31, 28, 26)
            : Windows.UI.Color.FromArgb(180, 255, 255, 255));

        UpdateVisual();
    }

    private static void OnScoreChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is ConfidenceCoachView v) v.UpdateVisual();
    }

    private static void OnStateChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is ConfidenceCoachView v) v.UpdateVisual();
    }

    private void UpdateVisual()
    {
        var score = Math.Clamp(Score, 0, 100);
        _scoreLabel.Text = $"{score:F0}%";

        var (color, tip) = DeliveryState?.ToLowerInvariant() switch
        {
            "toofast" => (Colors.Orange, "Slow down a bit"),
            "monotone" => (Colors.DodgerBlue, "Vary your tone"),
            "tooquiet" => (Colors.Gold, "Speak up slightly"),
            "tooloud" => (Colors.Tomato, "Soften your voice"),
            _ when score >= 80 => (Colors.MediumSeaGreen, "Great delivery!"),
            _ when score >= 60 => (Colors.Gold, "Good, keep going"),
            _ => (Colors.Tomato, "Try to relax and slow down")
        };

        _ring.Stroke = new SolidColorBrush(color);
        _ring.Fill = new SolidColorBrush(Windows.UI.Color.FromArgb(40, color.R, color.G, color.B));
        _scoreLabel.Foreground = new SolidColorBrush(color);
        _tipLabel.Text = tip;
    }
}
