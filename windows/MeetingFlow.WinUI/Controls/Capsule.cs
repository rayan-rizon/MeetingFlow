using Microsoft.UI.Xaml;
using System;
using Microsoft.UI.Xaml.Controls;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// A macOS Capsule() is fully round at any height. XAML corner radii do not clamp that way (a radius larger than
/// half the height bends the ends into points), so a capsule control follows its own height instead.
/// </summary>
public static class Capsule
{
    public static readonly DependencyProperty IsOnProperty =
        DependencyProperty.RegisterAttached("IsOn", typeof(bool), typeof(Capsule), new PropertyMetadata(false, OnChanged));

    public static bool GetIsOn(DependencyObject element) => (bool)element.GetValue(IsOnProperty);
    public static void SetIsOn(DependencyObject element, bool value) => element.SetValue(IsOnProperty, value);

    private static void OnChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is not Control control) return;
        control.SizeChanged -= OnSizeChanged;
        if (e.NewValue is not true) return;
        control.SizeChanged += OnSizeChanged;
        control.RegisterPropertyChangedCallback(Control.BorderThicknessProperty, (_, _) => Apply(control));
        Apply(control);
    }

    private static void OnSizeChanged(object sender, SizeChangedEventArgs e) => Apply((Control)sender);

    private static void Apply(Control control)
    {
        control.UseLayoutRounding = true;
        var height = control.ActualHeight;
        if (height <= 0) return;
        var radius = new CornerRadius(height / 2);
        if (control.CornerRadius != radius) control.CornerRadius = radius;
        // Keep template Surface aligned with OuterBorderEdge and honor BorderThickness == 0 for borderless pills.
        if (Find(control, "Surface") is Border surface)
        {
            surface.BackgroundSizing = BackgroundSizing.OuterBorderEdge;
            surface.BorderThickness = control.BorderThickness;
        }
        if (Find(control, "Outline") is Microsoft.UI.Xaml.Shapes.Rectangle outline)
        {
            outline.RadiusX = outline.RadiusY = Math.Max(0, height / 2 - 0.5);
            // A borderless button (the Sign up tab, the password eye) has no outline at all.
            var line = control.BorderThickness.Left;
            outline.StrokeThickness = line;
            outline.Visibility = line > 0 ? Visibility.Visible : Visibility.Collapsed;
        }
    }

    private static FrameworkElement? Find(DependencyObject root, string name)
    {
        var count = Microsoft.UI.Xaml.Media.VisualTreeHelper.GetChildrenCount(root);
        for (var i = 0; i < count; i++)
        {
            var child = Microsoft.UI.Xaml.Media.VisualTreeHelper.GetChild(root, i);
            if (child is FrameworkElement fe && fe.Name == name) return fe;
            if (Find(child, name) is { } found) return found;
        }
        return null;
    }
}
