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
    /// The height the expanded overlay should use: the user's saved size when they have
    /// actually chosen one, otherwise macOS's default rather than the bare minimum.
    /// </summary>
    /// <remarks>
    /// This used to be <c>Math.Max(MinExpandedHeight, saved)</c> at three call sites, which
    /// meant an unset or floor-valued preference resolved to the smallest legal window. The
    /// overlay therefore opened at its minimum every time and the content looked cut off.
    /// </remarks>
    private int ResolveExpandedHeight()
    {
        var content = Math.Max(_screenCapture.IsBusy ? 0 : _automaticExpandedHeight, OverlayLayoutPolicy.ContentHeight(
            RuntimeLaunchOptions.LayoutPreview ? double.NaN : AppPreferences.Shared.OverlayHeight, // previews ignore this PC's saved height
            ViewModel.HasTranscriptContent || ViewModel.ShowCodePanel, ViewModel.HasResponse,
            ViewModel.ShowCodePanel, CaptureIsReadyForSizing,
            CodePanel?.WantedHeight ?? 0));
        // Screenshots waiting in the composer add a row on top of the chips and the field; without
        // room for it the pinned composer overflowed the bottom of a short window after a resume.
        if (!ViewModel.ShowCodePanel && AreaCaptureService.Shared.Attachments.Count > 0)
            content = Math.Max(content, OverlayLayoutPolicy.AttachmentComposerHeight);
        return content
            + (ViewModel.ShowBanner ? OverlayLayoutPolicy.BannerHeight : 0);
    }

    /// <summary>
    /// Sizes the window for the capture panel: tall enough to show everything the panel's body
    /// wants (a long solution is no longer left half hidden behind a scroll bar), up to the
    /// screen's limit, eased like the window growing for a long answer. Tells the panel how much
    /// room it was given, so it never draws taller than the window.
    /// </summary>
    private void FitWindowToCodePanel()
    {
        if (CannotFitCapturePanel) return;
        var area = GetLogicalWorkArea(AppWindow);
        var width = (int)Math.Round(AppWindow.Size.Width / RasterizationScale);
        var fitted = OverlayLayoutPolicy.Fit(width, Math.Min(OverlayLayoutPolicy.MaxHeight, ResolveExpandedHeight()), area.Width, area.Height);
        var chrome = (ViewModel.HasTranscriptContent || ViewModel.ShowCodePanel) ? OverlayLayoutPolicy.CodeWithTranscriptChrome : OverlayLayoutPolicy.CodeOnlyChrome;
        CodePanel.MaximumContentHeight = Math.Max(130, fitted.Height - (ViewModel.ShowBanner ? OverlayLayoutPolicy.BannerHeight : 0) - chrome);
        AnimateWindowHeight(fitted.Height, TimeSpan.FromMilliseconds(280));
    }

    private void ScheduleContentSizing()
    {
        if (CannotQueueContentSizing) return;
        _contentSizingQueued = true;
        DispatcherQueue.TryEnqueue(() =>
        {
            _contentSizingQueued = false;
            GrowForContent();
        });
    }

    private void GrowForContent()
    {
        if (CannotGrowContent) return;
        var area = GetLogicalWorkArea(AppWindow);
        var height = AppWindow.Size.Height / RasterizationScale;
        var responseGrowth = MeasureResponseGrowth();
        var transcriptGrowth = MeasureTranscriptGrowth();
        var compactCap = Math.Min(OverlayLayoutPolicy.TranscriptOnlyMaximumHeight, area.Height * 0.5);
        var transcriptNeed = Math.Min(compactCap, height + transcriptGrowth);
        var responseNeed = responseGrowth > 1 ? height + responseGrowth : 0;
        var proposed = Math.Max(ResolveExpandedHeight(), Math.Max(transcriptNeed, responseNeed));
        var fitted = OverlayLayoutPolicy.Fit((int)Math.Round(AppWindow.Size.Width / RasterizationScale),
            (int)Math.Ceiling(Math.Min(OverlayLayoutPolicy.MaxHeight, proposed)), area.Width, area.Height);
        if (fitted.Height <= height + 1) return;
        _automaticExpandedHeight = fitted.Height - (ViewModel.ShowBanner ? OverlayLayoutPolicy.BannerHeight : 0);
        AnimateWindowHeight(fitted.Height, TimeSpan.FromMilliseconds(280));
    }
    private bool CannotFitCapturePanel => _closed || CodePanel is null || !ViewModel.IsExpanded || !ViewModel.ShowCodePanel || _isResizing;

    private bool CannotQueueContentSizing => _closed || _contentSizingQueued || !ViewModel.IsExpanded || ViewModel.ShowMeetingReport || _isResizing;

    private bool CannotGrowContent => _closed || !ViewModel.IsExpanded || ViewModel.ShowMeetingReport || ViewModel.ShowCodePanel || _isResizing || _isAnimatingHeight;

    private bool CaptureIsReadyForSizing => !_screenCapture.IsBusy && (_screenCapture.HasScreenContext || _screenCapture.HasCodeResult);

    private double MeasureResponseGrowth() => ViewModel.HasResponse && ActiveResponseContent.ActualHeight > _responseExtentAtResize
            ? Math.Max(0, ActiveResponseContent.ActualHeight - ResponseScrollViewer.ViewportHeight) : 0;

    private double MeasureTranscriptGrowth() => ViewModel.HasTranscriptContent && TranscriptScrollViewer.ExtentHeight > _transcriptExtentAtResize
            ? Math.Max(0, TranscriptScrollViewer.ExtentHeight - TranscriptScrollViewer.ViewportHeight) : 0;

}
