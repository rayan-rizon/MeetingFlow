using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// A labelled callout of the Screen tab (macOS CodePanelView.insightCallout): a 22 px tinted disc with the icon, the label in
/// 8.5 black caps and the text beside it, on a 12 px card filled 10 percent with the tint and edged 22 percent. Say and Ask
/// are copyable, because the user may want to paste them into chat rather than say them.
/// </summary>
public sealed class InsightCallout : ContentControl
{
    public static readonly DependencyProperty IconProperty = DependencyProperty.Register(nameof(Icon), typeof(string), typeof(InsightCallout), new PropertyMetadata("", (d, _) => ((InsightCallout)d).Apply()));
    public static readonly DependencyProperty LabelProperty = DependencyProperty.Register(nameof(Label), typeof(string), typeof(InsightCallout), new PropertyMetadata("", (d, _) => ((InsightCallout)d).Apply()));
    public static readonly DependencyProperty TextProperty = DependencyProperty.Register(nameof(Text), typeof(string), typeof(InsightCallout), new PropertyMetadata("", (d, _) => ((InsightCallout)d).Apply()));
    public static readonly DependencyProperty TintProperty = DependencyProperty.Register(nameof(Tint), typeof(Brush), typeof(InsightCallout), new PropertyMetadata(null, (d, _) => ((InsightCallout)d).Apply()));
    public static readonly DependencyProperty CanCopyProperty = DependencyProperty.Register(nameof(CanCopy), typeof(bool), typeof(InsightCallout), new PropertyMetadata(false, (d, _) => ((InsightCallout)d).Apply()));

    public string Icon { get => (string)GetValue(IconProperty); set => SetValue(IconProperty, value); }
    public string Label { get => (string)GetValue(LabelProperty); set => SetValue(LabelProperty, value); }
    public string Text { get => (string)GetValue(TextProperty); set => SetValue(TextProperty, value); }
    public Brush? Tint { get => (Brush?)GetValue(TintProperty); set => SetValue(TintProperty, value); }
    public bool CanCopy { get => (bool)GetValue(CanCopyProperty); set => SetValue(CanCopyProperty, value); }

    private readonly Border _card = new() { CornerRadius = new CornerRadius(12), Padding = new Thickness(12, 11, 12, 11), BorderThickness = new Thickness(1), HorizontalAlignment = HorizontalAlignment.Stretch };
    private readonly Border _disc = new() { Width = 22, Height = 22, CornerRadius = new CornerRadius(11), VerticalAlignment = VerticalAlignment.Top };
    private readonly AppIcon _icon = new() { FontSize = 10, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock _label = new() { FontSize = 8.5, FontWeight = FontWeights.Black, CharacterSpacing = 110 };
    private readonly TextBlock _text = new() { FontSize = 12.5, LineHeight = 19, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true, Opacity = 0.95 };
    private readonly CopyCapsule _copy = new() { VerticalAlignment = VerticalAlignment.Top, Visibility = Visibility.Collapsed };

    public InsightCallout()
    {
        IsTabStop = false;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        _disc.Child = _icon;
        var body = new StackPanel { Spacing = 4, Margin = new Thickness(0, 1, 0, 0), Children = { _label, _text } };
        var grid = new Grid { ColumnSpacing = 10 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(body, 1); Grid.SetColumn(_copy, 2);
        grid.Children.Add(_disc); grid.Children.Add(body); grid.Children.Add(_copy);
        _card.Child = grid;
        Content = _card;
        Loaded += (_, _) => Apply();
        ActualThemeChanged += (_, _) => Apply();
    }

    private void Apply()
    {
        var tint = (Tint as SolidColorBrush)?.Color ?? Color.FromArgb(0xFF, 0x7D, 0xD3, 0xFC);
        static Color A(Color c, double alpha) => Color.FromArgb((byte)System.Math.Round(255 * alpha), c.R, c.G, c.B);
        _card.Background = new SolidColorBrush(A(tint, 0.10));
        _card.BorderBrush = new SolidColorBrush(A(tint, 0.22));
        _disc.Background = new SolidColorBrush(A(tint, 0.16));
        _icon.Glyph = Icon;
        _icon.Foreground = new SolidColorBrush(tint);
        _label.Text = (Label ?? "").ToUpperInvariant();
        _label.Foreground = new SolidColorBrush(tint);
        _text.Text = Text ?? "";
        if (Application.Current.Resources.TryGetValue("TextPrimary", out var primary) && primary is Brush brush) _text.Foreground = brush;
        if (Application.Current.Resources.TryGetValue("RoundedFont", out var font) && font is FontFamily family) _label.FontFamily = family;
        _copy.CopyText = Text ?? "";
        _copy.Visibility = CanCopy ? Visibility.Visible : Visibility.Collapsed;
    }
}
