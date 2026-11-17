using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// A section heading of the capture panel (macOS CodePanelView.sectionLabel): a short accent bar, 8 x 2 at 80 percent,
/// then the title in 9.5 black rounded caps, tracked out and in the secondary colour.
/// </summary>
public sealed class SectionLabel : ContentControl
{
    public static readonly DependencyProperty TextProperty = DependencyProperty.Register(
        nameof(Text), typeof(string), typeof(SectionLabel), new PropertyMetadata("", (d, e) => ((SectionLabel)d)._title.Text = (string)e.NewValue));
    public string Text { get => (string)GetValue(TextProperty); set => SetValue(TextProperty, value); }

    /// <summary>The bar's colour. Defaults to the info colour; the solution tab uses the code kind's indigo.</summary>
    public static readonly DependencyProperty AccentProperty = DependencyProperty.Register(
        nameof(Accent), typeof(Brush), typeof(SectionLabel), new PropertyMetadata(null, (d, _) => ((SectionLabel)d).ApplyAccent()));
    public Brush? Accent { get => (Brush?)GetValue(AccentProperty); set => SetValue(AccentProperty, value); }

    private readonly Rectangle _bar = new() { Width = 8, Height = 2, RadiusX = 1, RadiusY = 1, Opacity = 0.8, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock _title = new()
    {
        FontSize = 9.5, FontWeight = FontWeights.Black, CharacterSpacing = 110, VerticalAlignment = VerticalAlignment.Center,
    };

    public SectionLabel()
    {
        IsTabStop = false;
        Content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, Children = { _bar, _title } };
        if (Application.Current.Resources.TryGetValue("RoundedFont", out var font) && font is FontFamily family) _title.FontFamily = family;
        Loaded += (_, _) => ApplyAccent();
        ActualThemeChanged += (_, _) => ApplyAccent();
    }

    private void ApplyAccent()
    {
        _bar.Fill = Accent ?? (Application.Current.Resources.TryGetValue("StatusInfo", out var info) && info is Brush brush ? brush : new SolidColorBrush(Microsoft.UI.Colors.SkyBlue));
        _title.Foreground = Application.Current.Resources.TryGetValue("TextSecondary", out var secondary) && secondary is Brush text ? text : new SolidColorBrush(Microsoft.UI.Colors.Gray);
    }
}
