using System;
using System.Numerics;
using Windows.Foundation;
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
/// macOS <c>AppLogoMarkView</c>: a top-lit brand-orange disc (size + 12) with a subtle liquid
/// double rim and a soft black drop shadow, carrying the shared frosted-glass PNG.
/// Original image colors preserve the subtle glass shading.
/// </summary>
public sealed partial class AppLogoMarkView : ContentControl
{
    private readonly Ellipse _disc;
    private readonly Ellipse _innerRim;
    private readonly Grid _shadowHost;
    private readonly Image _mark;
    private XamlRoot? _observedRoot;

    public static readonly DependencyProperty LogoSizeProperty = DependencyProperty.Register(
        nameof(LogoSize), typeof(double), typeof(AppLogoMarkView), new PropertyMetadata(24.0, OnLogoSizeChanged));
    public double LogoSize { get => (double)GetValue(LogoSizeProperty); set => SetValue(LogoSizeProperty, value); }

    public static readonly DependencyProperty ShowsBackplateProperty = DependencyProperty.Register(
        nameof(ShowsBackplate), typeof(bool), typeof(AppLogoMarkView), new PropertyMetadata(true, OnLogoStyleChanged));
    public bool ShowsBackplate { get => (bool)GetValue(ShowsBackplateProperty); set => SetValue(ShowsBackplateProperty, value); }

    public AppLogoMarkView()
    {
        IsTabStop = false;
        BorderThickness = new Thickness(0);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(this, "Meeting Flow");
        _disc = new Ellipse
        {
            Fill = LogoGradient(Color.FromArgb(255, 255, 122, 56), Color.FromArgb(255, 255, 85, 0), Color.FromArgb(255, 230, 77, 0)),
            Stroke = LogoGradient(Color.FromArgb(122, 255, 255, 255), Color.FromArgb(20, 255, 255, 255), Color.FromArgb(46, 0, 0, 0)),
            StrokeThickness = 0.9,
        };
        _innerRim = new Ellipse
        {
            Stroke = LogoGradient(Color.FromArgb(51, 255, 255, 255), Color.FromArgb(0, 255, 255, 255), Color.FromArgb(26, 255, 255, 255)),
            StrokeThickness = 0.45,
            Margin = new Thickness(1.6),
            IsHitTestVisible = false,
        };
        _shadowHost = new Grid { IsHitTestVisible = false };
        _mark = new Image
        {
            Stretch = Stretch.Uniform,
            IsHitTestVisible = false,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
        };
        var root = new Grid();
        root.Children.Add(_shadowHost);
        root.Children.Add(_disc);
        root.Children.Add(_innerRim);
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
        ApplyLogoStyle();
        ApplyLogoSize();
    }

    private static LinearGradientBrush LogoGradient(Color top, Color middle, Color bottom) => new()
    {
        StartPoint = new Point(0, 0), EndPoint = new Point(1, 1),
        GradientStops =
        {
            new GradientStop { Color = top, Offset = 0 },
            new GradientStop { Color = middle, Offset = 0.5 },
            new GradientStop { Color = bottom, Offset = 1 },
        },
    };

    private static void OnLogoSizeChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        var view = (AppLogoMarkView)d;
        view.ApplyLogoSize();
        view.AttachShadow();
    }

    private static void OnLogoStyleChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        var view = (AppLogoMarkView)d;
        view.ApplyLogoStyle();
        view.ApplyLogoSize();
    }

    private void RootChanged(XamlRoot sender, XamlRootChangedEventArgs args) => ApplyLogoSize();

    private void ApplyLogoSize()
    {
        double size = Math.Max(0, LogoSize);
        double frameSize = ShowsBackplate ? size + 12 : size;
        Width = Height = frameSize;
        _disc.Width = _disc.Height = _shadowHost.Width = _shadowHost.Height = ShowsBackplate ? frameSize : 0;
        _disc.Visibility = _innerRim.Visibility = _shadowHost.Visibility = ShowsBackplate ? Visibility.Visible : Visibility.Collapsed;
        // The trimmed square asset leaves a 14% margin inside the circular backplate.
        _mark.Width = _mark.Height = ShowsBackplate ? frameSize * 0.72 : size;
        if (_mark.Source is BitmapImage bitmap)
        {
            // Decode at the physical size so the mark stays sharp on every monitor.
            int pixels = (int)Math.Max(1, Math.Ceiling(_mark.Width * (XamlRoot?.RasterizationScale ?? 1)));
            bitmap.DecodePixelWidth = pixels;
        }
    }

    private void ApplyLogoStyle()
    {
        string imageName = ShowsBackplate ? "FrostedControlBarLogo.png" : "AppLogoMark.png";
        _mark.Source = new BitmapImage(new Uri($"ms-appx:///Assets/{imageName}"))
        {
            DecodePixelType = DecodePixelType.Logical,
        };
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
