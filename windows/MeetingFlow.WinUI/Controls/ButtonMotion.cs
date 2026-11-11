using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// The macOS button feel in one place: a critically damped spring dips the button to 0.97 while pressed and
/// releases without a wobble. Styles opt in with <c>controls:ButtonMotion.IsOn</c>, so every button gets it
/// instead of the dozen that were wired by hand. Reduce Motion is honoured by the helper.
/// </summary>
public static class ButtonMotion
{
    public static readonly DependencyProperty IsOnProperty =
        DependencyProperty.RegisterAttached("IsOn", typeof(bool), typeof(ButtonMotion), new PropertyMetadata(false, OnChanged));

    public static bool GetIsOn(DependencyObject element) => (bool)element.GetValue(IsOnProperty);
    public static void SetIsOn(DependencyObject element, bool value) => element.SetValue(IsOnProperty, value);

    private static void OnChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is not Button button || e.NewValue is not true) return;
        // Wire once the visual exists; a button may already carry its own hover wiring, which wins.
        if (button.IsLoaded) Attach(button);
        else button.Loaded += OnLoaded;
    }

    private static void OnLoaded(object sender, RoutedEventArgs e)
    {
        var button = (Button)sender;
        button.Loaded -= OnLoaded;
        Attach(button);
    }

    private static void Attach(Button button)
    {
        if (button.OpacityTransition != null || button.ScaleTransition != null || button.TranslationTransition != null || button.RotationTransition != null)
        {
            return;
        }
        AnimationHelper.ApplyHoverScale(button, 1f, 0.97f);
    }
}
