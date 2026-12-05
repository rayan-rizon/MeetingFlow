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
            CodePanel?.WantedHeight ?? 0, UsesSingleColumn));
        // Screenshots waiting in the composer add a row on top of the chips and the field; without
        // room for it the pinned composer overflowed the bottom of a short window after a resume.
        if (!ViewModel.ShowCodePanel && AreaCaptureService.Shared.Attachments.Count > 0)
            content = Math.Max(content, OverlayLayoutPolicy.AttachmentComposerHeight);
        return content
            + FeedbackHeight;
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
        CodePanel.MaximumContentHeight = Math.Max(130, fitted.Height - FeedbackHeight - chrome);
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
        var responseDelta = MeasureResponseDelta();
        var transcriptGrowth = MeasureTranscriptGrowth();
        var compactCap = OverlayLayoutPolicy.AutomaticGrowthCap(area.Height);
        var transcriptNeed = transcriptGrowth > 1 || !UsesSingleColumn ? Math.Min(compactCap, height + transcriptGrowth) : 0;
        // The window height that shows the answer exactly: an ordinary answer stops at the cap (and scrolls), a long
        // one may use the 90% maximum Fit applies.
        var responseNeed = responseDelta is { } delta && (delta > 1 || UsesSingleColumn)
            ? OverlayLayoutPolicy.AutomaticGrowthTarget(height + delta, area.Height) : 0;
        var floor = ResolveFloorHeight();
        // One column follows its content both ways, so a short answer leaves no blank band under it. Two columns
        // only ever grow, as before.
        var proposed = UsesSingleColumn && !ViewModel.IsGenerating
            ? Math.Max(floor, Math.Max(transcriptNeed, responseNeed))
            : Math.Max(ResolveExpandedHeight(), Math.Max(transcriptNeed, responseNeed));
        var fitted = OverlayLayoutPolicy.Fit((int)Math.Round(AppWindow.Size.Width / RasterizationScale),
            (int)Math.Ceiling(Math.Min(OverlayLayoutPolicy.MaxHeight, proposed)), area.Width, area.Height);
        var grows = fitted.Height > height + 1;
        // Mid-meeting the window only grows (macOS parity): shrinking when an answer finished moved the
        // composer and chips the user was looking at.
        var shrinks = UsesSingleColumn && !ViewModel.IsGenerating && !ViewModel.IsListening
            && fitted.Height < height - ContentShrinkHysteresis;
        if (!grows && !shrinks) return;
        _automaticExpandedHeight = fitted.Height - FeedbackHeight;
        AnimateWindowHeight(fitted.Height, TimeSpan.FromMilliseconds(280));
    }

    /// <summary>A shrink smaller than this is ignored, so a line wrap or a re-measure never makes the window breathe.</summary>
    private const int ContentShrinkHysteresis = 8;

    /// <summary>The height without the automatic growth: the floor for this content and the user's own size, if they set one.</summary>
    private int ResolveFloorHeight()
    {
        var saved = RuntimeLaunchOptions.LayoutPreview ? double.NaN : AppPreferences.Shared.OverlayHeight;
        var floor = OverlayLayoutPolicy.ContentHeight(saved, ViewModel.HasTranscriptContent || ViewModel.ShowCodePanel,
            ViewModel.HasResponse, ViewModel.ShowCodePanel, CaptureIsReadyForSizing, CodePanel?.WantedHeight ?? 0, UsesSingleColumn);
        if (!ViewModel.ShowCodePanel && AreaCaptureService.Shared.Attachments.Count > 0)
            floor = Math.Max(floor, OverlayLayoutPolicy.AttachmentComposerHeight);
        return floor + FeedbackHeight;
    }

    private bool CannotFitCapturePanel => _closed || CodePanel is null || !ViewModel.IsExpanded || !ViewModel.ShowCodePanel || _isResizing;

    private bool CannotQueueContentSizing => _closed || _contentSizingQueued || !ViewModel.IsExpanded || ViewModel.ShowMeetingReport || _isResizing;

    private bool CannotGrowContent => _closed || !ViewModel.IsExpanded || ViewModel.ShowMeetingReport || ViewModel.ShowCodePanel || _isResizing || _isAnimatingHeight || IsTranscriptLayoutAnimating;

    private bool CaptureIsReadyForSizing => !(_screenCapture.IsCapturing || (_screenCapture.IsAnalyzing && !_screenCapture.HasScreenContext))
        && (_screenCapture.HasScreenContext || _screenCapture.HasCodeResult);

    /// <summary>
    /// How much taller (positive) or shorter (negative) the answer viewport should be to show the answer exactly,
    /// or null when there is nothing to measure. A negative value is the blank band a short answer would leave.
    /// </summary>
    private double? MeasureResponseDelta()
    {
        if (ResponseScrollViewer.ViewportHeight <= 0) return null;
        // Before the first answer the column holds the "Answers will appear here" card. It was never measured,
        // so its wrapped second line was cut off under the composer.
        if (!ViewModel.HasResponse)
        {
            if (!ViewModel.ShowAnswerEmptyState || AnswerEmptyCard.ActualHeight <= 0) return null;
            return AnswerEmptyCard.ActualHeight + AnswerEmptyCard.Margin.Top + AnswerEmptyCard.Margin.Bottom
                - ResponseScrollViewer.ViewportHeight;
        }
        // A user-dragged size is the baseline: content that still fits it does not move the window.
        if (!UsesSingleColumn && ActiveResponseContent.ActualHeight <= _responseExtentAtResize) return null;
        // The answer's natural height from the laid-out children (the column is a vertical StackPanel, so each child
        // is its own height). Reading ActualHeight never invalidates layout, unlike measuring the ScrollViewer's content.
        // The card is a CrispBorder, which wraps its child in a host grid: climb to the card, then to its column.
        var card = ActiveResponseContent.Parent as FrameworkElement;
        while (card is not null and not Border) card = card.Parent as FrameworkElement;
        if (card?.Parent is not StackPanel column) return null;
        double natural = 0;
        var shown = 0;
        foreach (var child in column.Children)
        {
            if (child is not FrameworkElement { Visibility: Visibility.Visible } element) continue;
            natural += element.ActualHeight + element.Margin.Top + element.Margin.Bottom;
            shown++;
        }
        if (shown > 1) natural += column.Spacing * (shown - 1);
        return natural - ResponseScrollViewer.ViewportHeight;
    }

    private void AnswerEmptyCard_SizeChanged(object sender, SizeChangedEventArgs e) => ScheduleContentSizing();

    private double MeasureTranscriptGrowth() => ViewModel.HasTranscriptContent && TranscriptScrollViewer.ExtentHeight > _transcriptExtentAtResize
            ? Math.Max(0, TranscriptScrollViewer.ExtentHeight - TranscriptScrollViewer.ViewportHeight) : 0;

}
