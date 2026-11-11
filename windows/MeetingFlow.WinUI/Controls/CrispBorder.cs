using System;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Data;
using Microsoft.UI.Xaml.Shapes;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Draws a Border's outline as a stroked Rectangle instead of the Border's own ring.
/// A ring is the difference of two separately anti-aliased rounded shapes, so on a curve its coverage drifts from
/// pixel to pixel and a 1px hairline looks dotted at 100% scale. A Rectangle strokes inside its own bounds with one
/// even coverage and lands on exactly one pixel row. The border keeps its size: the ring's thickness moves into
/// padding, and the outline is bound to the Border's brush so theme changes still repaint it.
/// </summary>
public static class CrispBorder
{
    public static readonly DependencyProperty IsOnProperty =
        DependencyProperty.RegisterAttached("IsOn", typeof(bool), typeof(CrispBorder), new PropertyMetadata(false, OnChanged));

    public static bool GetIsOn(DependencyObject element) => (bool)element.GetValue(IsOnProperty);
    public static void SetIsOn(DependencyObject element, bool value) => element.SetValue(IsOnProperty, value);

    private static void OnChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is not Border border || e.NewValue is not true) return;
        if (border.IsLoaded) Apply(border);
        else border.Loaded += OnLoaded;
    }

    private static void OnLoaded(object sender, RoutedEventArgs e)
    {
        var border = (Border)sender;
        border.Loaded -= OnLoaded;
        Apply(border);
    }

    private static void Apply(Border border)
    {
        if (border.Child is Grid { Tag: "CrispBorderHost" }) return;
        var thickness = border.BorderThickness;
        if (thickness.Left <= 0 || thickness.Left != thickness.Top || thickness.Top != thickness.Right || thickness.Right != thickness.Bottom) return;

        var content = border.Child;
        border.Child = null;
        var host = new Grid { Tag = "CrispBorderHost" };
        if (content is not null) host.Children.Add(content);

        var outline = new Rectangle { StrokeThickness = thickness.Left, IsHitTestVisible = false };
        outline.SetBinding(Shape.StrokeProperty, new Binding { Source = border, Path = new PropertyPath(nameof(Border.BorderBrush)) });
        host.Children.Add(outline);

        // The ring's thickness and the Border's padding both inset the content; the outline reaches the outer edge.
        var padding = border.Padding;
        var requestedRadius = border.CornerRadius.TopLeft;
        var updatingRadius = false;
        outline.Margin = new Thickness(
            -(padding.Left + thickness.Left / 2.0),
            -(padding.Top + thickness.Top / 2.0),
            -(padding.Right + thickness.Right / 2.0),
            -(padding.Bottom + thickness.Bottom / 2.0));
        border.BorderThickness = new Thickness(0);
        border.Padding = new Thickness(padding.Left + thickness.Left, padding.Top + thickness.Top, padding.Right + thickness.Right, padding.Bottom + thickness.Bottom);
        border.Child = host;

        void Round()
        {
            var height = border.ActualHeight;
            var width = border.ActualWidth;
            if (height <= 0 || width <= 0) return;
            if (requestedRadius <= 0 && border.CornerRadius.TopLeft > 0)
            {
                requestedRadius = border.CornerRadius.TopLeft;
            }
            var outerR = Math.Max(0, Math.Min(requestedRadius > 0 ? requestedRadius : height / 2, Math.Min(width, height) / 2));
            if (Math.Abs(border.CornerRadius.TopLeft - outerR) > 0.01)
            {
                updatingRadius = true;
                border.CornerRadius = new CornerRadius(outerR);
                updatingRadius = false;
            }
            var r = Math.Max(0, outerR - thickness.Left / 2.0);
            outline.RadiusX = outline.RadiusY = r;
        }
        border.SizeChanged += (_, _) => Round();
        border.RegisterPropertyChangedCallback(Border.CornerRadiusProperty, (_, _) =>
        {
            if (updatingRadius) return;
            requestedRadius = border.CornerRadius.TopLeft;
            Round();
        });
        border.RegisterPropertyChangedCallback(Border.BorderThicknessProperty, (_, _) =>
        {
            if (border.BorderThickness.Left != 0 || border.BorderThickness.Top != 0 || border.BorderThickness.Right != 0 || border.BorderThickness.Bottom != 0)
            {
                border.BorderThickness = new Thickness(0);
            }
        });
        Round();
    }
}
