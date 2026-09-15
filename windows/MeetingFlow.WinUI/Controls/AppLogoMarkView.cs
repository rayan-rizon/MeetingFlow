using System;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Port of macOS <c>AppLogoMarkView.swift</c>.
///
/// The macOS mark is deliberately NOT a synthesized waveform: it is the shipped
/// <c>AppLogoMark.png</c> line art, used as an alpha <em>mask</em> and filled with a
/// near-white cream, sitting on a solid brand-orange disc. The Windows port used to
/// draw five white rectangles inside a gradient dome, which is why the two apps'
/// control bars did not read as the same product.
///
/// Exact macOS recipe reproduced here:
///   • disc      — Circle filled brandOrange (#FF5500), diameter <c>size + 12</c>
///   • rim       — stroke white@0.32, lineWidth 0.8
///   • mark      — AppLogoMark.png masked with Color(r:1, g:0.98, b:0.93) → #FFFAED,
///                 frame <c>size + 2</c>, aspect-fit
///
/// The tint is applied through a <see cref="CompositionMaskBrush"/> rather than an
/// <c>Image</c> element, because the PNG's own pixels are orange — drawn straight it
/// would be invisible against the orange disc. Masking is what makes it read cream,
/// the same way SwiftUI's <c>.mask(Image(...))</c> does.
/// </summary>
public sealed partial class AppLogoMarkView : ContentControl
{
    /// <summary>macOS <c>Color.brandOrange</c> — the web palette's #FF5500.</summary>
    private static readonly Color BrandOrange = Color.FromArgb(0xFF, 0xFF, 0x55, 0x00);

    /// <summary>macOS <c>markColor</c> — Color(red: 1, green: 0.98, blue: 0.93).</summary>
    private static readonly Color MarkCream = Color.FromArgb(0xFF, 0xFF, 0xFA, 0xED);

    private const string MarkUri = "ms-appx:///Assets/AppLogoMark.png";

    /// <summary>Source PNG is 256px; decode at full size so every placement downsamples.</summary>
    private const int MarkDecodePixels = 256;

    private readonly Ellipse _disc;
    private readonly Border _markHost;
    private readonly Grid _root;

    private SpriteVisual? _markVisual;
    private bool _markAttached;

    /// <summary>
    /// Logical mark size, matching the macOS <c>size</c> parameter. The drawn control
    /// is <c>size + 12</c> square (macOS sizes the backplate that way), so callers pass
    /// the same numbers the Swift call sites use — 16 for the minimized pill, 24 for the
    /// expanded control bar, 56 for the auth hero.
    /// </summary>
    public static readonly DependencyProperty LogoSizeProperty =
        DependencyProperty.Register(
            nameof(LogoSize),
            typeof(double),
            typeof(AppLogoMarkView),
            new PropertyMetadata(24.0, OnLogoSizeChanged));

    public double LogoSize
    {
        get => (double)GetValue(LogoSizeProperty);
        set => SetValue(LogoSizeProperty, value);
    }

    public AppLogoMarkView()
    {
        IsTabStop = false;
        Background = null;
        BorderThickness = new Thickness(0);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(this, "Meeting Flow");

        _disc = new Ellipse
        {
            Fill = new SolidColorBrush(BrandOrange),
            // macOS: Circle().stroke(Color.white.opacity(0.32), lineWidth: 0.8)
            Stroke = new SolidColorBrush(Color.FromArgb(0x52, 0xFF, 0xFF, 0xFF)),
            StrokeThickness = 0.8,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
        };

        _markHost = new Border
        {
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            Background = null,
            IsHitTestVisible = false,
        };

        _root = new Grid();
        _root.Children.Add(_disc);
        _root.Children.Add(_markHost);

        Content = _root;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        VerticalContentAlignment = VerticalAlignment.Stretch;

        _markHost.SizeChanged += (_, _) => SizeMarkVisual();
        Loaded += (_, _) =>
        {
            AttachMarkVisual();
            SizeMarkVisual();
        };
        Unloaded += (_, _) => DetachMarkVisual();

        ApplyLogoSize();
    }

    private static void OnLogoSizeChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
        => ((AppLogoMarkView)d).ApplyLogoSize();

    private void ApplyLogoSize()
    {
        // macOS frames the whole mark at size + 12 and the glyph at size + 2.
        var footprint = LogoSize + 12;
        var glyph = LogoSize + 2;

        Width = footprint;
        Height = footprint;

        _disc.Width = footprint;
        _disc.Height = footprint;

        _markHost.Width = glyph;
        _markHost.Height = glyph;

        SizeMarkVisual();
    }

    private void AttachMarkVisual()
    {
        if (_markAttached) return;

        try
        {
            var compositor = ElementCompositionPreview.GetElementVisual(_markHost).Compositor;

            // The PNG supplies only the alpha channel; the colour comes from the source
            // brush. This is the composition equivalent of SwiftUI's `.mask(Image(...))`.
            //
            // Decode at a fixed high resolution rather than letting the surface pick a size
            // from the element: the mark is drawn at 18–58px but must stay crisp on a 200%
            // display and inside the 56px auth hero, and a surface decoded to the small
            // logical size is what made the mark look pixelated.
            var surface = LoadedImageSurface.StartLoadFromUri(
                new Uri(MarkUri), new Windows.Foundation.Size(MarkDecodePixels, MarkDecodePixels));
            var surfaceBrush = compositor.CreateSurfaceBrush(surface);
            surfaceBrush.Stretch = CompositionStretch.Uniform;

            var maskBrush = compositor.CreateMaskBrush();
            maskBrush.Source = compositor.CreateColorBrush(MarkCream);
            maskBrush.Mask = surfaceBrush;

            _markVisual = compositor.CreateSpriteVisual();
            _markVisual.Brush = maskBrush;

            ElementCompositionPreview.SetElementChildVisual(_markHost, _markVisual);
            _markAttached = true;
        }
        catch
        {
            // A missing asset must not take the control bar down with it; the orange
            // disc alone still reads as the app mark.
            _markAttached = false;
        }
    }

    private void DetachMarkVisual()
    {
        if (!_markAttached) return;
        try
        {
            ElementCompositionPreview.SetElementChildVisual(_markHost, null);
            _markVisual?.Dispose();
        }
        catch { /* teardown is best-effort */ }
        _markVisual = null;
        _markAttached = false;
    }

    private void SizeMarkVisual()
    {
        if (_markVisual is null) return;
        var glyph = (float)Math.Max(0, LogoSize + 2);
        _markVisual.Size = new System.Numerics.Vector2(glyph, glyph);
    }
}
