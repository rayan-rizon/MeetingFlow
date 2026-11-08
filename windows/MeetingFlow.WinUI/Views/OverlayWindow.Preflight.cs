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
            // ── Header: state badge + label + subtitle ──
            var header = new Grid();
            header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

            var badge = new Grid { Width = 26, Height = 26, VerticalAlignment = VerticalAlignment.Top };
            badge.Children.Add(new Microsoft.UI.Xaml.Shapes.Ellipse
            {
                Fill = new SolidColorBrush(Color.FromArgb(31, badgeColor.R, badgeColor.G, badgeColor.B)),
            });
            badge.Children.Add(new FontIcon
            {
                FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Segoe Fluent Icons"),
                Glyph = badgeGlyph,
                FontSize = 15,
                Foreground = new SolidColorBrush(badgeColor),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
            });
            header.Children.Add(badge);

            var headerText = new StackPanel { Spacing = 3, Margin = new Thickness(11, 0, 0, 0) };
            headerText.Children.Add(new TextBlock
            {
                Text = snapshot.StatusLabel,
                FontSize = 15,
                FontWeight = Microsoft.UI.Text.FontWeights.Bold,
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
                Foreground = OverlayBrush("TextDimmed"),
                TextWrapping = TextWrapping.Wrap,
            });
            Grid.SetColumn(headerText, 1);
            header.Children.Add(headerText);
            return header;

    }

    private Border BuildPreflightCheckRow(InterviewPreflightCheck check, Action closePreflight, Action refresh)
    {
                var row = new Grid();
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

                row.Children.Add(BuildPreflightCheckIcon(check));

                var rowText = BuildPreflightCheckText(check);
                Grid.SetColumn(rowText, 1);
                row.Children.Add(rowText);
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                // macOS PreflightCheckRow: a filled status glyph (checkmark / minus circle,
                // warning triangle) beside a semibold state label in the state colour.
                var statePanel = BuildPreflightState(check);
                // A one-click way to resolve the check, in its row (macOS parity):
                // "Limited" with no way forward left the user to guess where the fix lived.
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                var fix = PreflightFix(check, closePreflight, refresh);
                if (fix is not null)
                {
                    Grid.SetColumn(fix, 2);
                    row.Children.Add(fix);
                }
                Grid.SetColumn(statePanel, 3); row.Children.Add(statePanel);
                return new Border { CornerRadius = new CornerRadius(8), Padding = new Thickness(8, 5, 8, 5), Background = OverlayBrush("CardBg"), BorderBrush = OverlayBrush("CardBorder"), BorderThickness = new Thickness(.5), Child = row };
    }

    private static StackPanel BuildPreflightState(InterviewPreflightCheck check)
    {
                var stateColor = check.State == InterviewPreflightState.Checking ? Color.FromArgb(255, 0x9C, 0xA3, 0xAF)
                    : check.State == InterviewPreflightState.Ready ? Color.FromArgb(255, 0x34, 0xD3, 0x99)
                    : check.State == InterviewPreflightState.Limited ? Color.FromArgb(255, 0xFB, 0xBF, 0x24)
                    : Color.FromArgb(255, 0xF8, 0x71, 0x71);
                var stateBrush = new SolidColorBrush(stateColor);
                var status = new TextBlock
                {
                    Text = check.State == InterviewPreflightState.Checking ? "Checking" : check.State == InterviewPreflightState.Ready ? "Ready" : check.State == InterviewPreflightState.Limited ? "Limited" : "Needs attention",
                    FontSize = 10.5, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                    VerticalAlignment = VerticalAlignment.Center, Foreground = stateBrush,
                };
                UIElement stateGlyph;
                if (check.State == InterviewPreflightState.NeedsAttention)
                {
                    stateGlyph = new FontIcon { Glyph = "\uE7BA", FontSize = 11, Foreground = stateBrush };
                }
                else
                {
                    var disc = new Grid { Width = 13, Height = 13, VerticalAlignment = VerticalAlignment.Center };
                    disc.Children.Add(new Microsoft.UI.Xaml.Shapes.Ellipse { Fill = stateBrush });
                    disc.Children.Add(new FontIcon
                    {
                        Glyph = check.State == InterviewPreflightState.Ready ? "\uE73E" : check.State == InterviewPreflightState.Checking ? "\uE712" : "\uE738",
                        FontSize = 7.5, FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                        Foreground = new SolidColorBrush(Color.FromArgb(255, 0x0A, 0x14, 0x10)),
                        HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
                    });
                    stateGlyph = disc;
                }
                var statePanel = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, Margin = new Thickness(8, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
                statePanel.Children.Add(stateGlyph);
                statePanel.Children.Add(status);
                return statePanel;
    }
    private Controls.AppIcon BuildPreflightCheckIcon(InterviewPreflightCheck check)
    {
                return new Controls.AppIcon
                {
                    FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Segoe Fluent Icons"),
                    Glyph = check.Title switch
                    {
                        "Microphone" => "\uE720", "Speaker audio" => "\uE767",
                        "Transcription" => "waveform", "Internet" => "\uE701",
                        "AI access" => "\uE734", _ => "\uE7F4",
                    },
                    FontSize = 13,
                    Width = 20,
                    VerticalAlignment = VerticalAlignment.Top,
                    Margin = new Thickness(0, 2, 0, 0),
                    Foreground = OverlayBrush("TextSecondary"),
                };

    }
    private (Grid Panel, Button Start, Button Cancel) BuildPreflightActions(Action refreshChecks)
    {
            // ── Actions ──
            var actions = new Grid { Margin = new Thickness(0, 2, 0, 0) };
            actions.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            actions.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            actions.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var cancel = new Button
            {
                Content = "Cancel",
                Background = new SolidColorBrush(Colors.Transparent),
                BorderThickness = new Thickness(0),
                Padding = new Thickness(10, 6, 10, 6),
                Foreground = OverlayBrush("TextSecondary"),
            };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(cancel, "Cancel");
            var refresh = new Button { Content = "Refresh", CornerRadius = new CornerRadius(14), Padding = new Thickness(10, 5, 10, 5), MinHeight = 28, FontSize = 12 };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(refresh, "Refresh preflight checks");
            refresh.Click += (_, _) => { refreshChecks(); refresh.Content = "Updated"; };
            actions.Children.Add(refresh);
            Grid.SetColumn(cancel, 1); cancel.HorizontalAlignment = HorizontalAlignment.Right;
            cancel.FontSize = 12; cancel.MinHeight = 28;
            // Escape and outside-click still cancel without an extra action in the compact Mac layout.

            var start = new Button
            {
                // Same words as the control-bar button that opened this.
                Content = "Start Meeting",
                Background = new SolidColorBrush(Color.FromArgb(255, 0xFF, 0x55, 0x00)),
                Foreground = new SolidColorBrush(Colors.White),
                BorderThickness = new Thickness(0),
                CornerRadius = new CornerRadius(14),
                Padding = new Thickness(12, 5, 12, 5),
                MinHeight = 28, FontSize = 12,
                FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(start, "Start Meeting");
            Grid.SetColumn(start, 2);
            actions.Children.Add(start);
            return (actions, start, cancel);

    }
    private StackPanel BuildPreflightCheckText(InterviewPreflightCheck check)
    {
                var rowText = new StackPanel { Spacing = 2, Margin = new Thickness(10, 0, 0, 0) };
                rowText.Children.Add(new TextBlock
                {
                    Text = check.Title,
                    FontSize = 12.5,
                    LineHeight = 15,
                    LineStackingStrategy = LineStackingStrategy.BlockLineHeight,
                    FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                    Foreground = OverlayBrush("TextPrimary"),
                    TextWrapping = TextWrapping.Wrap,
                });
                rowText.Children.Add(new TextBlock
                {
                    Text = check.Detail,
                    FontSize = 10.5,
                    LineHeight = 13,
                    LineStackingStrategy = LineStackingStrategy.BlockLineHeight,
                    Foreground = OverlayBrush("TextDimmed"),
                    TextWrapping = TextWrapping.Wrap,
                });
                return rowText;
    }
}
