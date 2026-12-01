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
        var hovered = _isLiveAnswerHovered && phase != LiveAnswerPhase.Writing;
        var isDark = ThemeManager.OverlayIsDark;
        var baseInk = isDark ? Colors.White : Color.FromArgb(0xFF, 0x11, 0x18, 0x27);
        var primaryText = isDark ? Color.FromArgb(0xFF, 0xF5, 0xF5, 0xF7) : Color.FromArgb(0xFF, 0x18, 0x18, 0x1B);
        var secondaryText = isDark ? Color.FromArgb(0xFF, 0xA5, 0xA5, 0xB0) : Color.FromArgb(0xFF, 0x52, 0x52, 0x5B);
        var infoBlue = isDark ? Color.FromArgb(0xFF, 0x7D, 0xD3, 0xFC) : Color.FromArgb(0xFF, 0x03, 0x69, 0xA1);
        var (fill, ink, edge) = phase switch
        {
            LiveAnswerPhase.Waiting => (
                hovered ? Color.FromArgb(0xFF, 0xFF, 0x6A, 0x1F) : Color.FromArgb(0xFF, 0xFF, 0x55, 0x00),
                Colors.White,
                Color.FromArgb(hovered ? (byte)0x80 : (byte)0x59, 0xFF, 0xFF, 0xFF)),
            LiveAnswerPhase.Writing => (
                Color.FromArgb(isDark ? (byte)0x38 : (byte)0x24, infoBlue.R, infoBlue.G, infoBlue.B),
                infoBlue,
                Color.FromArgb(isDark ? (byte)0x38 : (byte)0x42, infoBlue.R, infoBlue.G, infoBlue.B)),
            LiveAnswerPhase.Ready => (
                Color.FromArgb(isDark ? (hovered ? (byte)0x26 : (byte)0x17) : (hovered ? (byte)0x20 : (byte)0x14), baseInk.R, baseInk.G, baseInk.B),
                primaryText,
                Color.FromArgb(isDark ? (hovered ? (byte)0x42 : (byte)0x26) : (hovered ? (byte)0x38 : (byte)0x22), baseInk.R, baseInk.G, baseInk.B)),
            _ => (
                Color.FromArgb(isDark ? (hovered ? (byte)0x18 : (byte)0x0E) : (hovered ? (byte)0x14 : (byte)0x0B), baseInk.R, baseInk.G, baseInk.B),
                hovered ? primaryText : secondaryText,
                Color.FromArgb(isDark ? (hovered ? (byte)0x34 : (byte)0x1D) : (hovered ? (byte)0x2E : (byte)0x1A), baseInk.R, baseInk.G, baseInk.B)),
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
