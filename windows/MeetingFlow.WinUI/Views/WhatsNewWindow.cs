using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.Graphics;
using Windows.UI;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.Views;

/// <summary>
/// "What's New": shown once, the first time an updated version opens. Mirrors the
/// macOS <c>WhatsNewView</c>: version, title, summary, New / Better / Fixed lines, Continue.
/// </summary>
internal sealed class WhatsNewWindow : Window
{
    private static readonly Color Brand = Color.FromArgb(255, 0xFF, 0x55, 0x00);
    private const int ContentWidth = 460, ContentHeight = 420;

    private static WhatsNewWindow? _current;

    public static void Show(ReleaseNotes release)
    {
        try { _current?.Close(); } catch { /* already closed */ }
        _current = new WhatsNewWindow(release);
        _current.Closed += (_, _) => _current = null;
        _current.Activate();
    }

    private WhatsNewWindow(ReleaseNotes release)
    {
        Title = "What's New";
        SystemBackdrop = null;

        var lines = new StackPanel { Spacing = 10 };
        foreach (var change in release.Changes)
        {
            var row = new Grid { ColumnSpacing = 10 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(48) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var label = new TextBlock
            {
                Text = change.Label,
                FontSize = 11,
                FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                VerticalAlignment = VerticalAlignment.Top,
                Margin = new Thickness(0, 2, 0, 0),
                Opacity = change.Kind == "fixed" ? 0.6 : 1,
            };
            if (change.Kind != "fixed") label.Foreground = new SolidColorBrush(Brand);
            var text = new TextBlock { Text = change.Text, FontSize = 13, TextWrapping = TextWrapping.Wrap };
            Grid.SetColumn(text, 1);
            row.Children.Add(label);
            row.Children.Add(text);
            lines.Children.Add(row);
        }

        var header = new StackPanel { Spacing = 4 };
        header.Children.Add(new TextBlock
        {
            Text = $"Version {release.Version}",
            FontSize = 11,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            Foreground = new SolidColorBrush(Brand),
        });
        header.Children.Add(new TextBlock
        {
            Text = release.WindowsTitle,
            FontSize = 22,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            TextWrapping = TextWrapping.Wrap,
        });
        header.Children.Add(new TextBlock { Text = release.Summary, FontSize = 13, Opacity = 0.65, TextWrapping = TextWrapping.Wrap });

        var cont = new Button
        {
            Content = "Continue",
            HorizontalAlignment = HorizontalAlignment.Right,
            Padding = new Thickness(22, 6, 22, 6),
            Background = new SolidColorBrush(Brand),
            Foreground = new SolidColorBrush(Colors.White),
        };
        cont.Click += (_, _) => Close();
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(cont, "Continue");

        var root = new Grid { Padding = new Thickness(24), RowSpacing = 16, Width = ContentWidth, Height = ContentHeight };
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.Children.Add(header);
        var scroll = new ScrollViewer { Content = lines, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Grid.SetRow(scroll, 1);
        root.Children.Add(scroll);
        Grid.SetRow(cont, 2);
        root.Children.Add(cont);
        Content = root;
        UiZoom.Attach(this); // the 125% look on low-density displays (UiZoomPolicy)

        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.IsResizable = false;
            presenter.IsMaximizable = false;
            presenter.IsMinimizable = false;
        }
        root.Loaded += (_, _) =>
        {
            double scale = WindowHelper.GetRasterizationScale(this);
            AppWindow.Resize(new SizeInt32((int)(ContentWidth * scale), (int)(ContentHeight * scale) + (int)(40 * scale)));
        };
        try { WindowHelper.ApplyBrandIcon(this); } catch { /* icon is cosmetic */ }
        ThemeManager.Initialize(this);
        WindowStealthManager.Apply(this, AppPreferences.Shared.StealthMode);
    }
}
