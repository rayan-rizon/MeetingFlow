using System;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Scales its content by <see cref="Zoom"/> as a layout transform: the child is laid out in a box
/// <c>1/Zoom</c> the size of the panel and drawn <c>Zoom</c> times larger, so it exactly fills the panel
/// and reports its zoomed size to whatever hosts the panel (a window or a flyout). XAML draws text and
/// vector shapes at the final scale, so nothing is bitmap-stretched.
/// </summary>
public sealed class ZoomPanel : Panel
{
    public static readonly DependencyProperty ZoomProperty = DependencyProperty.Register(
        nameof(Zoom), typeof(double), typeof(ZoomPanel), new PropertyMetadata(1.0, OnZoomChanged));

    public double Zoom
    {
        get => (double)GetValue(ZoomProperty);
        set => SetValue(ZoomProperty, value);
    }

    private double SafeZoom => Zoom is > 0 and < 10 ? Zoom : 1.0;

    private static void OnZoomChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        var panel = (ZoomPanel)d;
        panel.InvalidateMeasure();
        panel.InvalidateArrange();
    }

    private static Size Divide(Size size, double zoom) => new(
        double.IsInfinity(size.Width) ? double.PositiveInfinity : size.Width / zoom,
        double.IsInfinity(size.Height) ? double.PositiveInfinity : size.Height / zoom);

    protected override Size MeasureOverride(Size availableSize)
    {
        var zoom = SafeZoom;
        var desired = new Size();
        foreach (var child in Children)
        {
            child.Measure(Divide(availableSize, zoom));
            desired.Width = Math.Max(desired.Width, child.DesiredSize.Width * zoom);
            desired.Height = Math.Max(desired.Height, child.DesiredSize.Height * zoom);
        }
        return desired;
    }

    protected override Size ArrangeOverride(Size finalSize)
    {
        var zoom = SafeZoom;
        var inner = Divide(finalSize, zoom);
        foreach (var child in Children)
        {
            if (child.RenderTransform is not ScaleTransform scale)
                child.RenderTransform = scale = new ScaleTransform();
            scale.ScaleX = scale.ScaleY = zoom;
            child.Arrange(new Rect(0, 0, inner.Width, inner.Height));
        }
        return finalSize;
    }
}
