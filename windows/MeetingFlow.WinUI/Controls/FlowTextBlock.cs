using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// A fact on the Screen tab (macOS factRow + flowText): selectable 12.5 pt text in which every "→" of a diagram's
/// flow is drawn bold in the kind's accent colour, so the direction of each hop reads at a glance.
/// </summary>
public sealed class FlowTextBlock : ContentControl
{
    public static readonly DependencyProperty TextProperty = DependencyProperty.Register(
        nameof(Text), typeof(string), typeof(FlowTextBlock), new PropertyMetadata("", (d, _) => ((FlowTextBlock)d).Rebuild()));
    public string Text { get => (string)GetValue(TextProperty); set => SetValue(TextProperty, value); }

    public static readonly DependencyProperty AccentProperty = DependencyProperty.Register(
        nameof(Accent), typeof(Brush), typeof(FlowTextBlock), new PropertyMetadata(null, (d, _) => ((FlowTextBlock)d).Rebuild()));
    public Brush? Accent { get => (Brush?)GetValue(AccentProperty); set => SetValue(AccentProperty, value); }

    private readonly TextBlock _text = new()
    {
        FontSize = 12.5,
        LineHeight = 19,
        TextWrapping = TextWrapping.Wrap,
        IsTextSelectionEnabled = true,
    };

    public FlowTextBlock()
    {
        IsTabStop = false;
        Padding = new Thickness(0);
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Content = _text;
    }

    private void Rebuild()
    {
        _text.Inlines.Clear();
        var text = Text ?? "";
        var parts = text.Split('→');
        for (var index = 0; index < parts.Length; index++)
        {
            if (index > 0)
            {
                var arrow = new Run { Text = "→", FontWeight = FontWeights.Bold };
                if (Accent is not null) arrow.Foreground = Accent;
                _text.Inlines.Add(arrow);
            }
            if (parts[index].Length > 0) _text.Inlines.Add(new Run { Text = parts[index] });
        }
    }
}
