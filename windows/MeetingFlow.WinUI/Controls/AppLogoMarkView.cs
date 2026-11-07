using System;
using System.Numerics;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// macOS <c>AppLogoMarkView</c>: a solid brand-orange disc (size + 12) with a 0.32-alpha
/// white rim and a soft black drop shadow, carrying the shipped logo mark tinted
/// cream (#FFFAED). The mark is the same artwork as the app icon — not a redraw.
/// </summary>
public sealed partial class AppLogoMarkView : ContentControl
{
    private readonly Ellipse _disc;
    private readonly Grid _shadowHost;
    private readonly Image _mark;
    private XamlRoot? _observedRoot;

    public static readonly DependencyProperty LogoSizeProperty = DependencyProperty.Register(
        nameof(LogoSize), typeof(double), typeof(AppLogoMarkView), new PropertyMetadata(24.0, OnLogoSizeChanged));
    public double LogoSize { get => (double)GetValue(LogoSizeProperty); set => SetValue(LogoSizeProperty, value); }

    public AppLogoMarkView()
    {
        IsTabStop = false;
        BorderThickness = new Thickness(0);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(this, "Meeting Flow");
        _disc = new Ellipse
        {
            Fill = new SolidColorBrush(Color.FromArgb(255, 255, 85, 0)),
            Stroke = new SolidColorBrush(Color.FromArgb(82, 255, 255, 255)),
            StrokeThickness = 0.8,
        };
        _shadowHost = new Grid { IsHitTestVisible = false };
        _mark = new Image
        {
            Source = new BitmapImage(new Uri("ms-appx:///Assets/AppLogoMarkCream.png")) { DecodePixelType = DecodePixelType.Logical },
            Stretch = Stretch.Uniform,
            IsHitTestVisible = false,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
        };
        var root = new Grid();
        root.Children.Add(_shadowHost);
        root.Children.Add(_disc);
        root.Children.Add(_mark);
        Content = root;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        VerticalContentAlignment = VerticalAlignment.Stretch;
        Loaded += (_, _) =>
        {
            _observedRoot = XamlRoot;
            if (_observedRoot is not null) _observedRoot.Changed += RootChanged;
            ApplyLogoSize();
            AttachShadow();
        };
        Unloaded += (_, _) =>
        {
            if (_observedRoot is not null) _observedRoot.Changed -= RootChanged;
            _observedRoot = null;
        };
        ApplyLogoSize();
    }

    private static void OnLogoSizeChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        var view = (AppLogoMarkView)d;
        view.ApplyLogoSize();
        view.AttachShadow();
    }

    private void RootChanged(XamlRoot sender, XamlRootChangedEventArgs args) => ApplyLogoSize();

    private void ApplyLogoSize()
    {
        double size = Math.Max(0, LogoSize);
        Width = Height = _disc.Width = _disc.Height = _shadowHost.Width = _shadowHost.Height = size + 12;
        // The line-art runs to the corners of its square (ink reaches 1.31x the
        // half-side), so it must sit inside the backplate with air around it.
        // At `size + 2` the outer strokes landed ~1 px from the rim and read
        // as cropped; 0.62 of the backplate leaves ~4 px on the 36 px bar logo.
        _mark.Width = _mark.Height = (size + 12) * 0.62;
        if (_mark.Source is BitmapImage bitmap)
        {
            // Decode at the physical size so the mark stays sharp on every monitor.
            int pixels = (int)Math.Max(1, Math.Ceiling(_mark.Width * (XamlRoot?.RasterizationScale ?? 1)));
            bitmap.DecodePixelWidth = pixels;
        }
    }

    // macOS: .shadow(color: black @ 0.28, radius: 3, y: 2) under the disc.
    private void AttachShadow()
    {
        if (_disc.Width <= 0) return;
        try
        {
            var compositor = ElementCompositionPreview.GetElementVisual(_shadowHost).Compositor;
            var shadow = compositor.CreateDropShadow();
            shadow.BlurRadius = 4f;
            shadow.Opacity = 0.28f;
            shadow.Offset = new Vector3(0, 1, 0);
            shadow.Color = Color.FromArgb(255, 0, 0, 0);
            shadow.Mask = _disc.GetAlphaMask();

            var sprite = compositor.CreateSpriteVisual();
            sprite.Size = new Vector2((float)_disc.Width, (float)_disc.Height);
            sprite.Shadow = shadow;
            ElementCompositionPreview.SetElementChildVisual(_shadowHost, sprite);
        }
        catch
        {
            // Decorative only: an unsupported composition surface must never break the bar.
        }
    }
}
