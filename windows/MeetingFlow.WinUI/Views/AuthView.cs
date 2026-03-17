using MeetingFlow.WinUI.Controls;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using WinColor = Windows.UI.Color;

namespace MeetingFlow.WinUI.Views;

public sealed class AuthView : Grid
{
    public AuthView(AppStateViewModel vm)
    {
        ArgumentNullException.ThrowIfNull(vm);

        RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        var header = new StackPanel { Spacing = 4, Margin = new Thickness(0, 0, 0, 12) };
        header.Children.Add(new TextBlock
        {
            Text = "Authentication",
            Foreground = new SolidColorBrush(Colors.White),
            FontWeight = FontWeights.Bold,
            FontSize = 28
        });
        header.Children.Add(new TextBlock
        {
            Text = "Manage provider tokens and connection state.",
            Foreground = new SolidColorBrush(WinColor.FromArgb(0xCC, 0xD6, 0xE0, 0xEA))
        });
        SetRow(header, 0);
        Children.Add(header);

        var bodyStack = new StackPanel { Spacing = 12 };
        bodyStack.Children.Add(BuildStatusCard(vm));
        bodyStack.Children.Add(BuildTokenCard("Gemini API Key", "****************************"));
        bodyStack.Children.Add(BuildTokenCard("STT Provider Token", "****************************"));
        bodyStack.Children.Add(BuildActionsCard());

        var scroll = new ScrollViewer
        {
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            Content = bodyStack
        };

        SetRow(scroll, 1);
        Children.Add(scroll);
    }

    private static UIElement BuildStatusCard(AppStateViewModel vm)
    {
        var statusGrid = new Grid { ColumnSpacing = 10 };
        statusGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        statusGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        statusGrid.Children.Add(new FontIcon
        {
            Glyph = "\uE73E",
            FontFamily = new FontFamily("Segoe Fluent Icons"),
            Foreground = new SolidColorBrush(WinColor.FromArgb(0xFF, 0x62, 0xCF, 0x91)),
            FontSize = 22,
            VerticalAlignment = VerticalAlignment.Top
        });

        var copy = new StackPanel { Spacing = 4 };
        copy.Children.Add(new TextBlock
        {
            Text = "Identity",
            Foreground = new SolidColorBrush(Colors.White),
            FontWeight = FontWeights.SemiBold,
            FontSize = 18
        });
        copy.Children.Add(new TextBlock
        {
            Text = "Email: " + vm.CurrentUserEmail,
            Foreground = new SolidColorBrush(WinColor.FromArgb(0xCC, 0xD6, 0xE0, 0xEA))
        });
        copy.Children.Add(new TextBlock
        {
            Text = "Provider: " + vm.AuthProvider,
            Foreground = new SolidColorBrush(WinColor.FromArgb(0xCC, 0xD6, 0xE0, 0xEA))
        });
        copy.Children.Add(new TextBlock
        {
            Text = "Current status: " + vm.Status,
            Foreground = new SolidColorBrush(WinColor.FromArgb(0xCC, 0xD6, 0xE0, 0xEA))
        });

        Grid.SetColumn(copy, 1);
        statusGrid.Children.Add(copy);

        return GlassCard.Create(statusGrid);
    }

    private static UIElement BuildTokenCard(string label, string tokenValue)
    {
        var stack = new StackPanel { Spacing = 8 };
        stack.Children.Add(new TextBlock
        {
            Text = label,
            Foreground = new SolidColorBrush(Colors.White),
            FontWeight = FontWeights.SemiBold
        });

        var tokenBox = new Border
        {
            BorderBrush = new SolidColorBrush(WinColor.FromArgb(0x55, 0xFF, 0xFF, 0xFF)),
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(8),
            Padding = new Thickness(10, 8, 10, 8),
            Child = new TextBlock
            {
                Text = tokenValue,
                FontFamily = new FontFamily("Cascadia Mono"),
                Foreground = new SolidColorBrush(WinColor.FromArgb(0xE6, 0xE8, 0xEF, 0xF5)),
                TextWrapping = TextWrapping.Wrap
            }
        };
        stack.Children.Add(tokenBox);

        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        row.Children.Add(new Button
        {
            Content = "Rotate",
            Padding = new Thickness(12, 6, 12, 6)
        });
        row.Children.Add(new Button
        {
            Content = "Revoke",
            Padding = new Thickness(12, 6, 12, 6)
        });
        stack.Children.Add(row);

        return GlassCard.Create(stack);
    }

    private static UIElement BuildActionsCard()
    {
        var stack = new StackPanel { Spacing = 8 };
        stack.Children.Add(new TextBlock
        {
            Text = "Actions",
            Foreground = new SolidColorBrush(Colors.White),
            FontWeight = FontWeights.SemiBold,
            FontSize = 18
        });

        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        row.Children.Add(new Button
        {
            Content = "Test Connection",
            Padding = new Thickness(12, 6, 12, 6)
        });
        row.Children.Add(new Button
        {
            Content = "Sign Out",
            Padding = new Thickness(12, 6, 12, 6)
        });
        stack.Children.Add(row);

        return GlassCard.Create(stack);
    }
}
