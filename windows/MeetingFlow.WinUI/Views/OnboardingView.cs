using MeetingFlow.WinUI.Controls;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using WinColor = Windows.UI.Color;

namespace MeetingFlow.WinUI.Views;

public sealed class OnboardingView : Grid
{
    public OnboardingView(AppStateViewModel vm)
    {
        ArgumentNullException.ThrowIfNull(vm);

        RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        var header = new StackPanel { Spacing = 4, Margin = new Thickness(0, 0, 0, 12) };
        header.Children.Add(new TextBlock
        {
            Text = "Onboarding",
            Foreground = new SolidColorBrush(Colors.White),
            FontWeight = FontWeights.Bold,
            FontSize = 28
        });
        header.Children.Add(new TextBlock
        {
            Text = "Complete setup to launch your live interview copilot.",
            Foreground = new SolidColorBrush(WinColor.FromArgb(0xCC, 0xD6, 0xE0, 0xEA))
        });
        SetRow(header, 0);
        Children.Add(header);

        var progress = BuildProgressIndicator();
        SetRow(progress, 1);
        Children.Add(progress);

        var body = new Grid { ColumnSpacing = 12, Margin = new Thickness(0, 12, 0, 0) };
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        var left = new StackPanel { Spacing = 12 };
        left.Children.Add(BuildStepCard("Step 1 - Data", "Load local question bank (status: " + vm.Status + ").", vm.LocalQuestionBankLoaded));
        left.Children.Add(BuildStepCard("Step 2 - Permissions", "Grant screen and microphone permissions.", true));

        var right = new StackPanel { Spacing = 12 };
        right.Children.Add(BuildStepCard("Step 3 - Preferences", "Pick model defaults and response style.", false));
        right.Children.Add(BuildStepCard("Step 4 - Ready", "Run a quick simulation before your call.", false));

        Grid.SetColumn(left, 0);
        Grid.SetColumn(right, 1);
        body.Children.Add(left);
        body.Children.Add(right);

        SetRow(body, 2);
        Children.Add(body);
    }

    private static FrameworkElement BuildProgressIndicator()
    {
        var row = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 10,
            VerticalAlignment = VerticalAlignment.Center
        };

        row.Children.Add(BuildProgressNode("1", true));
        row.Children.Add(BuildProgressConnector());
        row.Children.Add(BuildProgressNode("2", true));
        row.Children.Add(BuildProgressConnector());
        row.Children.Add(BuildProgressNode("3", false));
        row.Children.Add(BuildProgressConnector());
        row.Children.Add(BuildProgressNode("4", false));

        return row;
    }

    private static UIElement BuildProgressNode(string text, bool active)
    {
        var badge = new Border
        {
            Width = 30,
            Height = 30,
            CornerRadius = new CornerRadius(15),
            Background = new SolidColorBrush(active ? WinColor.FromArgb(0xFF, 0x62, 0xCF, 0x91) : WinColor.FromArgb(0x66, 0xA0, 0xAB, 0xB8)),
            Child = new TextBlock
            {
                Text = text,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                Foreground = new SolidColorBrush(Colors.Black),
                FontWeight = FontWeights.Bold
            }
        };

        return badge;
    }

    private static UIElement BuildProgressConnector()
    {
        return new Rectangle
        {
            Width = 40,
            Height = 2,
            Fill = new SolidColorBrush(WinColor.FromArgb(0x99, 0xD6, 0xE0, 0xEA)),
            VerticalAlignment = VerticalAlignment.Center
        };
    }

    private static UIElement BuildStepCard(string title, string description, bool complete)
    {
        var stack = new StackPanel { Spacing = 8 };

        var titleRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        titleRow.Children.Add(new FontIcon
        {
            Glyph = complete ? "\uE73E" : "\uE70D",
            FontFamily = new FontFamily("Segoe Fluent Icons"),
            Foreground = new SolidColorBrush(complete ? WinColor.FromArgb(0xFF, 0x62, 0xCF, 0x91) : WinColor.FromArgb(0xFF, 0xFF, 0x9E, 0x0A))
        });
        titleRow.Children.Add(new TextBlock
        {
            Text = title,
            Foreground = new SolidColorBrush(Colors.White),
            FontWeight = FontWeights.SemiBold,
            FontSize = 17
        });
        stack.Children.Add(titleRow);

        stack.Children.Add(new TextBlock
        {
            Text = description,
            Foreground = new SolidColorBrush(WinColor.FromArgb(0xE6, 0xE8, 0xEF, 0xF5)),
            TextWrapping = TextWrapping.Wrap
        });

        stack.Children.Add(new Button
        {
            Content = complete ? "Review" : "Start",
            HorizontalAlignment = HorizontalAlignment.Left,
            Padding = new Thickness(12, 6, 12, 6)
        });

        return GlassCard.Create(stack);
    }
}
