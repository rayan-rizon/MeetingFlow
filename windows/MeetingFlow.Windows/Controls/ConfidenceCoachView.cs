using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace MeetingFlow.Windows.Controls;

/// <summary>
/// Compact overlay widget showing real-time speech delivery quality,
/// matching macOS ConfidenceCoachView.swift.
/// Displays a confidence badge with coaching label when the user is speaking.
/// </summary>
public class ConfidenceCoachView : Border
{
    public static readonly DependencyProperty ScoreLevelProperty =
        DependencyProperty.Register(
            nameof(ScoreLevel),
            typeof(string),
            typeof(ConfidenceCoachView),
            new PropertyMetadata("Excellent", OnPropertyChanged));

    public string ScoreLevel
    {
        get => (string)GetValue(ScoreLevelProperty);
        set => SetValue(ScoreLevelProperty, value);
    }

    public static readonly DependencyProperty TipTextProperty =
        DependencyProperty.Register(
            nameof(TipText),
            typeof(string),
            typeof(ConfidenceCoachView),
            new PropertyMetadata(null, OnPropertyChanged));

    public string? TipText
    {
        get => (string?)GetValue(TipTextProperty);
        set => SetValue(TipTextProperty, value);
    }

    public static readonly DependencyProperty IsActiveProperty =
        DependencyProperty.Register(
            nameof(IsActive),
            typeof(bool),
            typeof(ConfidenceCoachView),
            new PropertyMetadata(false, OnPropertyChanged));

    public bool IsActive
    {
        get => (bool)GetValue(IsActiveProperty);
        set => SetValue(IsActiveProperty, value);
    }

    public ConfidenceCoachView()
    {
        CornerRadius = new CornerRadius(12);
        Padding = new Thickness(8, 4, 8, 4);
        Loaded += (_, _) => Render();
    }

    private static void OnPropertyChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is ConfidenceCoachView v && v.IsLoaded) v.Render();
    }

    private void Render()
    {
        Visibility = IsActive ? Visibility.Visible : Visibility.Collapsed;
        if (!IsActive) return;

        var color = GetRingColor();
        Background = new SolidColorBrush(Color.FromArgb(31, color.R, color.G, color.B));
        BorderBrush = new SolidColorBrush(Color.FromArgb(64, color.R, color.G, color.B));
        BorderThickness = new Thickness(1);

        var panel = new StackPanel { Orientation = Orientation.Horizontal };

        var icon = new TextBlock
        {
            Text = GetIcon(),
            FontFamily = new FontFamily("Segoe MDL2 Assets"),
            FontSize = 10,
            FontWeight = FontWeights.Bold,
            Foreground = new SolidColorBrush(Color.FromArgb(230, color.R, color.G, color.B)),
            VerticalAlignment = VerticalAlignment.Center,
            Margin = new Thickness(0, 0, 4, 0)
        };
        panel.Children.Add(icon);

        var label = new TextBlock
        {
            Text = !string.IsNullOrEmpty(TipText) ? TipText : ScoreLevel,
            FontSize = 10,
            FontWeight = FontWeights.SemiBold,
            Foreground = new SolidColorBrush(Color.FromArgb(230, color.R, color.G, color.B))
        };
        panel.Children.Add(label);

        Child = panel;
    }

    private Color GetRingColor()
    {
        return ScoreLevel?.ToLowerInvariant() switch
        {
            "excellent" => Color.FromRgb(56, 180, 100),    // Green
            "confident" => Color.FromRgb(217, 164, 74),    // Amber
            "needsimprovement" or "needs improvement" => Color.FromRgb(220, 90, 80), // Red-orange
            _ => Color.FromRgb(56, 180, 100)
        };
    }

    private string GetIcon()
    {
        if (!string.IsNullOrEmpty(TipText)) return "\uE946"; // Info
        return ScoreLevel?.ToLowerInvariant() switch
        {
            "excellent" => "\uE73E",    // Checkmark
            "confident" => "\uE7BA",    // Warning
            _ => "\uE783"               // Alert
        };
    }
}
