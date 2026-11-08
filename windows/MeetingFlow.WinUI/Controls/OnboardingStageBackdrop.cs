using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// The setup stage's backdrop: a quiet grid with soft pools of brand light, for Ember and Paper.
/// The grid fades toward the edges instead of ending in a line. It is static and ignores input.
/// macOS parity: <c>OnboardingStageBackground</c>.
/// </summary>
public sealed class OnboardingStageBackdrop : UserControl
{
    private const double Pitch = 44;
    private readonly Canvas _grid = new() { IsHitTestVisible = false };
    private readonly Canvas _glow = new() { IsHitTestVisible = false };
    private readonly Grid _vignette = new() { IsHitTestVisible = false };
    private bool _dark = true;

    public OnboardingStageBackdrop()
    {
        IsHitTestVisible = false;
        var root = new Grid { IsHitTestVisible = false };
        root.Children.Add(_glow);
        root.Children.Add(_grid);
        root.Children.Add(_vignette);
        Content = root;
        SizeChanged += (_, _) => Rebuild();
    }

    public void ApplyTheme(bool dark)
    {
        _dark = dark;
        Rebuild();
    }

    private static Color Orange(byte alpha) => Color.FromArgb(alpha, 0xFF, 0x55, 0x00);

    private void Rebuild()
    {
        double w = ActualWidth, h = ActualHeight;
        if (w <= 0 || h <= 0) return;

        // Grid lines.
        _grid.Children.Clear();
        var line = new SolidColorBrush(_dark ? Color.FromArgb(14, 255, 255, 255) : Color.FromArgb(15, 0, 0, 0));
        for (double x = 0; x <= w; x += Pitch)
            _grid.Children.Add(new Rectangle { Width = 1, Height = h, Fill = line, Margin = new Thickness(x, 0, 0, 0), HorizontalAlignment = HorizontalAlignment.Left });
        for (double y = 0; y <= h; y += Pitch)
            _grid.Children.Add(new Rectangle { Width = w, Height = 1, Fill = line, Margin = new Thickness(0, y, 0, 0), VerticalAlignment = VerticalAlignment.Top });

        // Two pools of brand light, drawn as stacked translucent discs (WinUI has no radial gradient brush).
        _glow.Children.Clear();
        AddPool(w * 0.82, h * 0.08, Math.Min(w, h) * 0.75, _dark ? (byte)5 : (byte)5);
        AddPool(w * 0.10, h * 0.95, Math.Min(w, h) * 0.6, _dark ? (byte)3 : (byte)4);

        // Edge fade: the stage colour dissolves the grid toward each side.
        var stage = _dark ? Color.FromArgb(255, 0x0F, 0x0F, 0x11) : Color.FromArgb(255, 0xF0, 0xEF, 0xED);
        var clear = Color.FromArgb(0, stage.R, stage.G, stage.B);
        _vignette.Children.Clear();
        _vignette.Children.Add(Fade(stage, clear, new Windows.Foundation.Point(0, 0), new Windows.Foundation.Point(1, 0), HorizontalAlignment.Left, w * 0.22, double.NaN));
        _vignette.Children.Add(Fade(stage, clear, new Windows.Foundation.Point(1, 0), new Windows.Foundation.Point(0, 0), HorizontalAlignment.Right, w * 0.22, double.NaN));
        _vignette.Children.Add(Fade(stage, clear, new Windows.Foundation.Point(0, 0), new Windows.Foundation.Point(0, 1), HorizontalAlignment.Stretch, double.NaN, h * 0.2, VerticalAlignment.Top));
        _vignette.Children.Add(Fade(stage, clear, new Windows.Foundation.Point(0, 1), new Windows.Foundation.Point(0, 0), HorizontalAlignment.Stretch, double.NaN, h * 0.2, VerticalAlignment.Bottom));
    }

    private void AddPool(double cx, double cy, double radius, byte stepAlpha)
    {
        const int steps = 14;
        for (int i = 0; i < steps; i++)
        {
            double r = radius * (1 - i / (double)steps);
            _glow.Children.Add(new Ellipse
            {
                Width = r * 2, Height = r * 2, Fill = new SolidColorBrush(Orange(stepAlpha)),
                Margin = new Thickness(cx - r, cy - r, 0, 0),
            });
        }
    }

    private static Rectangle Fade(Color from, Color to, Windows.Foundation.Point start, Windows.Foundation.Point end,
        HorizontalAlignment ha, double width, double height, VerticalAlignment va = VerticalAlignment.Stretch)
    {
        var brush = new LinearGradientBrush { StartPoint = start, EndPoint = end };
        brush.GradientStops.Add(new GradientStop { Color = from, Offset = 0 });
        brush.GradientStops.Add(new GradientStop { Color = to, Offset = 1 });
        var rect = new Rectangle { Fill = brush, HorizontalAlignment = ha, VerticalAlignment = va, IsHitTestVisible = false };
        if (!double.IsNaN(width)) rect.Width = width;
        if (!double.IsNaN(height)) rect.Height = height;
        return rect;
    }
}
