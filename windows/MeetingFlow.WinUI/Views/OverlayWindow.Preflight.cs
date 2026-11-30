using System;
using System.Collections.Generic;
using System.ComponentModel;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
using Windows.Graphics;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

public sealed partial class OverlayWindow
{
    private Grid BuildPreflightHeader(InterviewPreflightSnapshot snapshot, Color badgeColor, string badgeGlyph)
    {
        // ── Header: state badge + label + subtitle (macOS parity) ──
        var header = new Grid();
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        var badge = new Grid { Width = 24, Height = 24, VerticalAlignment = VerticalAlignment.Center };
        badge.Children.Add(new Microsoft.UI.Xaml.Shapes.Ellipse
        {
            Fill = new SolidColorBrush(Color.FromArgb(31, badgeColor.R, badgeColor.G, badgeColor.B)),
        });
        badge.Children.Add(new FontIcon
        {
            FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Segoe Fluent Icons"),
            Glyph = badgeGlyph,
            FontSize = 13,
            Foreground = new SolidColorBrush(badgeColor),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
        });
        header.Children.Add(badge);

        var headerText = new StackPanel { Spacing = 1.5, Margin = new Thickness(9, 0, 0, 0) };
        headerText.Children.Add(new TextBlock
        {
            Text = snapshot.StatusLabel,
            FontSize = 14,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            FontFamily = OverlayFont("RoundedFont"),
            Foreground = OverlayBrush("TextPrimary"),
            TextWrapping = TextWrapping.Wrap,
        });
        headerText.Children.Add(new TextBlock
        {
            // What the overall state means for the meeting about to start (macOS parity).
            Text = snapshot.OverallState switch
            {
                InterviewPreflightState.Ready or InterviewPreflightState.Checking => "A quick local check before the first question.",
                InterviewPreflightState.Limited => "You can start now; the items below may limit help.",
                _ => "Fix the items below, or the meeting may not be heard.",
            },
            FontSize = 11,
            FontFamily = OverlayFont("RoundedFont"),
            Foreground = OverlayBrush("TextDimmed"),
            TextWrapping = TextWrapping.Wrap,
        });
        Grid.SetColumn(headerText, 1);
        header.Children.Add(headerText);
        return header;
    }

    private Border BuildPreflightCheckRow(InterviewPreflightCheck check, Action closePreflight, Action refresh)
    {
        var stateColor = check.State switch
        {
            InterviewPreflightState.Checking => Color.FromArgb(255, 0x9C, 0xA3, 0xAF),
            InterviewPreflightState.Ready => Color.FromArgb(255, 0x34, 0xD3, 0x99),
            InterviewPreflightState.Limited => Color.FromArgb(255, 0xFB, 0xBF, 0x24),
            _ => Color.FromArgb(255, 0xF8, 0x71, 0x71),
        };

        var row = new Grid();
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var icon = BuildPreflightCheckIcon(check, stateColor);
        Grid.SetColumn(icon, 0);
        row.Children.Add(icon);

        var rowText = BuildPreflightCheckText(check);
        var fix = PreflightFix(check, closePreflight, refresh);
        if (fix is not null)
        {
            fix.HorizontalAlignment = HorizontalAlignment.Left;
            rowText.Children.Add(fix);
        }
        Grid.SetColumn(rowText, 1);
        row.Children.Add(rowText);

        var stateIcon = BuildPreflightState(check, stateColor);
        Grid.SetColumn(stateIcon, 2);
        row.Children.Add(stateIcon);

        // macOS parity: .background((check.state == .ready || check.state == .checking) ? Color.clear : statusColor.opacity(0.10))
        var isNeutral = check.State == InterviewPreflightState.Ready || check.State == InterviewPreflightState.Checking;
        var rowBg = isNeutral
            ? new SolidColorBrush(Colors.Transparent)
            : new SolidColorBrush(Color.FromArgb(25, stateColor.R, stateColor.G, stateColor.B));

        return new Border
        {
            Padding = new Thickness(9, 4.5, 9, 4.5),
            Background = rowBg,
            Child = row
        };
    }

    /// <summary>
    /// Mirrors macOS PreflightCheckRow trailing edge: a fixed 18x16 status icon with no
    /// trailing text label so the center title and detail text are never squeezed.
    /// </summary>
    private static FrameworkElement BuildPreflightState(InterviewPreflightCheck check, Color stateColor)
    {
        var stateBrush = new SolidColorBrush(stateColor);
        var container = new Grid
        {
            Width = 18,
            Height = 16,
            Margin = new Thickness(8, 0, 0, 0),
            VerticalAlignment = VerticalAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Center,
        };

        if (check.State == InterviewPreflightState.NeedsAttention)
        {
            container.Children.Add(new FontIcon
            {
                FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Segoe Fluent Icons"),
                Glyph = "\uE7BA", // Warning triangle
                FontSize = 13,
                Foreground = stateBrush,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
            });
        }
        else if (check.State == InterviewPreflightState.Limited)
        {
            var disc = new Grid { Width = 14, Height = 14, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
            disc.Children.Add(new Microsoft.UI.Xaml.Shapes.Ellipse { Fill = stateBrush });
            disc.Children.Add(new FontIcon
            {
                FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Segoe Fluent Icons"),
                Glyph = "\uE738", // minus
                FontSize = 7.5,
                FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                Foreground = new SolidColorBrush(Color.FromArgb(255, 0x0A, 0x14, 0x10)),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
            });
            container.Children.Add(disc);
        }
        else if (check.State == InterviewPreflightState.Checking)
        {
            container.Children.Add(new FontIcon
            {
                FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Segoe Fluent Icons"),
                Glyph = "\uE712", // ellipsis
                FontSize = 13,
                Foreground = stateBrush,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
            });
        }
        else // Ready
        {
            var disc = new Grid { Width = 14, Height = 14, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
            disc.Children.Add(new Microsoft.UI.Xaml.Shapes.Ellipse { Fill = stateBrush });
            disc.Children.Add(new FontIcon
            {
                FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Segoe Fluent Icons"),
                Glyph = "\uE73E", // checkmark
                FontSize = 8,
                FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                Foreground = new SolidColorBrush(Color.FromArgb(255, 0x0A, 0x14, 0x10)),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
            });
            container.Children.Add(disc);
        }

        var label = check.State switch
        {
            InterviewPreflightState.Checking => "Checking",
            InterviewPreflightState.Ready => "Ready",
            InterviewPreflightState.Limited => "Limited",
            _ => "Needs attention",
        };
        ToolTipService.SetToolTip(container, label);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(container, label);
        return container;
    }

    private Controls.AppIcon BuildPreflightCheckIcon(InterviewPreflightCheck check, Color stateColor)
    {
        var isReady = check.State == InterviewPreflightState.Ready;
        return new Controls.AppIcon
        {
            FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Segoe Fluent Icons"),
            Glyph = check.Title switch
            {
                "Microphone" => "\uE720",
                "Speaker audio" => "\uE767",
                "Transcription" => "waveform",
                "Internet" => "\uE701",
                "AI access" => "\uE734",
                "Shortcuts" => "\uE765",
                _ => "\uE7F4",
            },
            FontSize = 12,
            Width = 18,
            Height = 16,
            VerticalAlignment = VerticalAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Center,
            Foreground = isReady ? OverlayBrush("TextSecondary") : new SolidColorBrush(stateColor),
        };
    }

    private (Grid Panel, Button Start, Button Cancel) BuildPreflightActions(Action refreshChecks)
    {
        // ── Actions (macOS HStack(spacing: 8) { Refresh; Spacer(); Start Meeting }) ──
        var actions = new Grid { Margin = new Thickness(0, 0, 0, 0) };
        actions.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        actions.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        actions.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var cancel = new Button
        {
            Content = "Cancel",
            Visibility = Visibility.Collapsed,
        };

        var refreshIcon = new FontIcon
        {
            FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Segoe Fluent Icons"),
            Glyph = "\uE72C",
            FontSize = 11,
            Width = 14,
            Height = 14,
            VerticalAlignment = VerticalAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Center,
            RenderTransformOrigin = new Point(0.5, 0.5),
            RenderTransform = new RotateTransform(),
        };
        var refreshLabel = new TextBlock
        {
            Text = "Refresh",
            FontSize = 12,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            FontFamily = OverlayFont("RoundedFont"),
            VerticalAlignment = VerticalAlignment.Center,
        };
        var refreshStack = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 4,
            VerticalAlignment = VerticalAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Center,
        };
        refreshStack.Children.Add(refreshIcon);
        refreshStack.Children.Add(refreshLabel);

        var refresh = new Button
        {
            Content = refreshStack,
            CornerRadius = new CornerRadius(13),
            Padding = new Thickness(10, 0, 10, 0),
            Height = 26,
            MinHeight = 26,
            Background = new SolidColorBrush(Color.FromArgb(0x1F, 0xFF, 0xFF, 0xFF)),
            BorderBrush = new SolidColorBrush(Color.FromArgb(0x28, 0xFF, 0xFF, 0xFF)),
            BorderThickness = new Thickness(1),
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(refresh, "Refresh");

        var isRefreshing = false;
        refresh.Click += async (_, _) =>
        {
            if (isRefreshing) return;
            isRefreshing = true;
            refresh.IsEnabled = false;

            var rotateTransform = (RotateTransform)refreshIcon.RenderTransform;
            var anim = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimation
            {
                From = 0,
                To = 360,
                Duration = new Duration(TimeSpan.FromMilliseconds(600)),
                EasingFunction = new Microsoft.UI.Xaml.Media.Animation.CubicEase { EasingMode = Microsoft.UI.Xaml.Media.Animation.EasingMode.EaseInOut },
            };
            var sb = new Microsoft.UI.Xaml.Media.Animation.Storyboard();
            sb.Children.Add(anim);
            Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(anim, rotateTransform);
            Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(anim, "Angle");
            sb.Begin();

            refreshChecks();

            await System.Threading.Tasks.Task.Delay(600);
            refreshIcon.Glyph = "\uE73E"; // checkmark
            refreshLabel.Text = "Updated";
            var successBrush = new SolidColorBrush(Color.FromArgb(255, 0x34, 0xD3, 0x99));
            refreshIcon.Foreground = successBrush;
            refreshLabel.Foreground = successBrush;

            await System.Threading.Tasks.Task.Delay(900);
            refreshIcon.Glyph = "\uE72C";
            refreshLabel.Text = "Refresh";
            refreshIcon.Foreground = null;
            refreshLabel.Foreground = null;
            rotateTransform.Angle = 0;
            refresh.IsEnabled = true;
            isRefreshing = false;
        };

        actions.Children.Add(refresh);

        var start = new Button
        {
            Content = "Start Meeting",
            Background = new SolidColorBrush(Color.FromArgb(255, 0xFF, 0x55, 0x00)),
            Foreground = new SolidColorBrush(Colors.White),
            BorderThickness = new Thickness(1),
            BorderBrush = new SolidColorBrush(Color.FromArgb(71, 255, 255, 255)), // white opacity 0.28
            CornerRadius = new CornerRadius(13),
            Padding = new Thickness(12, 0, 12, 0),
            Height = 26,
            MinHeight = 26,
            FontSize = 12,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            FontFamily = OverlayFont("RoundedFont"),
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(start, "Start Meeting");
        Grid.SetColumn(start, 2);
        actions.Children.Add(start);
        return (actions, start, cancel);
    }

    private StackPanel BuildPreflightCheckText(InterviewPreflightCheck check)
    {
        var rowText = new StackPanel { Spacing = 1, Margin = new Thickness(8, 0, 0, 0) };
        rowText.Children.Add(new TextBlock
        {
            Text = check.Title,
            FontSize = 12,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            FontFamily = OverlayFont("RoundedFont"),
            Foreground = OverlayBrush("TextPrimary"),
            TextWrapping = TextWrapping.NoWrap,
        });
        rowText.Children.Add(new TextBlock
        {
            Text = check.Detail,
            FontSize = 11,
            FontFamily = OverlayFont("RoundedFont"),
            Foreground = OverlayBrush("TextDimmed"),
            TextWrapping = TextWrapping.Wrap,
        });
        return rowText;
    }
}
