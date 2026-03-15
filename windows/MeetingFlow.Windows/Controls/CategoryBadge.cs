using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;

namespace MeetingFlow.Windows.Controls;

/// <summary>
/// Pill-shaped badge with category-specific color and icon, matching macOS CategoryBadge.swift.
/// </summary>
public class CategoryBadge : Border
{
    public static readonly DependencyProperty CategoryProperty =
        DependencyProperty.Register(
            nameof(Category),
            typeof(string),
            typeof(CategoryBadge),
            new PropertyMetadata("General", OnCategoryChanged));

    public string Category
    {
        get => (string)GetValue(CategoryProperty);
        set => SetValue(CategoryProperty, value);
    }

    public CategoryBadge()
    {
        CornerRadius = new CornerRadius(8);
        Padding = new Thickness(8, 3, 8, 3);
        Loaded += (_, _) => Render();
    }

    private static void OnCategoryChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is CategoryBadge badge && badge.IsLoaded) badge.Render();
    }

    private void Render()
    {
        var (label, icon, color) = GetConfig();

        Background = new SolidColorBrush(Color.FromArgb(31, color.R, color.G, color.B));
        BorderBrush = new SolidColorBrush(Color.FromArgb(51, color.R, color.G, color.B));
        BorderThickness = new Thickness(0.5);

        var panel = new StackPanel { Orientation = Orientation.Horizontal };
        panel.Children.Add(new TextBlock
        {
            Text = icon,
            FontSize = 8,
            FontWeight = FontWeights.SemiBold,
            Foreground = new SolidColorBrush(color),
            VerticalAlignment = VerticalAlignment.Center,
            Margin = new Thickness(0, 0, 4, 0)
        });
        panel.Children.Add(new TextBlock
        {
            Text = label,
            FontSize = 9,
            FontWeight = FontWeights.SemiBold,
            Foreground = new SolidColorBrush(color)
        });

        Child = panel;
    }

    private (string label, string icon, Color color) GetConfig()
    {
        return Category?.ToLowerInvariant() switch
        {
            "behavioral" => ("Behavioral", "\uE77B", Color.FromRgb(156, 39, 176)),
            "technical" => ("Technical", "\uE943", Color.FromRgb(33, 150, 243)),
            "systemdesign" or "system design" => ("System Design", "\uE950", Color.FromRgb(0, 188, 212)),
            "casestudy" or "case study" => ("Case Study", "\uEA86", Color.FromRgb(0, 150, 136)),
            "situational" => ("Situational", "\uEA80", Color.FromRgb(255, 152, 0)),
            "competency" => ("Competency", "\uE734", Color.FromRgb(255, 193, 7)),
            "culturefit" or "culture fit" => ("Culture Fit", "\uEB51", Color.FromRgb(76, 175, 80)),
            "smalltalk" or "small talk" => ("Small Talk", "\uE8F2", Color.FromRgb(96, 125, 139)),
            "roleplay" or "role play" => ("Role Play", "\uE8D4", Color.FromRgb(233, 30, 99)),
            _ => ("General", "\uE9CE", Color.FromRgb(96, 125, 139))
        };
    }
}
