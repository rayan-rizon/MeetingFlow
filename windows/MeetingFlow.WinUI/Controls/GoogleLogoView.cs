using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Path = Microsoft.UI.Xaml.Shapes.Path;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Multi-colour Google "G" mark, a direct port of macOS
/// <c>UI/Components/GoogleLogoView.swift</c>. The Swift version draws four
/// filled sub-paths in an 18x18 space; the same coordinates are reproduced here
/// as path geometry inside a <see cref="Viewbox"/> so the mark scales cleanly
/// at every DPI.
///
/// The Windows sign-in screen previously substituted a gradient-filled letter
/// "G", which is both off-brand for Google and visually divergent from macOS.
/// </summary>
public sealed class GoogleLogoView : ContentControl
{
    /// <summary>Native design space of the Swift canvas.</summary>
    private const double DesignExtent = 18.0;

    private const string BluePath =
        "M 17.64,9.2 C 17.64,8.563 17.583,7.949 17.476,7.36 L 9,7.36 L 9,10.841 " +
        "L 13.844,10.841 C 13.635,11.966 13.001,12.919 12.048,13.558 " +
        "L 12.048,15.816 L 14.956,15.816 C 16.658,14.249 17.64,11.942 17.64,9.2 Z";

    private const string GreenPath =
        "M 9,18 C 11.43,18 13.467,17.194 14.956,15.816 L 12.048,13.558 " +
        "C 11.242,14.098 10.211,14.418 9,14.418 " +
        "C 6.656,14.418 4.672,12.834 3.964,10.707 L 0.957,13.039 " +
        "C 2.394,15.862 5.524,18 9,18 Z";

    private const string YellowPath =
        "M 3.964,10.706 C 3.784,10.166 3.682,9.589 3.682,9 " +
        "C 3.682,8.411 3.784,7.834 3.964,7.294 L 0.957,4.962 " +
        "C 0.347,6.177 0,7.548 0,9 C 0,10.452 0.347,11.823 0.957,13.038 " +
        "L 3.964,10.706 Z";

    private const string RedPath =
        "M 9,3.58 C 10.321,3.58 11.508,4.034 12.44,4.925 L 15.022,2.345 " +
        "C 13.463,0.891 11.426,0 9,0 C 5.483,0 2.443,2.017 0.957,4.962 " +
        "L 3.964,7.294 C 4.672,5.167 6.656,3.58 9,3.58 Z";

    public static readonly DependencyProperty LogoSizeProperty =
        DependencyProperty.Register(
            nameof(LogoSize), typeof(double), typeof(GoogleLogoView),
            new PropertyMetadata(16.0, OnLogoSizeChanged));

    /// <summary>Rendered edge length in logical pixels (macOS default: 15).</summary>
    public double LogoSize
    {
        get => (double)GetValue(LogoSizeProperty);
        set => SetValue(LogoSizeProperty, value);
    }

    private readonly Viewbox _viewbox = new() { Stretch = Stretch.Uniform };

    public GoogleLogoView()
    {
        var canvas = new Canvas { Width = DesignExtent, Height = DesignExtent };
        canvas.Children.Add(MakePath(BluePath, Color.FromArgb(0xFF, 0x42, 0x85, 0xF4)));
        canvas.Children.Add(MakePath(GreenPath, Color.FromArgb(0xFF, 0x34, 0xA8, 0x53)));
        canvas.Children.Add(MakePath(YellowPath, Color.FromArgb(0xFF, 0xFB, 0xBC, 0x05)));
        canvas.Children.Add(MakePath(RedPath, Color.FromArgb(0xFF, 0xEA, 0x43, 0x35)));

        _viewbox.Child = canvas;
        Content = _viewbox;

        IsTabStop = false;
        HorizontalAlignment = HorizontalAlignment.Center;
        VerticalAlignment = VerticalAlignment.Center;
        AutomationProperties.SetName(this, "Google");

        ApplyLogoSize();
    }

    private static Path MakePath(string data, Color fill) => new()
    {
        Data = (Geometry)XamlBindingHelper.ConvertValue(typeof(Geometry), data),
        Fill = new SolidColorBrush(fill),
    };

    private static void OnLogoSizeChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is GoogleLogoView view) view.ApplyLogoSize();
    }

    private void ApplyLogoSize()
    {
        double size = LogoSize > 0 ? LogoSize : 16.0;
        _viewbox.Width = size;
        _viewbox.Height = size;
        Width = size;
        Height = size;
    }
}
