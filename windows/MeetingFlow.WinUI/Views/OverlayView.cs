using MeetingFlow.WinUI.Controls;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

public sealed class OverlayView : Grid
{
    public OverlayView(AppStateViewModel vm)
    {
        RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        var header = BuildHeader(vm);
        SetRow(header, 0);

        var body = BuildBody(vm);
        SetRow(body, 1);

        var footer = BuildFooter();
        SetRow(footer, 2);

        Children.Add(header);
        Children.Add(body);
        Children.Add(footer);
    }

    private static FrameworkElement BuildHeader(AppStateViewModel vm)
    {
        var bar = new Grid { Margin = new Thickness(0, 0, 0, 12) };
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var left = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        left.Children.Add(new FontIcon
        {
            FontFamily = new FontFamily("Segoe Fluent Icons"),
            Glyph = "\uE768",
            Foreground = new SolidColorBrush(Color.FromArgb(0xFF, 0xFF, 0x9E, 0x0A))
        });
        left.Children.Add(new TextBlock
        {
            Text = "Interview Overlay",
            Foreground = new SolidColorBrush(ThemePalette.TextPrimary),
            FontWeight = FontWeights.SemiBold
        });

        var center = new TextBlock
        {
            Text = vm.Headline,
            Foreground = new SolidColorBrush(ThemePalette.TextSecondary),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center
        };

        var right = GlassCard.Create(new TextBlock
        {
            Text = vm.SessionTimer,
            Foreground = new SolidColorBrush(ThemePalette.TextPrimary),
            FontSize = 12
        }, new Thickness(10, 4, 10, 4));

        Grid.SetColumn(left, 0);
        Grid.SetColumn(center, 1);
        Grid.SetColumn(right, 2);
        bar.Children.Add(left);
        bar.Children.Add(center);
        bar.Children.Add(right);

        return bar;
    }

    private static FrameworkElement BuildBody(AppStateViewModel vm)
    {
        var columns = new Grid { ColumnSpacing = 12 };
        columns.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        columns.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        var transcriptStack = new StackPanel { Spacing = 8 };
        transcriptStack.Children.Add(new TextBlock
        {
            Text = "Transcript",
            Foreground = new SolidColorBrush(ThemePalette.TextPrimary),
            FontSize = 18,
            FontWeight = FontWeights.SemiBold
        });

        foreach (var line in vm.TranscriptItems)
        {
            transcriptStack.Children.Add(GlassCard.Create(new TextBlock
            {
                Text = line,
                TextWrapping = TextWrapping.Wrap,
                Foreground = new SolidColorBrush(ThemePalette.TextPrimary)
            }, new Thickness(12)));
        }

        var responseStack = new StackPanel { Spacing = 8 };
        responseStack.Children.Add(new TextBlock
        {
            Text = "Suggested Response",
            Foreground = new SolidColorBrush(ThemePalette.TextPrimary),
            FontSize = 18,
            FontWeight = FontWeights.SemiBold
        });

        responseStack.Children.Add(GlassCard.Create(new TextBlock
        {
            Text = vm.LatestResponse,
            TextWrapping = TextWrapping.Wrap,
            Foreground = new SolidColorBrush(ThemePalette.TextPrimary),
            FontSize = 16,
            LineHeight = 28
        }));

        var followups = new StackPanel { Spacing = 6 };
        followups.Children.Add(new TextBlock
        {
            Text = "Follow-ups",
            Foreground = new SolidColorBrush(ThemePalette.TextPrimary),
            FontWeight = FontWeights.SemiBold
        });

        foreach (var item in vm.FollowUpItems)
        {
            followups.Children.Add(new TextBlock
            {
                Text = "- " + item,
                TextWrapping = TextWrapping.Wrap,
                Foreground = new SolidColorBrush(ThemePalette.TextSecondary)
            });
        }

        responseStack.Children.Add(GlassCard.Create(followups));

        var transcriptCard = GlassCard.Create(transcriptStack);
        var responseCard = GlassCard.Create(responseStack);

        Grid.SetColumn(transcriptCard, 0);
        Grid.SetColumn(responseCard, 1);
        columns.Children.Add(transcriptCard);
        columns.Children.Add(responseCard);

        return columns;
    }

    private static FrameworkElement BuildFooter()
    {
        var row = new StackPanel
        {
            Margin = new Thickness(0, 12, 0, 0),
            Orientation = Orientation.Horizontal,
            Spacing = 8
        };

        row.Children.Add(CreateFooterChip("Listening", Color.FromArgb(0xFF, 0x62, 0xCF, 0x91)));
        row.Children.Add(CreateFooterChip("Model: Gemini", Color.FromArgb(0xFF, 0x5B, 0x9B, 0xFF)));
        row.Children.Add(CreateFooterChip("Focus Mode", Color.FromArgb(0xFF, 0xFF, 0x9E, 0x0A)));

        return row;
    }

    private static Border CreateFooterChip(string text, Color accent)
    {
        var stack = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        stack.Children.Add(new Ellipse
        {
            Width = 7,
            Height = 7,
            Fill = new SolidColorBrush(accent),
            VerticalAlignment = VerticalAlignment.Center
        });
        stack.Children.Add(new TextBlock
        {
            Text = text,
            Foreground = new SolidColorBrush(ThemePalette.TextPrimary),
            FontSize = 12,
            VerticalAlignment = VerticalAlignment.Center
        });

        return GlassCard.Create(stack, new Thickness(10, 5, 10, 5));
    }
}