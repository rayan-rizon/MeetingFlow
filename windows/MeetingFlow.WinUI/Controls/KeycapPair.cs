using MeetingFlow.WinUI.Services;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// A shortcut drawn as two keys, the modifiers on one cap and the key on the next ("Ctrl+Alt" "G"). A lone key
/// ("Esc") is one cap. macOS draws each shortcut as one short rounded cap; the Windows names are longer, so the
/// split keeps each cap short and the bar inside its width.
/// </summary>
public sealed class KeycapPair : ContentControl
{
    public static readonly DependencyProperty LabelProperty = DependencyProperty.Register(
        nameof(Label), typeof(string), typeof(KeycapPair), new PropertyMetadata("", (d, _) => ((KeycapPair)d).Render()));

    /// <summary>On the orange Start button the caps are lighter than on the glass bar.</summary>
    public static readonly DependencyProperty OnAccentProperty = DependencyProperty.Register(
        nameof(OnAccent), typeof(bool), typeof(KeycapPair), new PropertyMetadata(false, (d, _) => ((KeycapPair)d).Render()));

    public string Label { get => (string)GetValue(LabelProperty); set => SetValue(LabelProperty, value); }
    public bool OnAccent { get => (bool)GetValue(OnAccentProperty); set => SetValue(OnAccentProperty, value); }

    private readonly StackPanel _caps = new() { Orientation = Orientation.Horizontal, Spacing = 3, VerticalAlignment = VerticalAlignment.Center };

    public KeycapPair()
    {
        VerticalAlignment = VerticalAlignment.Center;
        IsTabStop = false;
        Content = _caps;
        Render();
    }

    private void Render()
    {
        _caps.Children.Clear();
        var (modifiers, key) = KeycapLabel.Split(Label);
        if (modifiers.Length > 0) _caps.Children.Add(Cap(modifiers));
        if (key.Length > 0) _caps.Children.Add(Cap(key));
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAccessibilityView(this, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
    }

    private Border Cap(string text) => new()
    {
        CornerRadius = new CornerRadius(5),
        Padding = new Thickness(5, 1, 5, 1),
        VerticalAlignment = VerticalAlignment.Center,
        BorderThickness = new Thickness(1), // one whole pixel: a fractional hairline snaps unevenly at 100% scale
        Background = new SolidColorBrush(OnAccent ? Color.FromArgb(0x28, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x14, 0xFF, 0xFF, 0xFF)),
        BorderBrush = new SolidColorBrush(OnAccent ? Color.FromArgb(0x3D, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x24, 0xFF, 0xFF, 0xFF)),
        Child = new TextBlock
        {
            Text = text,
            FontSize = 10,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            FontFamily = new FontFamily("Segoe UI Variable Small"),
            Foreground = new SolidColorBrush(OnAccent ? Color.FromArgb(0xEB, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x9E, 0xFF, 0xFF, 0xFF)),
            VerticalAlignment = VerticalAlignment.Center,
        },
    };
}
