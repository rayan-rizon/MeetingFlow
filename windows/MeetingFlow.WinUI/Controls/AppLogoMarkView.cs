using System;
using System.Numerics;
using Windows.Foundation;
using Microsoft.UI.Composition;
using MeetingFlow.WinUI.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// macOS <c>AppLogoMarkView</c>: a top-lit brand-orange disc (size + 12) rendered via
/// DirectComposition ShapeVisual (CrispBorder) with a soft black drop shadow, carrying the shared frosted-glass PNG.
/// Original image colors preserve the subtle glass shading.
/// </summary>
public sealed partial class AppLogoMarkView : ContentControl
{
    private readonly Border _disc;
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
        _disc = new Border
        {
            Background = LogoGradient(Color.FromArgb(255, 255, 122, 56), Color.FromArgb(255, 255, 85, 0), Color.FromArgb(255, 230, 77, 0)),
            BorderBrush = LogoGradient(Color.FromArgb(92, 255, 255, 255), Color.FromArgb(20, 255, 255, 255), Color.FromArgb(36, 0, 0, 0)),
            BorderThickness = new Thickness(1),
            UseLayoutRounding = true,
        };
        CrispBorder.SetIsOn(_disc, true);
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
        _disc.CornerRadius = new CornerRadius(frameSize / 2.0);
        _disc.Visibility = _shadowHost.Visibility = ShowsBackplate ? Visibility.Visible : Visibility.Collapsed;
        // The trimmed square asset leaves a 14% margin inside the circular backplate.
        _mark.Width = _mark.Height = ShowsBackplate ? frameSize * 0.72 : size;
        if (_mark.Source is BitmapImage bitmap)
        {
            // Decode at the physical size so the mark stays sharp on every monitor.
            int pixels = (int)Math.Max(1, Math.Ceiling(_mark.Width * UiZoom.ScaleFor(XamlRoot)));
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
            var shadowSize = (float)_disc.Width;
            var maskEllipse = compositor.CreateEllipseGeometry();
            maskEllipse.Center = new Vector2(shadowSize / 2f, shadowSize / 2f);
            maskEllipse.Radius = new Vector2(shadowSize / 2f, shadowSize / 2f);
            var maskShape = compositor.CreateSpriteShape(maskEllipse);
            maskShape.FillBrush = compositor.CreateColorBrush(Microsoft.UI.Colors.White);
            var maskVisual = compositor.CreateShapeVisual();
            maskVisual.Size = new Vector2(shadowSize, shadowSize);
            maskVisual.Shapes.Add(maskShape);
            var maskSurface = compositor.CreateVisualSurface();
            maskSurface.SourceVisual = maskVisual;
            maskSurface.SourceSize = new Vector2(shadowSize, shadowSize);

            var shadow = compositor.CreateDropShadow();
            shadow.BlurRadius = 4f;
            shadow.Opacity = 0.28f;
            shadow.Offset = new Vector3(0, 1, 0);
            shadow.Color = Color.FromArgb(255, 0, 0, 0);
            shadow.Mask = compositor.CreateSurfaceBrush(maskSurface);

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
