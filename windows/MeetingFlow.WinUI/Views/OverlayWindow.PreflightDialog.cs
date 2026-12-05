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

    /// <summary>
    /// Ctrl+Alt+G with the start check open: the second press starts the meeting. False when no
    /// check is open, so the caller opens one instead.
    /// </summary>
    public bool TryStartFromOpenPreflight()
    {
        var start = _startFromPreflight;
        if (start is null) return false;
        _startFromPreflight = null;
        start();
        return true;
    }

    public Task<bool> ShowInterviewPreflightAsync(InterviewPreflightSnapshot snapshot)
    {
        var completion = new TaskCompletionSource<bool>(
            TaskCreationOptions.RunContinuationsAsynchronously);

        try
        {
            var (badgeColor, badgeGlyph) = snapshot.OverallState switch
            {
                InterviewPreflightState.Ready or InterviewPreflightState.Checking => (Color.FromArgb(255, 0x34, 0xD3, 0x99), "\uE73E"),
                InterviewPreflightState.Limited => (Color.FromArgb(255, 0xFB, 0xBF, 0x24), "\uE7BA"),
                _ => (Color.FromArgb(255, 0xF8, 0x71, 0x71), "\uE783"),
            };

            var body = new StackPanel { Spacing = 7 };

            body.Children.Add(BuildPreflightHeader(snapshot, badgeColor, badgeGlyph));

            // ── One grouped card for all checks (compact, single border) ──
            var checks = new StackPanel { Spacing = 0 };
            Flyout? preflightFlyout = null;
            void RefreshSnapshot()
            {
                App.Current?.RefreshShortcutConflicts();
                RenderChecks(InterviewPreflightService.Current());
            }

            void RenderChecks(InterviewPreflightSnapshot current)
            {
                checks.Children.Clear();
                for (int i = 0; i < current.Checks.Count; i++)
                {
                    checks.Children.Add(BuildPreflightCheckRow(current.Checks[i], () => preflightFlyout?.Hide(), RefreshSnapshot));
                    if (i < current.Checks.Count - 1)
                    {
                        checks.Children.Add(new Border
                        {
                            Height = 1,
                            Background = OverlayBrush("CardBorder"),
                            Opacity = 0.6,
                        });
                    }
                }
            }
            RenderChecks(snapshot);
            body.Children.Add(new Border
            {
                CornerRadius = new CornerRadius(10),
                Background = OverlayBrush("CardBg"),
                BorderBrush = OverlayBrush("CardBorder"),
                BorderThickness = new Thickness(1),
                Child = checks,
            });

            var (actions, start, cancel) = BuildPreflightActions(RefreshSnapshot);
            body.Children.Add(actions);

            var card = new Border
            {
                Width = 288,
                CornerRadius = new CornerRadius(14),
                Padding = new Thickness(12),
                BorderThickness = new Thickness(1),
                Background = OverlayBrush("GlassPopoverBg"),
                BorderBrush = OverlayBrush("CardBorder"),
                Child = body,
            };
            Controls.CrispBorder.SetIsOn(card, true);

            var flyout = new Flyout
            {
                Placement = FlyoutPlacementMode.Bottom,
                ShouldConstrainToRootBounds = false,
                Content = card,
                SystemBackdrop = new DesktopAcrylicBackdrop(),
            };
            UiZoom.Prepare(flyout);
            // The presenter style lives in RootGrid's own resources, not the app's. A plain
            // indexer lookup on a ResourceDictionary THROWS when the key is absent, so reaching
            // for it on Application.Current aborted the whole popover — the caught failure is
            // why clicking Start Meeting silently skipped the preflight entirely.
            if (RootGrid.Resources.TryGetValue("GlassFlyoutPresenterStyle", out var presenterStyle)
                && presenterStyle is Style style)
            {
                flyout.FlyoutPresenterStyle = style;
            }

            preflightFlyout = flyout;
            bool started = false;
            void StartNow() { started = true; flyout.Hide(); }
            start.Click += (_, _) => StartNow();
            // Ctrl+Alt+G while this is open starts the meeting (macOS ControlBarView: second press).
            _startFromPreflight = StartNow;
            Microsoft.UI.Xaml.Controls.ToolTipService.SetToolTip(start, ShortcutCatalog.StartStopHelp(false));
            cancel.Click += (_, _) => flyout.Hide();
            flyout.Closed += (_, _) =>
            {
                _startFromPreflight = null;
                AppLogger.UI.Info($"Interview preflight closed: started={started}");
                completion.TrySetResult(started);
            };

            var anchor = MeetingButton.TransformToVisual(ControlBarDragArea).TransformPoint(new Point(0, 0));
            flyout.ShowAt(ControlBarDragArea, new FlyoutShowOptions
            {
                Placement = FlyoutPlacementMode.BottomEdgeAlignedLeft,
                Position = new Point(anchor.X, ControlBarDragArea.ActualHeight + 12),
                ExclusionRect = new Rect(0, -12, ControlBarDragArea.ActualWidth, ControlBarDragArea.ActualHeight + 24)
            });
            AppLogger.UI.Info($"Interview preflight shown ({snapshot.Checks.Count} checks)");
        }
        catch (Exception ex)
        {
            // A broken preflight must never block starting a meeting.
            AppLogger.UI.Error("Interview preflight popover failed", ex);
            _startFromPreflight = null;
            completion.TrySetResult(true);
        }

        return completion.Task;
    }

    /// <summary>
    /// The inline fix for a preflight check that is not ready, or null when there is none.
    /// </summary>
    private Button? PreflightFix(InterviewPreflightCheck check, Action closePreflight, Action refresh)
    {
        if (check.State is InterviewPreflightState.Ready or InterviewPreflightState.Checking) return null;
        (string Title, Action Run)? action = check.Title switch
        {
            "Microphone" when check.State == InterviewPreflightState.NeedsAttention =>
                ("Open Settings", () => _ = Windows.System.Launcher.LaunchUriAsync(new Uri(
                    check.Detail.Contains("System Settings", StringComparison.OrdinalIgnoreCase)
                        ? "ms-settings:privacy-microphone"
                        : "ms-settings:sound"))),
            // No playback device to capture: Windows Sound settings is where it is fixed.
            "Speaker audio" when check.State == InterviewPreflightState.NeedsAttention =>
                ("Open Settings", () => _ = Windows.System.Launcher.LaunchUriAsync(new Uri("ms-settings:sound"))),
            "AI access" when !SupabaseService.Shared.IsAuthenticated =>
                ("Sign In", () => { closePreflight(); EventBus.Shared.PublishOpenAuthRequested(); }),
            "AI access" =>
                ("Add Credits", () => { closePreflight(); EventBus.Shared.PublishSettingsOpenRequested("subscription"); }),
            "Shortcuts" =>
                ("Rebind", () =>
                {
                    closePreflight();
                    var target = ShortcutConflictService.Shared.Current.PrimaryRebindableConflict?.EntryId
                        ?? ShortcutConflictService.Shared.Current.PrimaryConflict?.EntryId;
                    App.Current?.OpenShortcutSettings(target);
                }),
            _ => null,
        };
        if (action is null) return null;
        var button = new Button
        {
            Content = action.Value.Title,
            CornerRadius = new CornerRadius(10),
            Padding = new Thickness(8, 0, 8, 0),
            Height = 20,
            MinHeight = 20,
            FontSize = 10.5,
            FontWeight = Microsoft.UI.Text.FontWeights.Medium,
            FontFamily = OverlayFont("RoundedFont"),
            Margin = new Thickness(0, 2, 0, 0),
            VerticalAlignment = VerticalAlignment.Center,
            Background = new SolidColorBrush(Color.FromArgb(0x1F, 0xFF, 0xFF, 0xFF)),
            BorderBrush = new SolidColorBrush(Color.FromArgb(0x28, 0xFF, 0xFF, 0xFF)),
            BorderThickness = new Thickness(1),
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, $"{action.Value.Title}: {check.Title}");
        var run = action.Value.Run;
        button.Click += (_, _) => run();
        return button;
    }
}
