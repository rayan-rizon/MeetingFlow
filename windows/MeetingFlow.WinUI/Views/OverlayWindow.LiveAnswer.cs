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
    private void OnReplyRoutingNotice(string? message)
    {
        ReplyRoutingNotice.Text = message ?? string.Empty;
        ReplyRoutingNotice.Visibility = message is null ? Visibility.Collapsed : Visibility.Visible;
        if (message is not null && IsRefinedLayout) RefinedMotion.NoticeIn(ReplyRoutingNotice);
        ToolTipService.SetToolTip(ReplyRoutingNotice, message);
        _hasReplyNotice = message is not null;
        ApplyReplyMode();
    }

    private void OnReplyModePreferenceChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(AppPreferences.ReplyMode)) DispatcherQueue.TryEnqueue(ApplyReplyMode);
    }

    private void AnswerNow_Click(object sender, RoutedEventArgs e) => EventBus.Shared.PublishExplicitReplyRequested(null);

    private void ApplyReplyMode() => ApplyLiveAnswerButton();

    private enum LiveAnswerPhase { Writing, Waiting, Ready, Idle }

    /// <summary>
    /// The bar's Answer button says whether there is something to answer (macOS LiveAnswerButton):
    /// writing (blue, spinner), waiting (brand orange: speech went unanswered, or answers come only
    /// on request), ready (something new was said) and idle (nothing new since the last answer).
    /// The label stays "Answer" so the bar never changes width.
    /// </summary>
    private void ApplyLiveAnswerButton()
    {
        if (LiveAnswerFill is null) return;
        var onRequest = ReplyModePolicy.Parse(AppPreferences.Shared.ReplyMode) == ReplyMode.OnRequest;
        var phase = ViewModel.ShowMomentWriting ? LiveAnswerPhase.Writing
            : !ViewModel.HasNewSpeechSinceAnswer ? LiveAnswerPhase.Idle
            : onRequest || _hasReplyNotice ? LiveAnswerPhase.Waiting
            : LiveAnswerPhase.Ready;
        var (fill, ink, edge) = phase switch
        {
            LiveAnswerPhase.Waiting => (Color.FromArgb(0xFF, 0xFF, 0x55, 0x00), Colors.White, Color.FromArgb(0x59, 0xFF, 0xFF, 0xFF)),
            LiveAnswerPhase.Writing => (Color.FromArgb(0x38, 0x7D, 0xD3, 0xFC), Color.FromArgb(0xFF, 0x7D, 0xD3, 0xFC), Color.FromArgb(0x24, 0xFF, 0xFF, 0xFF)),
            LiveAnswerPhase.Ready => (Color.FromArgb(0x17, 0xFF, 0xFF, 0xFF), Color.FromArgb(0xE0, 0xFF, 0xFF, 0xFF), Color.FromArgb(0x24, 0xFF, 0xFF, 0xFF)),
            _ => (Color.FromArgb(0x0D, 0xFF, 0xFF, 0xFF), Color.FromArgb(0x80, 0xFF, 0xFF, 0xFF), Color.FromArgb(0x1A, 0xFF, 0xFF, 0xFF)),
        };
        LiveAnswerFill.Background = new SolidColorBrush(fill);
        LiveAnswerFill.BorderBrush = new SolidColorBrush(edge);
        LiveAnswerIcon.Foreground = new SolidColorBrush(ink);
        LiveAnswerLabel.Foreground = new SolidColorBrush(ink);
        LiveAnswerSpinner.Foreground = new SolidColorBrush(ink);
        var writing = phase == LiveAnswerPhase.Writing;
        LiveAnswerSpinner.IsActive = writing;
        LiveAnswerSpinner.Visibility = writing ? Visibility.Visible : Visibility.Collapsed;
        LiveAnswerIcon.Visibility = writing ? Visibility.Collapsed : Visibility.Visible;
        LiveAnswerButton.IsEnabled = !writing;
        ToolTipService.SetToolTip(LiveAnswerButton, phase switch
        {
            LiveAnswerPhase.Writing => "Writing the answer. Esc stops it.",
            LiveAnswerPhase.Waiting => $"They said something that was not answered. Answer it now ({ViewModel.AnswerNowKeyLabel})",
            LiveAnswerPhase.Ready => $"Answer what was just said ({ViewModel.AnswerNowKeyLabel})",
            _ => $"Nothing new to answer yet ({ViewModel.AnswerNowKeyLabel} answers the latest speech)",
        });
    }
}
