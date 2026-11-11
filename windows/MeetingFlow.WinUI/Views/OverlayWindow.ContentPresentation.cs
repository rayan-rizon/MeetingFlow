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
    /// macOS tints the collapsed pill's live capsule brand-orange while paused or while an
    /// answer is waiting, and red while recording, so the pill can carry both cues without
    /// being expanded.
    /// </summary>
    private void UpdateMinimizedDot()
    {
        if (MinLiveIndicator is null || MinLiveCapsule is null) return;
        var amber = ViewModel.IsUserPaused || ViewModel.HasUnseenAnswer;
        var tint = amber
            ? Color.FromArgb(0xFF, 0xFF, 0x55, 0x00)   // Color.brandOrange
            : Color.FromArgb(0xFF, 0xF8, 0x71, 0x71);  // Color.statusDanger
        MinLiveIndicator.Fill = new SolidColorBrush(tint);
        MinLiveCapsule.Background = new SolidColorBrush(Color.FromArgb(0x29, tint.R, tint.G, tint.B));
        MinLiveCapsule.BorderBrush = new SolidColorBrush(Color.FromArgb(0x52, tint.R, tint.G, tint.B));
    }

    private void UpdateContentMode(bool animate)
    {
        if (OverlayContentBorder is null || ReportPanel is null)
            return;

        var showReport = ViewModel.ShowMeetingReport && ViewModel.IsExpanded;
        OverlayContentBorder.Visibility = !showReport && ViewModel.IsExpanded
            ? Visibility.Visible
            : Visibility.Collapsed;
        ReportPanel.Visibility = showReport ? Visibility.Visible : Visibility.Collapsed;

        var liveVisual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(OverlayContentBorder);
        var reportVisual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(ReportPanel);
        liveVisual.StopAnimation("Offset");
        reportVisual.StopAnimation("Offset");

        if (animate && showReport)
            AnimationHelper.FadeIn(ReportPanel, TimeSpan.FromMilliseconds(220));
    }

    private int CurrentReportTargetHeight(int fallbackHeight) =>
        _reportTargetFrame is { } target
            ? (int)Math.Round(target.Height)
            : Math.Max(MinReportHeight, fallbackHeight);
}
