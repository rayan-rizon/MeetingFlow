using System;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>Brand disc with an optical vector variant of the shared robot/camera mark.</summary>
public sealed partial class AppLogoMarkView : ContentControl
{
    private readonly Ellipse _disc;
    private readonly Image _mark;
    private readonly SvgImageSource _source;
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
        _source = new SvgImageSource(new Uri("ms-appx:///Assets/AppLogoMark.svg"));
        _mark = new Image { Source = _source, Stretch = Stretch.Uniform, IsHitTestVisible = false,
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        var root = new Grid();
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
        };
        Unloaded += (_, _) =>
        {
            if (_observedRoot is not null) _observedRoot.Changed -= RootChanged;
            _observedRoot = null;
        };
        ApplyLogoSize();
    }

    private static void OnLogoSizeChanged(DependencyObject d, DependencyPropertyChangedEventArgs e) => ((AppLogoMarkView)d).ApplyLogoSize();
    private void RootChanged(XamlRoot sender, XamlRootChangedEventArgs args) => ApplyLogoSize();
    private void ApplyLogoSize()
    {
        Width = Height = _disc.Width = _disc.Height = Math.Max(0, LogoSize) + 12;
        _mark.Width = _mark.Height = Math.Max(0, LogoSize) + 2;
        // Render curves at physical display size, including monitor/DPI changes.
        var pixels = (uint)Math.Max(1, Math.Ceiling(_mark.Width * (XamlRoot?.RasterizationScale ?? 1)));
        _source.RasterizePixelWidth = pixels;
        _source.RasterizePixelHeight = pixels;
    }
}
