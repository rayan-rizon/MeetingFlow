using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// The idle control bar as it looks on screen after setup: logo, Start Meeting, the transcript button with
/// its shortcut, the profile chip and settings. It never starts anything. The transcript button reads
/// "Transcript" (its icon fills while the transcript is open), and rings in orange for a moment when
/// the shortcut is pressed. macOS parity: <c>ControlBarPreview</c>.
/// </summary>
public sealed class OnboardingControlBarPreview : UserControl
{
    private readonly Border _shell = new() { Width = 470, CornerRadius = new CornerRadius(24), BorderThickness = new Thickness(1), Padding = new Thickness(12, 9, 12, 9) };
    private readonly Image _logo = new() { Width = 26, Height = 26, VerticalAlignment = VerticalAlignment.Center };
    private readonly Border _transcript = new() { CornerRadius = new CornerRadius(20), Padding = new Thickness(10, 6, 10, 6), VerticalAlignment = VerticalAlignment.Center };
    private readonly FontIcon _transcriptIcon = new() { FontSize = 12 };
    private readonly TextBlock _transcriptText = new() { FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold };
    private readonly Border _keycap = new() { CornerRadius = new CornerRadius(6), Padding = new Thickness(6, 1, 6, 1) };
    private readonly TextBlock _keycapText = new() { FontFamily = new FontFamily("Cascadia Mono"), FontSize = 11 };
    private readonly Border[] _dividers = { new() { Width = 1, Height = 20 }, new() { Width = 1, Height = 20 } };
    private readonly FontIcon _profile = new() { Glyph = "", FontSize = 14 };
    private readonly FontIcon _chevron = new() { Glyph = "", FontSize = 9 };
    private readonly FontIcon _gear = new() { Glyph = "", FontSize = 13 };
    private bool _dark = true;
    private bool _visible = true;
    private bool _down;

    public OnboardingControlBarPreview()
    {
        IsHitTestVisible = false;
        var row = new Grid { ColumnSpacing = 7 };
        for (int i = 0; i < 10; i++) row.ColumnDefinitions.Add(new ColumnDefinition { Width = i == 5 ? new GridLength(1, GridUnitType.Star) : GridLength.Auto });

        Place(row, _logo, 0);
        Place(row, BuildStartMeeting(), 1);
        Place(row, _dividers[0], 2);

        var transcriptRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 7 };
        transcriptRow.Children.Add(_transcriptIcon);
        transcriptRow.Children.Add(_transcriptText);
        _keycap.Child = _keycapText;
        transcriptRow.Children.Add(_keycap);
        _transcript.Child = transcriptRow;
        Place(row, _transcript, 3);

        Place(row, new Border { Width = 4 }, 4);
        Place(row, _dividers[1], 6);
        var profile = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, Padding = new Thickness(8, 6, 8, 6), VerticalAlignment = VerticalAlignment.Center };
        profile.Children.Add(_profile); profile.Children.Add(_chevron);
        Place(row, profile, 7);
        _gear.Width = 28; _gear.VerticalAlignment = VerticalAlignment.Center; _gear.HorizontalAlignment = HorizontalAlignment.Center;
        Place(row, _gear, 8);

        _shell.Child = row;
        Content = _shell;
        ApplyTheme(dark: true);
    }

    /// <summary>The app icon shown at the bar's leading edge.</summary>
    public ImageSource? Icon { set => _logo.Source = value; }

    /// <summary>The transcript shortcut, shown as a key cap on the button.</summary>
    public string ShortcutLabel { set => _keycapText.Text = value; }

    public void SetState(bool transcriptVisible, bool shortcutDown)
    {
        _visible = transcriptVisible; _down = shortcutDown;
        _transcriptText.Text = "Transcript";
        _transcriptIcon.Glyph = transcriptVisible ? "" : "";
        ApplyTheme(_dark);
    }

    /// <summary>Called when the window opens and whenever the palette changes.</summary>
    public void ApplyTheme(bool dark)
    {
        _dark = dark;
        Color Ink(byte alpha) => dark ? Color.FromArgb(alpha, 255, 255, 255) : Color.FromArgb(alpha, 0, 0, 0);
        var fg = new SolidColorBrush(dark ? Color.FromArgb(255, 242, 242, 243) : Color.FromArgb(255, 17, 17, 19));
        _shell.Background = new SolidColorBrush(dark ? Color.FromArgb(235, 28, 28, 31) : Color.FromArgb(235, 255, 255, 255));
        _shell.BorderBrush = new SolidColorBrush(Ink(dark ? (byte)33 : (byte)38));
        foreach (var divider in _dividers) divider.Background = new SolidColorBrush(Ink(dark ? (byte)46 : (byte)46));
        _transcript.Background = new SolidColorBrush(_down ? Color.FromArgb(46, 255, 85, 0) : Ink(dark ? (byte)8 : (byte)6));
        _transcript.BorderBrush = new SolidColorBrush(_down ? Color.FromArgb(255, 255, 85, 0) : Ink(dark ? (byte)33 : (byte)38));
        _transcript.BorderThickness = new Thickness(_down ? 2 : 1);
        _transcriptIcon.Foreground = fg; _transcriptText.Foreground = fg;
        _keycap.Background = new SolidColorBrush(Ink(dark ? (byte)20 : (byte)10));
        _keycapText.Foreground = new SolidColorBrush(Ink(dark ? (byte)140 : (byte)150));
        _profile.Foreground = fg; _chevron.Foreground = new SolidColorBrush(Ink(140));
        _gear.Foreground = new SolidColorBrush(Ink(dark ? (byte)140 : (byte)150));
    }

    /// <summary>The same orange capsule as the bar's Start Meeting button, lit from above.</summary>
    private static Border BuildStartMeeting()
    {
        var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        content.Children.Add(new FontIcon { Glyph = "", FontSize = 13, Foreground = new SolidColorBrush(Microsoft.UI.Colors.White) });
        content.Children.Add(new TextBlock { Text = "Start Meeting", FontSize = 14, FontWeight = Microsoft.UI.Text.FontWeights.Bold, Foreground = new SolidColorBrush(Microsoft.UI.Colors.White) });
        var fill = new LinearGradientBrush { StartPoint = new Windows.Foundation.Point(0.5, 0), EndPoint = new Windows.Foundation.Point(0.5, 1) };
        fill.GradientStops.Add(new GradientStop { Color = Color.FromArgb(255, 255, 112, 41), Offset = 0 });
        fill.GradientStops.Add(new GradientStop { Color = Color.FromArgb(255, 255, 85, 0), Offset = 0.5 });
        fill.GradientStops.Add(new GradientStop { Color = Color.FromArgb(255, 230, 77, 0), Offset = 1 });
        return new Border { CornerRadius = new CornerRadius(20), Padding = new Thickness(16, 7, 16, 7), Background = fill, Child = content, VerticalAlignment = VerticalAlignment.Center };
    }

    private static void Place(Grid grid, FrameworkElement element, int column)
    {
        Grid.SetColumn(element, column);
        grid.Children.Add(element);
    }
}
