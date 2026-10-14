using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Automation;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.Controls;

/// <summary>Retains price-card identity and transitions billing text without rebuilding the layout.</summary>
public sealed class AnimatedPriceText : ContentControl
{
    private readonly Grid _surface = new() { MinHeight = 32 };
    private readonly Grid _digits = new();
    private readonly TextBlock _suffix = new() { Text = "/mo", FontSize = 10, Opacity = .65, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(3, 4, 0, 0) };
    public static readonly DependencyProperty TextProperty = DependencyProperty.Register(
        nameof(Text), typeof(string), typeof(AnimatedPriceText), new PropertyMetadata("", Changed));
    public string Text { get => (string)GetValue(TextProperty); set => SetValue(TextProperty, value); }
    public AnimatedPriceText()
    {
        _surface.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        _surface.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        _surface.Children.Add(_digits); Grid.SetColumn(_suffix, 1); _surface.Children.Add(_suffix);
        _suffix.SetBinding(TextBlock.ForegroundProperty, new Microsoft.UI.Xaml.Data.Binding { Source = this, Path = new PropertyPath("Foreground") });
        Content = _surface; HorizontalContentAlignment = HorizontalAlignment.Stretch;
    }
    private static void Changed(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        var owner = (AnimatedPriceText)d;
        // Cancel previous transitions on rapid toggles; at most two layers are retained.
        while (owner._digits.Children.Count > 1) owner._digits.Children.RemoveAt(0);
        var previous = owner._digits.Children.Count == 0 ? null : owner._digits.Children[0];
        var next = new TextBlock { Text = ((string)e.NewValue).Replace(" / month", ""), FontSize = 21,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold, Foreground = owner.Foreground };
        next.SetBinding(TextBlock.ForegroundProperty, new Microsoft.UI.Xaml.Data.Binding { Source = owner, Path = new PropertyPath("Foreground") });
        owner._digits.Children.Add(next);
        AutomationProperties.SetName(owner, (string)e.NewValue);
        owner._suffix.Visibility = next.Text is "$0" or "$0.00" ? Visibility.Collapsed : Visibility.Visible;
        if (previous is not null && owner.IsLoaded && !AnimationHelper.ReducedMotion)
        {
            AnimationHelper.FadeOut(previous, System.TimeSpan.FromMilliseconds(180),
                () => { if (owner._digits.Children.Contains(previous)) owner._digits.Children.Remove(previous); });
            AnimationHelper.Reveal(next, System.TimeSpan.FromMilliseconds(280), rise: 6);
        }
        else if (previous is not null) owner._digits.Children.Remove(previous);
    }
}
