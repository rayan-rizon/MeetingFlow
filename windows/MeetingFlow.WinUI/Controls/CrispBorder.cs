using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Marks a Border whose edges must land on whole pixels: it turns on layout rounding and leaves the
/// drawing to XAML's own Border renderer.
/// </summary>
/// <remarks>
/// This used to re-render the Border's fill and outline itself (a composition ShapeVisual drawn into a
/// 2x VisualSurface and scaled down). Measured on a 1920x1080 PC on 2026-12-05: at 100% scaling its
/// corners were no smoother than a native Border, and at 125% it dropped the bar pills' fill and drew
/// square blocks behind the keycaps. The native renderer is correct at every display scale.
/// </remarks>
public static class CrispBorder
{
    public static readonly DependencyProperty IsOnProperty =
        DependencyProperty.RegisterAttached("IsOn", typeof(bool), typeof(CrispBorder), new PropertyMetadata(false, OnChanged));

    public static bool GetIsOn(DependencyObject element) => (bool)element.GetValue(IsOnProperty);
    public static void SetIsOn(DependencyObject element, bool value) => element.SetValue(IsOnProperty, value);

    private static void OnChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is Border border && e.NewValue is true) border.UseLayoutRounding = true;
    }
}
