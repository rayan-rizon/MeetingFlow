using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Pill-shaped selection button matching macOS pill button style.
/// Used for role selection, experience levels, etc.
/// </summary>
public sealed class PillButton : Button
{
    public static readonly DependencyProperty IsSelectedProperty =
        DependencyProperty.Register(nameof(IsSelected), typeof(bool), typeof(PillButton),
            new PropertyMetadata(false, OnIsSelectedChanged));

    public static readonly DependencyProperty SelectedBackgroundProperty =
        DependencyProperty.Register(nameof(SelectedBackground), typeof(Brush), typeof(PillButton),
            new PropertyMetadata(null));

    public static readonly DependencyProperty UnselectedBackgroundProperty =
        DependencyProperty.Register(nameof(UnselectedBackground), typeof(Brush), typeof(PillButton),
            new PropertyMetadata(null));

    public bool IsSelected
    {
        get => (bool)GetValue(IsSelectedProperty);
        set => SetValue(IsSelectedProperty, value);
    }

    public Brush SelectedBackground
    {
        get => (Brush)GetValue(SelectedBackgroundProperty);
        set => SetValue(SelectedBackgroundProperty, value);
    }

    public Brush UnselectedBackground
    {
        get => (Brush)GetValue(UnselectedBackgroundProperty);
        set => SetValue(UnselectedBackgroundProperty, value);
    }

    private static void OnIsSelectedChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is PillButton pill)
            pill.UpdateVisualState();
    }

    public PillButton()
    {
        DefaultStyleKey = typeof(PillButton);

        // Default styling
        CornerRadius = new CornerRadius(20);
        Padding = new Thickness(16, 10, 16, 10);
        FontSize = 14;
        FontWeight = Microsoft.UI.Text.FontWeights.Medium;

        // Set default brushes
        if (SelectedBackground == null)
            SelectedBackground = new SolidColorBrush(Windows.UI.Color.FromArgb(255, 246, 165, 13)); // brandOrange
        if (UnselectedBackground == null)
            UnselectedBackground = new SolidColorBrush(Windows.UI.Color.FromArgb(255, 255, 255, 255)) { Opacity = 0.05 };

        UpdateVisualState();

        PointerEntered += OnPointerEntered;
        PointerExited += OnPointerExited;
        Click += OnClick;
    }

    private void OnClick(object sender, RoutedEventArgs e)
    {
        IsSelected = !IsSelected;
    }

    private void OnPointerEntered(object sender, PointerRoutedEventArgs e)
    {
        if (!IsSelected)
        {
            Background = new SolidColorBrush(Windows.UI.Color.FromArgb(255, 255, 255, 255)) { Opacity = 0.1 };
        }
    }

    private void OnPointerExited(object sender, PointerRoutedEventArgs e)
    {
        UpdateVisualState();
    }

    private void UpdateVisualState()
    {
        if (IsSelected)
        {
            Background = SelectedBackground;
            Foreground = new SolidColorBrush(Microsoft.UI.Colors.Black);
            BorderBrush = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
        }
        else
        {
            Background = UnselectedBackground;
            Foreground = new SolidColorBrush(Microsoft.UI.Colors.White) { Opacity = 0.85 };
            BorderBrush = new SolidColorBrush(Windows.UI.Color.FromArgb(255, 255, 255, 255)) { Opacity = 0.15 };
            BorderThickness = new Thickness(1);
        }
    }
}
