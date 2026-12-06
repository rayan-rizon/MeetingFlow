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
    private readonly AppIcon _icon;

    public CategoryBadge()
    {
        _border.CornerRadius = new CornerRadius(8); // Half of the compact 16-DIP badge height; never an elongated ellipse
        _border.Padding = new Thickness(8, 0, 8, 0);
        _border.Height = 16; // macOS: 9pt label + 3pt vertical padding
        HorizontalContentAlignment = HorizontalAlignment.Left;
        VerticalContentAlignment = VerticalAlignment.Center;
        _border.BorderThickness = new Thickness(1);

        var panel = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 4
        };

        _icon = new AppIcon
        {
            SymbolWeight = AppIconWeight.Regular,
            FontSize = 9,
            VerticalAlignment = VerticalAlignment.Center
        };

        _label = new TextBlock
        {
            FontSize = 9,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            MaxWidth = 130,
            TextTrimming = TextTrimming.CharacterEllipsis,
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

        // macOS CategoryBadge: one neutral tone for every category; the label says
        // the type, and a hue per type put another colour on the answer card.
        // The same symbols as the Mac badge (SF person.2.fill, cpu.fill, ...): Phosphor "fill" weights, drawn on one grid.
        var glyph = cat switch
        {
            "behavioral" => "ph:users-fill",
            "technical" => "ph:code-fill",
            "situational" => "ph:lightbulb-fill",
            "competency" => "ph:star-fill",
            "role-play" or "roleplay" => "ph:mask-happy-fill",
            "small talk" => "ph:chat-circle-fill",
            "case study" => "ph:puzzle-piece-fill",
            "system design" => "ph:cpu-fill",
            "culture fit" => "ph:heart-fill",
            _ => "ph:question-fill",
        };
        bool light = ActualTheme == ElementTheme.Light;
        var ink = light ? Color.FromArgb(0xFF, 0x00, 0x00, 0x00) : Color.FromArgb(0xFF, 0xFF, 0xFF, 0xFF);

        _icon.Glyph = glyph;
        _icon.Foreground = new SolidColorBrush(Color.FromArgb(0x99, ink.R, ink.G, ink.B));
        _label.Text = Category ?? "General";
        _label.Foreground = new SolidColorBrush(Color.FromArgb(0x99, ink.R, ink.G, ink.B));
        _border.Background = new SolidColorBrush(Color.FromArgb((byte)(255 * 0.06), ink.R, ink.G, ink.B));
        _border.BorderBrush = new SolidColorBrush(Color.FromArgb((byte)(255 * 0.10), ink.R, ink.G, ink.B));
    }
}
