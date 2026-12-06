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
    private bool IsCompactBarVisible => !ViewModel.IsExpanded && !ViewModel.IsBarMinimized;
    private bool IsConversationEmpty => !ViewModel.HasTranscriptContent && !ViewModel.HasResponse && !ViewModel.ShowCodePanel;
    private void OnViewModelPropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        UpdateControlBarDensity();
        ApplyRefinedMotion(e);
        if (e.PropertyName == nameof(OverlayViewModel.IsBarMinimized))
        {
            // After the chrome switch above, which resets the bar's alignment: the cross-fade pins it afterwards.
            SyncBarPresence();
            UpdateResizeEdges();
        }
        if (e.PropertyName == nameof(OverlayViewModel.IsListening)) ResizeMinimizedPill();
        if (ApplyMeetingStateChange(e)) return;
        if (ApplyContentStateChange(e)) return;
        if (ApplyTranscriptStateChange(e)) return;
        if (ApplyReportStateChange(e)) return;
        if (ApplyComposerStateChange(e)) return;
        if (ApplyLiveStateChange(e)) return;
    }
    private bool ApplyMeetingStateChange(PropertyChangedEventArgs e)
    {
        switch (e.PropertyName)
        {
            case nameof(OverlayViewModel.ShowMeetingButton):
            case nameof(OverlayViewModel.CanToggleMeeting):
                PresentShowMeetingButtonChange(e);
                return true;
            case nameof(OverlayViewModel.IsStopArmed):
                PresentIsStopArmedChange(e);
                return true;
            case nameof(OverlayViewModel.ShowBanner):
                PresentShowBannerChange(e);
                return true;
        }
        return false;
    }
    private bool ApplyContentStateChange(PropertyChangedEventArgs e)
    {
        switch (e.PropertyName)
        {
            case nameof(OverlayViewModel.ShowCodePanel):
                PresentShowCodePanelChange(e);
                return true;
            case nameof(OverlayViewModel.HasTranscriptContent):
            case nameof(OverlayViewModel.HasResponse):
                PresentHasTranscriptContentChange(e);
                return true;
        }
        return false;
    }
    private bool ApplyTranscriptStateChange(PropertyChangedEventArgs e)
    {
        switch (e.PropertyName)
        {
            case nameof(OverlayViewModel.OrbState):
                PresentOrbStateChange(e);
                return true;
            case nameof(OverlayViewModel.TranscriptTicker):
                PresentTranscriptTickerChange(e);
                return true;
            case nameof(OverlayViewModel.UsesTranscriptTicker):
                PresentUsesTranscriptTickerChange(e);
                return true;
            case nameof(OverlayViewModel.ShowSpeakerLiveBubble):
                PresentShowSpeakerLiveBubbleChange(e);
                return true;
            case nameof(OverlayViewModel.ShowCandidateLiveBubble):
                PresentShowCandidateLiveBubbleChange(e);
                return true;
            case nameof(OverlayViewModel.ConfidenceScore):
                PresentConfidenceScoreChange(e);
                return true;
        }
        return false;
    }
    private bool ApplyReportStateChange(PropertyChangedEventArgs e)
    {
        switch (e.PropertyName)
        {
            case nameof(OverlayViewModel.ShowReasoningHints):
                PresentShowReasoningHintsChange(e);
                return true;
            case nameof(OverlayViewModel.CurrentMeetingReport):
                PresentCurrentMeetingReportChange(e);
                return true;
            case nameof(OverlayViewModel.ShowMeetingReport):
                PresentShowMeetingReportChange(e);
                return true;
            case nameof(OverlayViewModel.IsThinking):
                PresentIsThinkingChange(e);
                return true;
            case nameof(OverlayViewModel.ThinkingPhaseText):
                PresentThinkingPhaseTextChange(e);
                return true;
        }
        return false;
    }
    private bool ApplyComposerStateChange(PropertyChangedEventArgs e)
    {
        switch (e.PropertyName)
        {
            case nameof(OverlayViewModel.ShowMomentWriting):
            case nameof(OverlayViewModel.HasNewSpeechSinceAnswer):
                PresentShowMomentWritingChange(e);
                return true;
            case nameof(OverlayViewModel.IsGenerating):
                PresentIsGeneratingChange(e);
                return true;
            case nameof(OverlayViewModel.AnswerNotePlaceholder):
            case nameof(OverlayViewModel.CanSendNote):
                PresentAnswerNotePlaceholderChange(e);
                return true;
            case nameof(OverlayViewModel.IsBrowsingEarlierAnswer):
                PresentIsBrowsingEarlierAnswerChange(e);
                return true;
        }
        return false;
    }
    private bool ApplyLiveStateChange(PropertyChangedEventArgs e)
    {
        switch (e.PropertyName)
        {
            case nameof(OverlayViewModel.IsExpanded):
                PresentIsExpandedChange(e);
                return true;
            case nameof(OverlayViewModel.IsListening):
                PresentIsListeningChange(e);
                return true;
            case nameof(OverlayViewModel.HasUnseenAnswer):
                PresentHasUnseenAnswerChange(e);
                return true;
            case nameof(OverlayViewModel.IsUserPaused):
                UpdateMinimizedDot();
                RenderTranscriptTicker();
                return true;
        }
        return false;
    }
    private void PresentShowMeetingButtonChange(PropertyChangedEventArgs e)
    {
                UpdateMeetingButtonHalo();
                // Signing in swaps Sign In for Start: a bar shown alone follows its content's width.
                if (e.PropertyName == nameof(OverlayViewModel.ShowMeetingButton) && IsCompactBarVisible)
                    SetLogicalWindowSize(CompactBarWidth, CollapsedBarHeight(false));
    }

    private void PresentIsStopArmedChange(PropertyChangedEventArgs e)
    {
                UpdateStopCountdown();
    }

    private void PresentShowBannerChange(PropertyChangedEventArgs e)
    {
        FeedbackBanners.Height = FeedbackHeight;
        PresentWithMotion(FeedbackBanners, ViewModel.ShowBanner, BannerMotion);
        ApplyFloatingPill();
        // The view model re-raises ShowBanner whenever the bar is minimized or restored although nothing about the
        // banner changed. Re-sizing the window for that raced the real minimize/restore tween: it resized the pill's
        // window to the full bar height before the tween started, and the minimum-width clamp then grew it to the full
        // bar width in one step, a frame before the surface began to grow.
        var bannerChanged = ViewModel.ShowBanner != _bannerWasShown;
        _bannerWasShown = ViewModel.ShowBanner;
        if (!ViewModel.IsBarMinimized && bannerChanged)
            AnimateWindowHeight(ViewModel.IsExpanded ? ResolveExpandedHeight() : CollapsedBarHeight(false),
                ViewModel.ShowCompactNoticeBanner ? TimeSpan.Zero : TimeSpan.FromMilliseconds(280));
    }

    private bool _bannerWasShown;

    private void PresentShowCodePanelChange(PropertyChangedEventArgs e)
    {
        PresentCapturePanel(ViewModel.ShowCodePanel);
        ConversationColumns.MinHeight = ViewModel.ShowCodePanel ? 160 : 0;
        ConversationColumns.MaxHeight = ViewModel.ShowCodePanel ? 260 : double.PositiveInfinity;
        ConversationColumns.VerticalAlignment = VerticalAlignment.Stretch;
        if (!ViewModel.ShowCodePanel) _automaticExpandedHeight = 0;
        if (ViewModel.IsExpanded && !ViewModel.ShowMeetingReport)
            AnimateWindowHeight(ResolveExpandedHeight(), TimeSpan.FromMilliseconds(280));
        ScheduleContentSizing();
    }

    private void PresentHasTranscriptContentChange(PropertyChangedEventArgs e)
    {
                if (e.PropertyName == nameof(OverlayViewModel.HasResponse))
                {
                    if (ViewModel.HasResponse && !_responseWasVisible)
                        DispatcherQueue.TryEnqueue(() => RevealOverlayElement(ResponsePanel));
                    _responseWasVisible = ViewModel.HasResponse;
                }
                if (IsConversationEmpty)
                    _automaticExpandedHeight = 0;
                ScheduleContentSizing();
    }

    private void PresentOrbStateChange(PropertyChangedEventArgs e)
    {
                UpdateOrbVisuals();
    }

    private void PresentTranscriptTickerChange(PropertyChangedEventArgs e)
    {
                RenderTranscriptTicker();
    }

    private void PresentUsesTranscriptTickerChange(PropertyChangedEventArgs e)
    {
                UpdateTranscriptLayoutButton();
                RenderTranscriptTicker();
    }

    private void PresentShowSpeakerLiveBubbleChange(PropertyChangedEventArgs e)
    {
                if (ViewModel.ShowSpeakerLiveBubble && !_speakerBubbleWasVisible) DispatcherQueue.TryEnqueue(() => RevealOverlayElement(SpeakerLiveBubble, arrivingRow: true));
                if (_speakerBubbleWasVisible && !ViewModel.ShowSpeakerLiveBubble) _speakerBubbleHiddenAt = DateTime.UtcNow;
                _speakerBubbleWasVisible = ViewModel.ShowSpeakerLiveBubble;
    }

    private void PresentShowCandidateLiveBubbleChange(PropertyChangedEventArgs e)
    {
                if (ViewModel.ShowCandidateLiveBubble && !_candidateBubbleWasVisible) DispatcherQueue.TryEnqueue(() => RevealOverlayElement(CandidateLiveBubble, arrivingRow: true));
                if (_candidateBubbleWasVisible && !ViewModel.ShowCandidateLiveBubble) _candidateBubbleHiddenAt = DateTime.UtcNow;
                _candidateBubbleWasVisible = ViewModel.ShowCandidateLiveBubble;
    }

    private void PresentConfidenceScoreChange(PropertyChangedEventArgs e)
    {
                UpdateConfidenceCoachColor();
    }

    private void PresentShowReasoningHintsChange(PropertyChangedEventArgs e)
    {
                if (ReasoningChevron is not null)
                    ReasoningChevron.RenderTransform = new Microsoft.UI.Xaml.Media.RotateTransform
                    {
                        Angle = ViewModel.ShowReasoningHints ? 180 : 0,
                        CenterX = 8, CenterY = 8
                    };
    }

    private void PresentCurrentMeetingReportChange(PropertyChangedEventArgs e)
    {
                if (ReportPanel is not null && ViewModel.CurrentMeetingReport is { } report)
                    ReportPanel.SetReport(
                        report,
                        SubscriptionService.Shared.IsFreePlan,
                        ViewModel.IsLoadingInsights,
                        ViewModel.InsightsError);
    }

    private void PresentShowMeetingReportChange(PropertyChangedEventArgs e)
    {
                UpdateContentMode(animate: true);
                SetReportPresented(ViewModel.ShowMeetingReport);
    }

    private void PresentIsThinkingChange(PropertyChangedEventArgs e)
    {
                ThinkingSkeleton.SetRunning(ViewModel.IsThinking);
                ThinkingLabel.SetRunning(ViewModel.IsThinking);
    }

    private void PresentThinkingPhaseTextChange(PropertyChangedEventArgs e)
    {
                // The phrase swap (old line out, new line in) lives in ShimmerStatusLine; nothing to drive here.
    }

    private void PresentShowMomentWritingChange(PropertyChangedEventArgs e)
    {
                ApplyLiveAnswerButton();
    }

    private void PresentIsGeneratingChange(PropertyChangedEventArgs e)
    {
                if (ViewModel.IsGenerating)
                {
                    ResponseScrollViewer?.ChangeView(null, 0, null, true);
                    // A new answer started: the question being corrected is no longer on screen.
                    CloseQuestionCorrection();
                }
    }

    private void PresentAnswerNotePlaceholderChange(PropertyChangedEventArgs e)
    {
                UpdateComposer();
    }

    private void PresentIsBrowsingEarlierAnswerChange(PropertyChangedEventArgs e)
    {
                // Stepping to another answer starts it from the top.
                ResponseScrollViewer?.ChangeView(null, 0, null, true);
    }

    private void PresentIsExpandedChange(PropertyChangedEventArgs e)
    {
                // Collapsing removes the composer; don't leave quick settings floating alone.
                if (!ViewModel.IsExpanded) QuickSettingsFlyout.Hide();
    }

    private void PresentIsListeningChange(PropertyChangedEventArgs e)
    {
                // The collapsed pill gains a clock and a stop button during a meeting, so it
                // has to be re-sized to its new content — macOS gets this from intrinsic
                // sizing, Windows needs the window driven explicitly.
                if (ViewModel.IsBarMinimized && !ViewModel.IsExpanded)
                    SetLogicalWindowSize(MinimizedBarWidth, MinimizedBarHeight);
                else if (!ViewModel.IsExpanded)
                    SetLogicalWindowSize(CompactBarWidth, CollapsedBarHeight(false));
                UpdateControlBarDensity();
                UpdateMinimizedDot();
    }

    private void PresentHasUnseenAnswerChange(PropertyChangedEventArgs e)
    {
                UpdateMinimizedDot();
    }
}
