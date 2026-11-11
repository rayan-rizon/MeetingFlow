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

    private void MeetingAction_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: string key }) ViewModel.RequestIntentResponseCommand.Execute(key);
    }

    /// <summary>Edit the question in place when the transcription misheard a word.</summary>
    private void FixQuestion_Click(object sender, RoutedEventArgs e)
    {
        if (!ViewModel.CanCorrectQuestion) return;
        _questionBeforeCorrection = ViewModel.ActiveQuestionLine;
        QuestionCorrectionBox.Text = _questionBeforeCorrection;
        QuestionLine.Visibility = Visibility.Collapsed;
        QuestionCorrectionPanel.Visibility = Visibility.Visible;
        ReanswerButton.IsEnabled = false;
        QuestionCorrectionBox.Focus(FocusState.Programmatic);
        QuestionCorrectionBox.SelectAll();
    }

    private void CloseQuestionCorrection()
    {
        QuestionCorrectionPanel.Visibility = Visibility.Collapsed;
        QuestionLine.Visibility = Visibility.Collapsed;
    }

    private void QuestionCorrectionBox_TextChanged(object sender, TextChangedEventArgs e)
    {
        var clean = QuestionCorrectionBox.Text.Trim();
        ReanswerButton.IsEnabled = clean.Length > 0 && clean != _questionBeforeCorrection;
    }

    private void QuestionCorrectionBox_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key == Windows.System.VirtualKey.Enter && ReanswerButton.IsEnabled) { e.Handled = true; Reanswer_Click(sender, e); }
        else if (e.Key == Windows.System.VirtualKey.Escape) { e.Handled = true; CloseQuestionCorrection(); }
    }

    private void CancelQuestionCorrection_Click(object sender, RoutedEventArgs e) => CloseQuestionCorrection();

    private void Reanswer_Click(object sender, RoutedEventArgs e)
    {
        ViewModel.CorrectQuestion(QuestionCorrectionBox.Text);
        CloseQuestionCorrection();
    }

    private void ShortcutCheatSheet_Tapped(object sender, Microsoft.UI.Xaml.Input.TappedRoutedEventArgs e) =>
        ViewModel.IsCheatSheetOpen = false;

    /// <summary>
    /// Ctrl+Alt+J / K: page a long answer without the mouse, keeping a few lines of the last view on
    /// screen so the eye does not lose its place (macOS scrollsFromKeyboard).
    /// </summary>
    /// <summary>Alt+Left / Right: the earlier or newer answer, the same as the pager arrows.</summary>
    public void BrowseAnswer(int step)
    {
        ViewModel.IsExpanded = true;
        var command = step < 0 ? ViewModel.PrevResponseCommand : ViewModel.NextResponseCommand;
        if (command.CanExecute(null)) command.Execute(null);
    }

    public void ScrollAnswer(int step)
    {
        ViewModel.IsExpanded = true;
        if (ResponseScrollViewer is not { } scroll || scroll.ScrollableHeight <= 0) return;
        var target = Math.Clamp(scroll.VerticalOffset + step * scroll.ViewportHeight * 0.8, 0, scroll.ScrollableHeight);
        scroll.ChangeView(null, target, null, AnimationHelper.ReducedMotion);
    }

    /// <summary>Ctrl+Alt+N: open the overlay and put the cursor in the note field.</summary>
    public void FocusAnswerNote()
    {
        ViewModel.IsExpanded = true;
        ViewModel.BeginComposingNote();
        Activate();
        DispatcherQueue.TryEnqueue(() => AnswerNoteBox.Focus(FocusState.Keyboard));
    }

    private void SendAnswerNote()
    {
        var text = AnswerNoteBox.Text;
        var area = AreaCaptureService.Shared;
        if (!ViewModel.CanSendNote) return;
        if (area.AttachmentBase64 is { } image)
        {
            // Same gate as any capture read (credits, cooldown, hourly cap). The
            // screenshots stay in the tray when it refuses.
            if (CaptureBilling.TryBegin(CaptureBilling.Kind.Vision) is { } reason)
            {
                area.Report(reason);
                return;
            }
            ViewModel.AskAboutImage(text, image);
            area.Clear();
        }
        else
        {
            if (string.IsNullOrWhiteSpace(text)) return;
            ViewModel.SendNote(text);
        }
        AnswerNoteBox.Text = string.Empty;
    }
}
