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
        // The caps' colours follow the overlay theme, so draw again on load and when theme changes.
        Loaded += (_, _) => Render();
        ActualThemeChanged += (_, _) => Render();
        Render();
    }

    public void RefreshTheme() => Render();

    private void Render()
    {
        _caps.Children.Clear();
        var (modifiers, key) = KeycapLabel.Split(Label);
        if (modifiers.Length > 0) _caps.Children.Add(Cap(modifiers));
        if (key.Length > 0) _caps.Children.Add(Cap(key));
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAccessibilityView(this, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
    }

    private Border Cap(string text)
    {
        var light = !ThemeManager.OverlayIsDark;
        // Opaque text chosen for 4.5:1 on the bar (OverlayReadability); on the orange Start button the caps are a darker
        // plate under white text, because white on orange alone is only 3:1.
        var foreground = OnAccent ? Colors.White
            : light ? Rgb(OverlayReadability.LightKeycap) : Rgb(OverlayReadability.DarkKeycap);
        var cap = new Border
        {
            CornerRadius = new CornerRadius(6),
            Padding = new Thickness(5, 1, 5, 1),
            VerticalAlignment = VerticalAlignment.Center,
            BorderThickness = new Thickness(1), // one whole pixel with OuterBorderEdge + layout rounding
            Background = new SolidColorBrush(OnAccent ? Color.FromArgb(0x59, 0, 0, 0)
                : light ? Color.FromArgb(0x14, 0x11, 0x18, 0x27) : Color.FromArgb(0x18, 0xFF, 0xFF, 0xFF)),
            BorderBrush = new SolidColorBrush(OnAccent ? Color.FromArgb(0x2E, 0xFF, 0xFF, 0xFF)
                : light ? Color.FromArgb(0x22, 0x11, 0x18, 0x27) : Color.FromArgb(0x1A, 0xFF, 0xFF, 0xFF)),
        Child = new TextBlock
        {
            Text = text,
            FontSize = 10,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            FontFamily = new FontFamily("Segoe UI Variable Small"),
            Foreground = new SolidColorBrush(foreground),
            VerticalAlignment = VerticalAlignment.Center,
        },
    };
        // A ring border drifts in coverage along its corners and looks dotted at 100% scale; a stroked outline does not.
        CrispBorder.SetIsOn(cap, true);
        return cap;
    }

    private static Color Rgb((byte R, byte G, byte B) c) => Color.FromArgb(255, c.R, c.G, c.B);
}
