using System.Collections.Generic;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;

namespace MeetingFlow.WinUI.Controls;

public enum AppIconWeight { Auto, Regular, Bold }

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
        // Compact answer actions, matching the meaning and outline weight of the Mac symbols.
        ["intent-clarify"] = "M5 3.5H19A2 2 0 0 1 21 5.5V15A2 2 0 0 1 19 17H10L5 21V17A2 2 0 0 1 3 15V5.5A2 2 0 0 1 5 3.5Z M9.5 8A2.5 2.5 0 0 1 14.5 8C14.5 10 12 10 12 12 M12 14V14.2",
        ["intent-shorter"] = "M3 5H21 M3 10H16 M3 15H12 M3 20H10 M15 18H22",
        ["intent-technical"] = "M4 4H20A1.5 1.5 0 0 1 21.5 5.5V18.5A1.5 1.5 0 0 1 20 20H4A1.5 1.5 0 0 1 2.5 18.5V5.5A1.5 1.5 0 0 1 4 4Z M6.5 8L10 11.5L6.5 15 M13 15H17.5",
        ["intent-result"] = "M3 3V21H22 M6 16L11 11L15 14L21 7 M16 7H21V12",
        ["intent-branch"] = "M6 3V14C6 18 9 20 13 20H20 M6 12C6 8 9 6 13 6H20 M17 3L20 6L17 9 M17 17L20 20L17 23",
        ["intent-next"] = "M22 12A10 10 0 1 1 2 12A10 10 0 1 1 22 12 M7 12H17 M13 8L17 12L13 16",
        ["intent-recap"] = "M3 5H21 M3 10H16 M3 15H21 M3 20H16",
        ["intent-checklist"] = "M3 5L4.5 6.5L7 3.5 M11 5H21 M3 12L4.5 13.5L7 10.5 M11 12H21 M3 19L4.5 20.5L7 17.5 M11 19H21",
        ["waveform-mic"] = "M2 10V14 M5 7V17 M8 3V21 M11 7V17 M14 10V14 M18 8A2 2 0 0 1 22 8V13A2 2 0 0 1 18 13Z M17 12V13A3 4 0 0 0 23 13V12 M20 17V21 M18 21H22",
        // Follow-up chips (SF hammer, quote.bubble, scope): no Phosphor twin in the generated library.
        ["function"] = "M15.5 4C12.5 3.2 11 5 10.5 8L9 19C8.6 21.2 7.2 21.6 5.5 21 M7 11H15 M15 14L21 21 M21 14L15 21",
        ["table"] = "M4.5 5H19.5A1.5 1.5 0 0 1 21 6.5V17.5A1.5 1.5 0 0 1 19.5 19H4.5A1.5 1.5 0 0 1 3 17.5V6.5A1.5 1.5 0 0 1 4.5 5Z M3 10H21 M3 14.5H21 M9 5V19",
        ["hammer"] = "M12.5 6.5L17.5 11.5 M9 10L14 15 M8 9L13 4L20 11L15 16Z M11.5 12.5L4 20L6 22L13.5 14.5",
        ["quotes"] = "M9.5 7.5H5V13H8.2C8.2 15.2 7.2 16.5 5 17 M19.5 7.5H15V13H18.2C18.2 15.2 17.2 16.5 15 17",
        // SF camera.viewfinder, circle.dotted and arrow.up.and.down, used by the capture panel states.
        ["camera-viewfinder"] = "M3 8V5.5A2.5 2.5 0 0 1 5.5 3H8 M16 3H18.5A2.5 2.5 0 0 1 21 5.5V8 M21 16V18.5A2.5 2.5 0 0 1 18.5 21H16 M8 21H5.5A2.5 2.5 0 0 1 3 18.5V16 M8 9.5H9.6L10.6 8.3H13.4L14.4 9.5H16A1 1 0 0 1 17 10.5V15A1 1 0 0 1 16 16H8A1 1 0 0 1 7 15V10.5A1 1 0 0 1 8 9.5Z M14 12.8A2 2 0 1 1 10 12.8A2 2 0 1 1 14 12.8",
        ["circle-dotted"] = "M21 12H21.01 M18.36 18.36H18.37 M12 21H12.01 M5.64 18.36H5.65 M3 12H3.01 M5.64 5.64H5.65 M12 3H12.01 M18.36 5.64H18.37",
        ["arrows-vertical"] = "M12 4V20 M8 8L12 4L16 8 M8 16L12 20L16 16",
        ["crosshair"] = "M22 12A10 10 0 1 1 2 12A10 10 0 1 1 22 12 M12 2V7 M12 17V22 M2 12H7 M17 12H22",
        ["boost"] = "M12 2L3 13H9L8 22L18 8H12Z M23 19A4 4 0 1 1 15 19A4 4 0 1 1 23 19 M19 17V19L21 20",
        // Calendar surfaces (SF video.fill, person.3, calendar, person.wave.2): the library has no
        // equivalents, so these are drawn on the same 24-unit grid and stroke weight.
        ["video"] = "M3 7.5A2.5 2.5 0 0 1 5.5 5H14A2.5 2.5 0 0 1 16.5 7.5V16.5A2.5 2.5 0 0 1 14 19H5.5A2.5 2.5 0 0 1 3 16.5Z M16.5 10.5L21 8V16L16.5 13.5",
        ["users"] = "M9 11A3.5 3.5 0 1 0 9 4A3.5 3.5 0 0 0 9 11Z M2.5 20C2.5 16.7 5.4 14.5 9 14.5S15.5 16.7 15.5 20 M16 4.4A3.4 3.4 0 0 1 16 10.8 M18 14.8C20.3 15.4 21.5 17.2 21.5 20",
        ["calendar"] = "M5.5 5H18.5A2.5 2.5 0 0 1 21 7.5V18.5A2.5 2.5 0 0 1 18.5 21H5.5A2.5 2.5 0 0 1 3 18.5V7.5A2.5 2.5 0 0 1 5.5 5Z M3 10H21 M8 3V6.5 M16 3V6.5",
        ["cloud-check"] = "M7 19A4.5 4.5 0 0 1 6.4 10.1A6.5 6.5 0 0 1 18.6 8.9A4.6 4.6 0 0 1 17.5 19Z M9.5 14.2L11.6 16.3L15.2 12.2",
        ["presentation"] = "M3 4H21 M5 4V14.5A1.5 1.5 0 0 0 6.5 16H17.5A1.5 1.5 0 0 0 19 14.5V4 M12 16V20.5 M8.5 20.5H15.5",
        // Clean stroked eye and eye-slash matching macOS SF Symbols eye / eye.slash
        ["eye"] = "M2 12C2 12 5 5 12 5C19 5 22 12 22 12C22 12 19 19 12 19C5 19 2 12 2 12Z M12 9A3 3 0 1 1 12 15A3 3 0 1 1 12 9",
        ["eye-slash"] = "M10.73 5.08A10.43 10.43 0 0 1 12 5C19 5 22 12 22 12C22 12 21.4 13 20.33 14.68 M6.61 6.61C4.5 8.2 2 12 2 12C2 12 5 19 12 19C14.07 19 15.96 18.39 17.39 17.39 M2 2L22 22 M9.88 9.88A3 3 0 1 0 14.12 14.12",
        ["dots-three"] = "M5.5 12A1 1 0 1 0 6.5 12A1 1 0 1 0 5.5 12 M11.5 12A1 1 0 1 0 12.5 12A1 1 0 1 0 11.5 12 M17.5 12A1 1 0 1 0 18.5 12A1 1 0 1 0 17.5 12",
        // SF sun.max and plusminus.and.divide-style calculator, on the same grid and stroke.
        ["sun"] = "M16 12A4 4 0 1 1 8 12A4 4 0 1 1 16 12 M12 2.5V4.5 M12 19.5V21.5 M2.5 12H4.5 M19.5 12H21.5 M5.3 5.3L6.7 6.7 M17.3 17.3L18.7 18.7 M5.3 18.7L6.7 17.3 M17.3 6.7L18.7 5.3",
        ["calculator"] = "M6.5 2.5H17.5A2 2 0 0 1 19.5 4.5V19.5A2 2 0 0 1 17.5 21.5H6.5A2 2 0 0 1 4.5 19.5V4.5A2 2 0 0 1 6.5 2.5Z M8 6H16V9.5H8Z M8.5 13.5H8.51 M12 13.5H12.01 M15.5 13.5H15.51 M8.5 17.5H8.51 M12 17.5H12.01 M15.5 17.5H15.51",
        ["pencil"] = "M16.5 3.5A2.1 2.1 0 0 1 19.5 6.5L7.5 18.5L3 20L4.5 15.5Z M14 6L18 10",
        ["wrench"] = "M14.7 6.3A4.5 4.5 0 0 0 8.5 11.9L3.5 16.9A1.5 1.5 0 0 0 5.6 19L10.6 14A4.5 4.5 0 0 0 16.2 7.8L14 10L12.5 8.5Z",
    };

    private readonly record struct Symbol(string Name, bool Fill = false);

    private static readonly Dictionary<string, Symbol> Map = new()
    {
        // Semantic names
        ["pencil"] = new("pencil"),
        ["wrench"] = new("wrench"),
        ["dots-three"] = new("dots-three"),
        ["calendar"] = new("calendar"),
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
        ["code"] = new("code"),
        ["sparkle"] = new("sparkle"),
        ["list-bullets"] = new("list-bullets"),
        ["hard-drives"] = new("hard-drives"),
        ["file-text"] = new("file-text"),
        ["chart-bar"] = new("chart-bar"),
        ["share-network"] = new("share-network"),
        ["desktop"] = new("desktop"),
        ["play"] = new("play"),
        ["warning"] = new("warning"),
        ["warning-fill"] = new("warning", true),
        ["circle"] = new("circle"),
        ["caret-left"] = new("caret-left"),
        ["caret-down"] = new("caret-down"),
        ["caret-right"] = new("caret-right"),
        ["app-window"] = new("app-window"),
        ["chats-circle"] = new("chats-circle"),
        ["chat-text"] = new("chat-text"),
        ["question"] = new("question"),
        ["x-circle"] = new("x-circle", true),
        ["keyboard"] = new("keyboard"),
        ["copy"] = new("copy"),
        ["check"] = new("check"),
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
        ["\uE70F"] = new("pencil"),
        ["\uE712"] = new("dots-three"),
        ["\uE714"] = new("video"),
        ["\uE71B"] = new("arrow-square-out"),
        ["\uE74A"] = new("arrow-counter-clockwise"),
        ["\uE790"] = new("palette"),
        ["\uE7F6"] = new("headphones"),
        ["\uE8A1"] = new("file-text"),
        ["\uE8B9"] = new("scan"),
        ["\uE8C7"] = new("credit-card"),
        ["\uE8D7"] = new("key"),
        ["\uE916"] = new("clock"),
        ["\uEA18"] = new("shield-check"),
        ["\uEA3A"] = new("circle", true),
        ["\uEA8F"] = new("bell"),
        ["\uED14"] = new("qr-code"),
        ["\uF781"] = new("microphone"),
        // Code points that still fell back to the Segoe font, a thinner design than every other icon (2026-12-06).
        ["\uE765"] = new("keyboard"),
        ["\uE930"] = new("check-circle"),
        ["\uE8FD"] = new("list-bullets"),
        ["\uE8D2"] = new("text-aa"),
        ["\uE787"] = new("calendar"),
        ["\uE706"] = new("sun"),
        ["\uE8EF"] = new("calculator"),
    };

    public static readonly DependencyProperty GlyphProperty = DependencyProperty.Register(
        nameof(Glyph), typeof(string), typeof(AppIcon), new PropertyMetadata("", Changed));
    public string Glyph { get => (string)GetValue(GlyphProperty); set => SetValue(GlyphProperty, value); }

    public static readonly DependencyProperty SymbolWeightProperty = DependencyProperty.Register(
        nameof(SymbolWeight), typeof(AppIconWeight), typeof(AppIcon), new PropertyMetadata(AppIconWeight.Auto, Changed));
    public AppIconWeight SymbolWeight { get => (AppIconWeight)GetValue(SymbolWeightProperty); set => SetValue(SymbolWeightProperty, value); }

    public AppIcon()
    {
        IsTabStop = false;
        IsHitTestVisible = false;
        UseLayoutRounding = true;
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
            var weight = ResolveWeight(fill);
            if (Custom.TryGetValue(name, out data)) stroked = true;
            else weight.TryGetValue(name, out data);
        }
        else if (Custom.TryGetValue(Glyph, out data))
        {
            stroked = true;
        }

        if (data is null)
        {
            _vectorPath = null; _vectorHost = null; _renderedKey = null;
            Content = new TextBlock
            {
                Text = Glyph,
                FontFamily = new FontFamily("Segoe Fluent Icons"),
                FontSize = FontSize,
                Foreground = Foreground,
                IsTextScaleFactorEnabled = false,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                LineStackingStrategy = LineStackingStrategy.BlockLineHeight,
                LineHeight = FontSize,
            };
            return;
        }

        string key = (stroked ? "s:" : "f:") + data;
        if (_renderedKey != key || !ReferenceEquals(Content, _vectorHost))
        {
            string attributes = stroked
                ? "StrokeLineJoin='Round' StrokeStartLineCap='Round' StrokeEndLineCap='Round'"
                : "";
            _vectorPath = (Microsoft.UI.Xaml.Shapes.Path)XamlReader.Load(
                $"<Path xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' Data='{data}' {attributes}/>");
            double grid = stroked ? 24 : 256;
            var canvas = new Canvas { Width = grid, Height = grid };
            canvas.Children.Add(_vectorPath);
            _vectorHost = new Viewbox
            {
                Child = canvas,
                Stretch = Stretch.Uniform,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                UseLayoutRounding = true,
            };
            Content = _vectorHost;
            _renderedKey = key;
        }

        if (stroked)
        {
            _vectorPath!.Stroke = Foreground; _vectorPath.Fill = null;
            _vectorPath.StrokeThickness = StrokeFor(FontSize);
        }
        else { _vectorPath!.Fill = Foreground; _vectorPath.Stroke = null; }
        _vectorHost!.Width = _vectorHost.Height = IconBox(FontSize);
    }

    /// <summary>
    /// Stroke of a hand-drawn 24-unit outline: 1.8 units, but never under one DIP once scaled. At 12 px the old fixed
    /// 1.8 drew 0.9 px and at 10 px 0.75 px, so small icons came out faint and soft at 100% scaling.
    /// </summary>
    internal static double StrokeFor(double size) => size <= 0 ? 1.8 : System.Math.Max(1.8, 24.0 / size);

    /// <summary>Icon box on whole DIPs: a 10.5 or 11.5 box put every edge on a half pixel at 100% and blurred it.</summary>
    internal static double IconBox(double size) => size <= 0 ? size : System.Math.Max(1, System.Math.Round(size));

    private Dictionary<string, string> ResolveWeight(bool fill) => fill ? AppIconLibrary.Fill : SymbolWeight switch
    {
        AppIconWeight.Regular => AppIconLibrary.Regular,
        AppIconWeight.Bold => AppIconLibrary.Bold,
        _ => FontSize <= 14 ? AppIconLibrary.Bold : AppIconLibrary.Regular,
    };
}
