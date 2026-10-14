using System.Collections.Generic;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;

namespace MeetingFlow.WinUI.Controls;

// A consistent 24-point vector grid for common app actions. Other Fluent glyphs
// retain the native font fallback, including model-provided dynamic symbols.
public sealed class AppIcon : ContentControl
{
    private static readonly Dictionary<string, string> Paths = new()
    {
        ["profile-card"] = "M2 4H22V20H2Z M10 10A2 2 0 1 1 6 10A2 2 0 1 1 10 10 M4 17C4 13 12 13 12 17 M15 8H20 M15 12H20 M15 16H20",
        ["phone-forward"] = "M4 2H14V22H4Z M7 5H11 M8 19H10 M11 12H23 M19 8L23 12L19 16",
        ["waveform"] = "M3 9V15 M7 5V19 M12 2V22 M17 5V19 M21 9V15",
        ["screen"] = "M3 4H21V17H3Z M8 21H16 M12 17V21",
        ["waveform-mic"] = "M2 10V14 M5 7V17 M8 3V21 M11 7V17 M14 10V14 M18 8A2 2 0 0 1 22 8V13A2 2 0 0 1 18 13Z M17 12V13A3 4 0 0 0 23 13V12 M20 17V21 M18 21H22",
        ["bolt"] = "M14 2L5 13H11L10 22L20 10H14Z",
        ["boost"] = "M12 2L3 13H9L8 22L18 8H12Z M23 19A4 4 0 1 1 15 19A4 4 0 1 1 23 19 M19 17V19L21 20",
        ["bolt-fill"] = "M14 2L5 13H11L10 22L20 10H14Z",
        ["crown"] = "M3 6L8 11L12 3L16 11L21 6L19 19H5Z M5 22H19",
        ["star"] = "M12 2L15 8L22 9L17 14L18 22L12 18L6 22L7 14L2 9L9 8Z",
        ["profiles"] = "M3 5H18V19H3Z M7 2H21V16 M12 10A2 2 0 1 1 8 10A2 2 0 1 1 12 10 M6 16C6 12 14 12 14 16",
        ["tag"] = "M3 3H12L22 13L13 22L3 12Z M7 7H7.1",
        ["shield"] = "M12 2L21 6V12C21 17 17 20 12 22C7 20 3 17 3 12V6Z M8 12L11 15L17 9",
        ["refresh"] = "M20 7A9 9 0 1 0 21 15 M20 2V8H14",
        ["plus-circle"] = "M22 12A10 10 0 1 1 2 12A10 10 0 1 1 22 12 M7 12H17 M12 7V17",
        ["check-circle"] = "M22 12A10 10 0 1 1 2 12A10 10 0 1 1 22 12 M7 12L10 15L17 8",
        ["sign-out"] = "M10 3H3V21H10 M8 12H22 M17 7L22 12L17 17",
        ["\uE769"] = "M7 4H9V20H7Z M15 4H17V20H15Z",
        ["\uE768"] = "M6 3L21 12L6 21Z",
        ["\uE71A"] = "M5 5H19V19H5Z",
        ["\uE90A"] = "M3 4H21V17H9L5 21V17H3Z M7 8H17 M7 12H14",
        ["\uE7B3"] = "M2 12C4.5 7 7.5 5 12 5C16.5 5 19.5 7 22 12C19.5 17 16.5 19 12 19C7.5 19 4.5 17 2 12Z M15 12A3 3 0 1 1 9 12A3 3 0 1 1 15 12",
        ["\uE8C8"] = "M8 3H21V17H17 M3 7H17V21H3Z",
        ["\uE710"] = "M12 5V19 M5 12H19",
        ["\uE70D"] = "M6 9L12 15L18 9",
        ["\uE76C"] = "M9 6L15 12L9 18",
        ["\uE76B"] = "M15 6L9 12L15 18",
        ["\uE8BB"] = "M6 6L18 18 M18 6L6 18",
        ["\uE77B"] = "M16 7A4 4 0 1 1 8 7A4 4 0 1 1 16 7 M5 21V19A7 5 0 0 1 19 19V21Z",
        ["\uE8FA"] = "M14 7A4 4 0 1 1 6 7A4 4 0 1 1 14 7 M3 21V19C3 14 15 14 15 19 M19 10V18 M15 14H23",
        ["\uE720"] = "M9 4A3 3 0 0 1 15 4V11A3 3 0 0 1 9 11Z M6 10V11A6 6 0 0 0 18 11V10 M12 17V21 M8 21H16",
        ["\uE8BD"] = "M3 4H21V17H9L5 21V17H3Z M7 8H17 M7 12H14",
        ["\uE722"] = "M3 7H7L9 4H15L17 7H21V20H3Z M16 13A4 4 0 1 1 8 13A4 4 0 1 1 16 13",
        ["\uE898"] = "M12 16V3 M7 8L12 3L17 8 M4 15V21H20V15",
        ["\uE943"] = "M12 3L14 9L20 11L14 13L12 19L10 13L4 11L10 9Z M19 3V7 M17 5H21",
        ["\uE767"] = "M3 9H7L12 5V19L7 15H3Z M16 8C19 10 19 14 16 16 M19 5C24 9 24 15 19 19",
        ["\uE721"] = "M17 10A7 7 0 1 1 3 10A7 7 0 1 1 17 10 M15 15L21 21",
        ["\uE73E"] = "M5 12L10 17L20 6",
        ["\uE74D"] = "M4 6H20 M9 6V3H15V6 M6 6L7 21H17L18 6 M10 10V17 M14 10V17",
        ["\uE8A5"] = "M5 3H15L20 8V21H5Z M15 3V8H20 M8 11H16 M8 15H16 M8 18H13",
        ["\uEDE1"] = "M5 3H15L20 8V21H5Z M15 3V8H20 M12 18V10 M9 13L12 10L15 13",
        ["\uE713"] = "M10 2H14L14.7 5.2L16.3 5.9L19 4L22 8L19.7 10L20 12L19.7 14L22 16L19 20L16.3 18.1L14.7 18.8L14 22H10L9.3 18.8L7.7 18.1L5 20L2 16L4.3 14L4 12L4.3 10L2 8L5 4L7.7 5.9L9.3 5.2Z M15 12A3 3 0 1 1 9 12A3 3 0 1 1 15 12",
        ["\uE9E9"] = "M3 6H7 M11 6H21 M3 12H13 M17 12H21 M3 18H5 M9 18H21 M7 3V9 M13 9V15 M5 15V21",
        ["\uE7E8"] = "M12 2V12 M7 4A9 9 0 1 0 17 4",
        ["\uE8EA"] = "M3 5H21V19H3Z M3 10H21 M6 15H10",
        ["\uE8EC"] = "M3 5H21V19H3Z M3 10H21 M6 15H10",
        ["\uE790"] = "M3 4H21V20H3Z M3 9H21 M6 6H6.1 M9 6H9.1",
        ["\uE8CB"] = "M7 2H17V22H7Z M10 5H14 M11 19H13",
        ["\uE81C"] = "M3 10A9 9 0 1 1 5 18 M3 4V10H9 M12 6V12L16 14",
        ["\uE9D9"] = "M12 3L14 9L20 11L14 13L12 19L10 13L4 11L10 9Z M19 3V7 M17 5H21",
        ["\uE8D4"] = "M3 4H21V20H3Z M9 10A2 2 0 1 1 5 10A2 2 0 1 1 9 10 M4 17C4 13 10 13 10 17 M13 8H18 M13 12H18 M13 16H18",
        ["\uE821"] = "M3 7H21V21H3Z M8 7V3H16V7 M3 12H21 M10 12V15H14V12",
        ["\uE734"] = "M12 3L14 9L20 11L14 13L12 19L10 13L4 11L10 9Z",
        ["\uE7F4"] = "M3 4H21V17H3Z M8 21H16 M12 17V21",
        ["\uE8B7"] = "M4 4H17V16H4Z M8 8H21V20H8 M8 20H21V8",
        ["\uE774"] = "M21 12A9 9 0 1 1 3 12A9 9 0 1 1 21 12 M3 12H21 M12 3C6 7 6 17 12 21C18 17 18 7 12 3"
    };

    public static readonly DependencyProperty GlyphProperty = DependencyProperty.Register(
        nameof(Glyph), typeof(string), typeof(AppIcon), new PropertyMetadata("", Changed));
    public string Glyph { get => (string)GetValue(GlyphProperty); set => SetValue(GlyphProperty, value); }

    public AppIcon()
    {
        IsTabStop = false;
        IsHitTestVisible = false;
        HorizontalContentAlignment = HorizontalAlignment.Center;
        VerticalContentAlignment = VerticalAlignment.Center;
        HorizontalAlignment = HorizontalAlignment.Center;
        VerticalAlignment = VerticalAlignment.Center;
        Padding = new Thickness(0);
        RegisterPropertyChangedCallback(FontSizeProperty, (_, _) => Render());
        RegisterPropertyChangedCallback(ForegroundProperty, (_, _) => Render());
        Loaded += (_, _) => Render();
    }

    private static void Changed(DependencyObject sender, DependencyPropertyChangedEventArgs args) => ((AppIcon)sender).Render();
    private string? _renderedData;
    private Microsoft.UI.Xaml.Shapes.Path? _vectorPath;
    private Viewbox? _vectorHost;
    private void Render()
    {
        if (Paths.TryGetValue(Glyph, out var data))
        {
            if (_renderedData != data || !ReferenceEquals(Content, _vectorHost))
            {
                _vectorPath = (Microsoft.UI.Xaml.Shapes.Path)XamlReader.Load($"<Path xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' Data='{data}' StrokeThickness='1.8' StrokeLineJoin='Round' StrokeStartLineCap='Round' StrokeEndLineCap='Round'/>");
                var canvas = new Canvas { Width = 24, Height = 24 };
                canvas.Children.Add(_vectorPath);
                _vectorHost = new Viewbox { Child = canvas, Stretch = Stretch.Uniform };
                Content = _vectorHost;
                _renderedData = data;
            }
            _vectorPath!.Stroke = Foreground;
            _vectorPath.Fill = Glyph is "\uE768" or "\uE71A" or "bolt-fill" ? Foreground : null;
            _vectorHost!.Width = _vectorHost.Height = FontSize;
        }
        else Content = new TextBlock { Text = Glyph, FontFamily = new FontFamily("Segoe Fluent Icons"), FontSize = FontSize, Foreground = Foreground, IsTextScaleFactorEnabled = false };
    }
}
