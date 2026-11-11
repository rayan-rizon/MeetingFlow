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

    private void SeparateToolbarFlyout(Button button)
    {
        if (button.Flyout is not { } flyout) return;
        _toolbarFlyouts[button] = flyout;
        StealthWindowSweeper.ProtectFlyout(flyout);
        button.Flyout = null;
        button.Click += (_, _) => ShowToolbarFlyout(button);
    }

    private void ShowToolbarFlyout(Button button)
    {
        if (!_toolbarFlyouts.TryGetValue(button, out var flyout)) return;
        if (flyout is Flyout { Content: FrameworkElement content }) content.DataContext = ViewModel;
        var chip = button.TransformToVisual(ControlBarDragArea).TransformPoint(new Point(0, 0));
        StealthWindowSweeper.Sweep();
        flyout.ShowAt(ControlBarDragArea, new FlyoutShowOptions
        {
            Placement = ReferenceEquals(button, ProfileChipButton) ? FlyoutPlacementMode.Bottom : FlyoutPlacementMode.BottomEdgeAlignedRight,
            Position = new Point(chip.X + button.ActualWidth * (ReferenceEquals(button, ProfileChipButton) ? 0.5 : 1), ControlBarDragArea.ActualHeight + 12),
            ExclusionRect = new Rect(0, -12, ControlBarDragArea.ActualWidth, ControlBarDragArea.ActualHeight + 24)
        });
        // ShowAt can create a new native popup host synchronously. Protect it
        // before returning to the UI loop, rather than waiting for the timer.
        StealthWindowSweeper.Sweep();
    }
}
