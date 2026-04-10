using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Question category pill badge matching macOS CategoryBadge.swift.
/// Color-coded by question category with icon and label.
/// </summary>
public sealed class CategoryBadge : ContentControl
{
    private readonly Border _border = new();

    public static readonly DependencyProperty CategoryProperty =
        DependencyProperty.Register(nameof(Category), typeof(string), typeof(CategoryBadge),
            new PropertyMetadata("General", OnCategoryChanged));

    public string Category
    {
        get => (string)GetValue(CategoryProperty);
        set => SetValue(CategoryProperty, value);
    }

    private readonly TextBlock _label;
    private readonly FontIcon _icon;

    public CategoryBadge()
    {
        _border.CornerRadius = new CornerRadius(20); // Capsule shape
        _border.Padding = new Thickness(8, 3, 8, 3);
        _border.BorderThickness = new Thickness(0.5);

        var panel = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 4
        };

        _icon = new FontIcon
        {
            FontFamily = new FontFamily("Segoe Fluent Icons"),
            FontSize = 8,
            VerticalAlignment = VerticalAlignment.Center
        };

        _label = new TextBlock
        {
            FontSize = 9,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            VerticalAlignment = VerticalAlignment.Center
        };

        panel.Children.Add(_icon);
        panel.Children.Add(_label);
        _border.Child = panel;
        Content = _border;

        UpdateVisual();
    }

    private static void OnCategoryChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is CategoryBadge badge) badge.UpdateVisual();
    }

    private void UpdateVisual()
    {
        var cat = (Category ?? "General").ToLowerInvariant();

        var (glyph, color) = cat switch
        {
            "behavioral" => ("\uE77B", Color.FromArgb(255, 99, 102, 241)),     // Indigo
            "technical" => ("\uE943", Color.FromArgb(255, 16, 185, 129)),      // Emerald
            "situational" => ("\uE8F1", Color.FromArgb(255, 246, 165, 13)),    // Amber
            "competency" => ("\uE730", Color.FromArgb(255, 139, 92, 246)),     // Violet
            "role-play" or "roleplay" => ("\uE718", Color.FromArgb(255, 236, 72, 153)), // Pink
            "small talk" => ("\uE76E", Color.FromArgb(255, 20, 184, 166)),     // Teal
            "case study" => ("\uE9D9", Color.FromArgb(255, 249, 115, 22)),     // Orange
            "system design" => ("\uEBC3", Color.FromArgb(255, 59, 130, 246)),  // Blue
            "culture fit" => ("\uE779", Color.FromArgb(255, 168, 85, 247)),    // Purple
            _ => ("\uE946", Color.FromArgb(255, 107, 114, 128)),              // Gray
        };

        _icon.Glyph = glyph;
        _icon.Foreground = new SolidColorBrush(color);
        _label.Text = Category ?? "General";
        _label.Foreground = new SolidColorBrush(color);
        // macOS: 12% opacity fill + 20% opacity stroke
        _border.Background = new SolidColorBrush(Color.FromArgb((byte)(255 * 0.12), color.R, color.G, color.B));
        _border.BorderBrush = new SolidColorBrush(Color.FromArgb((byte)(255 * 0.20), color.R, color.G, color.B));
    }
}
