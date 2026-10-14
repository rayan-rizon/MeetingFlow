using System.Collections.Generic;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;

namespace MeetingFlow.WinUI.Controls;

// One icon family for the whole app. Symbols come from Phosphor Icons (MIT, see
// Assets/ThirdParty) in three weights — regular, bold, fill — which is the closest
// match to the SF Symbols the macOS app is drawn with. Existing call sites keep their
// Segoe Fluent code points (or the older semantic names): the map below resolves each
// to a Phosphor symbol, so every icon shares one grid, one weight and one stroke.
// Anything unmapped (including model-provided dynamic symbols) keeps the font fallback.
public sealed class AppIcon : ContentControl
{
    // Symbols the library has no equivalent for keep their hand-drawn 24-unit outlines.
    private static readonly Dictionary<string, string> Custom = new()
    {
        ["waveform-mic"] = "M2 10V14 M5 7V17 M8 3V21 M11 7V17 M14 10V14 M18 8A2 2 0 0 1 22 8V13A2 2 0 0 1 18 13Z M17 12V13A3 4 0 0 0 23 13V12 M20 17V21 M18 21H22",
        ["boost"] = "M12 2L3 13H9L8 22L18 8H12Z M23 19A4 4 0 1 1 15 19A4 4 0 1 1 23 19 M19 17V19L21 20",
    };

    private readonly record struct Symbol(string Name, bool Fill = false);

    private static readonly Dictionary<string, Symbol> Map = new()
    {
        // Semantic names
        ["profile-card"] = new("identification-card"),
        ["phone-forward"] = new("device-mobile"),
        ["waveform"] = new("waveform"),
        ["screen"] = new("desktop"),
        ["bolt"] = new("lightning"),
        ["bolt-fill"] = new("lightning", true),
        ["crown"] = new("crown"),
        ["star"] = new("star"),
        ["profiles"] = new("address-book"),
        ["tag"] = new("tag"),
        ["shield"] = new("shield-check"),
        ["refresh"] = new("arrow-clockwise"),
        ["plus-circle"] = new("plus-circle", true),
        ["check-circle"] = new("check-circle", true),
        ["sign-out"] = new("sign-out"),

        // Segoe Fluent code points
        [""] = new("user-plus"),
        [""] = new("wifi-high"),
        [""] = new("caret-down"),
        [""] = new("plus"),
        [""] = new("x"),
        [""] = new("envelope-simple"),
        [""] = new("push-pin"),
        [""] = new("stop", true),
        [""] = new("microphone"),
        [""] = new("magnifying-glass"),
        [""] = new("camera"),
        [""] = new("arrow-right"),
        [""] = new("arrow-clockwise"),
        [""] = new("lock-simple"),
        [""] = new("shield-warning"),
        [""] = new("sparkle"),
        [""] = new("star", true),
        [""] = new("minus"),
        [""] = new("check"),
        [""] = new("arrows-in-simple"),
        [""] = new("trash"),
        [""] = new("speaker-slash"),
        [""] = new("speaker-high"),
        [""] = new("play", true),
        [""] = new("pause", true),
        [""] = new("caret-left"),
        [""] = new("caret-right"),
        [""] = new("smiley"),
        [""] = new("laptop"),
        [""] = new("globe"),
        [""] = new("user-list"),
        [""] = new("user-circle"),
        [""] = new("warning-circle"),
        [""] = new("app-window"),
        [""] = new("eye"),
        [""] = new("warning"),
        [""] = new("power"),
        [""] = new("desktop"),
        [""] = new("clock-counter-clockwise"),
        [""] = new("briefcase"),
        [""] = new("push-pin"),
        [""] = new("arrows-clockwise"),
        [""] = new("download-simple"),
        [""] = new("question"),
        [""] = new("upload-simple"),
        [""] = new("file-text"),
        [""] = new("arrow-square-out"),
        [""] = new("browsers"),
        [""] = new("x"),
        [""] = new("chat-text"),
        [""] = new("translate"),
        [""] = new("copy"),
        [""] = new("device-mobile"),
        [""] = new("text-aa"),
        [""] = new("identification-card"),
        [""] = new("device-mobile"),
        [""] = new("credit-card"),
        [""] = new("books"),
        [""] = new("chats-circle"),
        [""] = new("user-plus"),
        [""] = new("chat-text"),
        [""] = new("keyboard"),
        [""] = new("sparkle"),
        [""] = new("lightning"),
        [""] = new("info"),
        [""] = new("cpu"),
        [""] = new("caret-down"),
        [""] = new("sparkle"),
        [""] = new("sliders-horizontal"),
        [""] = new("x-circle"),
        [""] = new("lightbulb"),
        [""] = new("cloud"),
        [""] = new("check-circle", true),
        [""] = new("eye-slash"),
        [""] = new("file-arrow-up"),
        [""] = new("gear-six"),
        [""] = new("sign-out"),
        [""] = new("gear-six", true),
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

    private Microsoft.UI.Xaml.Shapes.Path? _vectorPath;
    private Viewbox? _vectorHost;
    private string? _renderedKey;

    /// <summary>"name-fill" asks for the filled weight of any mapped symbol (SF Symbols' .fill).</summary>
    internal static bool TryResolve(string glyph, out string name, out bool fill)
    {
        // "ph:name" / "ph:name-fill" addresses any library symbol directly.
        if (glyph.StartsWith("ph:", System.StringComparison.Ordinal))
        {
            string raw = glyph[3..];
            fill = raw.EndsWith("-fill", System.StringComparison.Ordinal);
            name = fill ? raw[..^5] : raw;
            return true;
        }
        if (Map.TryGetValue(glyph, out var symbol))
        {
            (name, fill) = (symbol.Name, symbol.Fill);
            return true;
        }
        if (glyph.EndsWith("-fill", System.StringComparison.Ordinal)
            && Map.TryGetValue(glyph[..^5], out var baseSymbol))
        {
            (name, fill) = (baseSymbol.Name, true);
            return true;
        }
        (name, fill) = ("", false);
        return false;
    }

    private void Render()
    {
        string? data = null;
        bool stroked = false;

        if (TryResolve(Glyph, out var name, out var fill))
        {
            // Small glyphs sit beside semibold type on macOS; the bold weight keeps their
            // strokes from thinning out below a pixel at 11–14 px.
            var weight = fill ? AppIconLibrary.Fill : FontSize <= 14 ? AppIconLibrary.Bold : AppIconLibrary.Regular;
            weight.TryGetValue(name, out data);
        }
        else if (Custom.TryGetValue(Glyph, out data))
        {
            stroked = true;
        }

        if (data is null)
        {
            _vectorPath = null; _vectorHost = null; _renderedKey = null;
            Content = new TextBlock { Text = Glyph, FontFamily = new FontFamily("Segoe Fluent Icons"), FontSize = FontSize, Foreground = Foreground, IsTextScaleFactorEnabled = false };
            return;
        }

        string key = (stroked ? "s:" : "f:") + data;
        if (_renderedKey != key || !ReferenceEquals(Content, _vectorHost))
        {
            string attributes = stroked
                ? "StrokeThickness='1.8' StrokeLineJoin='Round' StrokeStartLineCap='Round' StrokeEndLineCap='Round'"
                : "";
            _vectorPath = (Microsoft.UI.Xaml.Shapes.Path)XamlReader.Load(
                $"<Path xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' Data='{data}' {attributes}/>");
            double grid = stroked ? 24 : 256;
            var canvas = new Canvas { Width = grid, Height = grid };
            canvas.Children.Add(_vectorPath);
            _vectorHost = new Viewbox { Child = canvas, Stretch = Stretch.Uniform };
            Content = _vectorHost;
            _renderedKey = key;
        }

        if (stroked) { _vectorPath!.Stroke = Foreground; _vectorPath.Fill = null; }
        else { _vectorPath!.Fill = Foreground; _vectorPath.Stroke = null; }
        _vectorHost!.Width = _vectorHost.Height = FontSize;
    }
}
