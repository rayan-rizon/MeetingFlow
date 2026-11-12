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
        // The padding is the designer's (or a layout pass's, e.g. the bar stretching its buttons): the ring's
        // thickness is added on top of it, and the outline's margin is derived from it every time it changes, so
        // the stroke always hugs the outer edge instead of staying at whatever size the padding had at load.
        var requestedRadius = border.CornerRadius.TopLeft;
        var updatingRadius = false;
        var updatingPadding = false;
        var line = thickness.Left;
        void SyncPadding(Thickness designed)
        {
            // Whole pixels only. A Rectangle draws its stroke inside its own bounds, so the bounds are the Border's outer
            // edge exactly: reaching only half the line in (the old t/2) left every edge on a half pixel, which layout
            // rounding then pushed one pixel the wrong way on some sides (the fill poked out past the outline).
            outline.Margin = new Thickness(
                -(designed.Left + line), -(designed.Top + line),
                -(designed.Right + line), -(designed.Bottom + line));
            updatingPadding = true;
            border.Padding = new Thickness(designed.Left + line, designed.Top + line, designed.Right + line, designed.Bottom + line);
            updatingPadding = false;
        }
        border.BorderThickness = new Thickness(0);
        SyncPadding(border.Padding);
        border.RegisterPropertyChangedCallback(Border.PaddingProperty, (_, _) =>
        {
            if (!updatingPadding) SyncPadding(border.Padding);
        });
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
