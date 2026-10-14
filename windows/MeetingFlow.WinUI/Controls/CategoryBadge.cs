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
        _border.CornerRadius = new CornerRadius(8); // Half of the compact 16-DIP badge height; never an elongated ellipse
        _border.Padding = new Thickness(8, 0, 8, 0);
        _border.Height = 18;
        HorizontalContentAlignment = HorizontalAlignment.Left;
        VerticalContentAlignment = VerticalAlignment.Center;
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

        ActualThemeChanged += (_, _) => UpdateVisual();
        UpdateVisual();
    }

    private static void OnCategoryChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is CategoryBadge badge) badge.UpdateVisual();
    }

    private void UpdateVisual()
    {
        var cat = (Category ?? "General").ToLowerInvariant();

        bool light = ActualTheme == ElementTheme.Light;
        var (glyph, hue, saturation, brightness) = cat switch
        {
            "behavioral" => ("\uE77B", .78, light ? .70 : .50, light ? .55 : .75),
            "technical" => ("\uE943", .58, light ? .75 : .55, light ? .55 : .80),
            "situational" => ("\uE8F1", .48, light ? .70 : .50, light ? .50 : .75),
            "competency" => ("\uE730", .12, light ? .75 : .55, light ? .60 : .85),
            "role-play" or "roleplay" => ("\uE718", .90, light ? .70 : .50, light ? .55 : .75),
            "small talk" => ("\uE76E", .35, light ? .60 : .40, light ? .45 : .70),
            "case study" => ("\uE9D9", .50, light ? .75 : .55, light ? .55 : .80),
            "system design" => ("\uEBC3", .72, light ? .75 : .55, light ? .55 : .80),
            "culture fit" => ("\uE779", .95, light ? .65 : .45, light ? .55 : .80),
            _ => ("\uE946", 0.0, 0.0, light ? .40 : .65),
        };
        var color = Hsv(hue, saturation, brightness);

        _icon.Glyph = glyph;
        _icon.Foreground = new SolidColorBrush(color);
        _label.Text = Category ?? "General";
        _label.Foreground = new SolidColorBrush(color);
        // macOS: 12% opacity fill + 20% opacity stroke
        _border.Background = new SolidColorBrush(Color.FromArgb((byte)(255 * 0.12), color.R, color.G, color.B));
        _border.BorderBrush = new SolidColorBrush(Color.FromArgb((byte)(255 * 0.20), color.R, color.G, color.B));
    }
    private static Color Hsv(double hue, double saturation, double brightness)
    {
        double c = brightness * saturation;
        double x = c * (1 - System.Math.Abs(hue * 6 % 2 - 1));
        double m = brightness - c;
        var (r, g, b) = (int)(hue * 6) switch
        {
            0 => (c, x, 0.0), 1 => (x, c, 0.0), 2 => (0.0, c, x),
            3 => (0.0, x, c), 4 => (x, 0.0, c), _ => (c, 0.0, x)
        };
        return Color.FromArgb(255, (byte)System.Math.Round((r + m) * 255), (byte)System.Math.Round((g + m) * 255), (byte)System.Math.Round((b + m) * 255));
    }

}
