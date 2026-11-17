using System;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.ApplicationModel.DataTransfer;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// The "Copy" to "Copied" beat (macOS copyButton + CopyConfirmation): a small capsule that copies its text and says
/// "Copied" in green for 1.5 s. A second copy inside the hold restarts the clock instead of being cut short.
/// </summary>
public sealed class CopyCapsule : Button
{
    public static readonly DependencyProperty CopyTextProperty = DependencyProperty.Register(
        nameof(CopyText), typeof(string), typeof(CopyCapsule), new PropertyMetadata(""));
    public string CopyText { get => (string)GetValue(CopyTextProperty); set => SetValue(CopyTextProperty, value); }

    private readonly AppIcon _icon = new() { Glyph = "copy", FontSize = 10 };
    private readonly TextBlock _label = new() { Text = "Copy", FontSize = 9, FontWeight = Microsoft.UI.Text.FontWeights.Medium, VerticalAlignment = VerticalAlignment.Center };
    private readonly DispatcherTimer _hold = new() { Interval = TimeSpan.FromMilliseconds(1500) };

    public CopyCapsule()
    {
        MinHeight = 0; MinWidth = 0;
        // Reserve the width of "Copied" so the capsule does not grow (and shove its neighbours) when it confirms.
        var probe = new TextBlock { Text = "Copied", FontSize = 9, FontWeight = Microsoft.UI.Text.FontWeights.Medium };
        probe.Measure(new Windows.Foundation.Size(double.PositiveInfinity, double.PositiveInfinity));
        _label.MinWidth = Math.Ceiling(probe.DesiredSize.Width);
        Padding = new Thickness(6, 3, 6, 3);
        BorderThickness = new Thickness(0);
        Content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 3, Children = { _icon, _label } };
        SizeChanged += (_, e) => CornerRadius = new CornerRadius(e.NewSize.Height / 2);
        Click += (_, _) => Copy();
        _hold.Tick += (_, _) => { _hold.Stop(); Reset(); };
        Unloaded += (_, _) => _hold.Stop();
        Loaded += (_, _) => Reset();
        ActualThemeChanged += (_, _) => Reset();
        ButtonMotion.SetIsOn(this, true);
    }

    private static Microsoft.UI.Xaml.Media.Brush Resource(string key, Microsoft.UI.Xaml.Media.Brush fallback) =>
        Application.Current.Resources.TryGetValue(key, out var value) && value is Microsoft.UI.Xaml.Media.Brush brush ? brush : fallback;

    private void Reset()
    {
        var secondary = Resource("TextSecondary", new SolidColorBrush(Microsoft.UI.Colors.Gray));
        Background = Resource("CaptureTabGroupBackground", new SolidColorBrush(Microsoft.UI.Colors.Transparent));
        Foreground = secondary;
        _icon.Glyph = "copy";
        _label.Text = "Copy";
    }

    private void Copy()
    {
        var text = CopyText;
        if (string.IsNullOrEmpty(text)) return;
        var package = new DataPackage();
        package.SetText(text);
        Clipboard.SetContent(package);
        // Shown in the success colour for the hold; a repeat restarts it.
        Foreground = Resource("StatusSuccess", new SolidColorBrush(Microsoft.UI.Colors.LimeGreen));
        _icon.Glyph = "check";
        _label.Text = "Copied";
        _hold.Stop();
        _hold.Start();
    }

    /// <summary>Back to "Copy" at once, for when the copied text is no longer what is on screen.</summary>
    public void ResetNow() { _hold.Stop(); Reset(); }
}
