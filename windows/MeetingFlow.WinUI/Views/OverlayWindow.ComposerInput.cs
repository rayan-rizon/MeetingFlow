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

    private void AnswerNoteBox_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key == Windows.System.VirtualKey.Enter) { e.Handled = true; SendAnswerNote(); }
        else if (e.Key == Windows.System.VirtualKey.Escape)
        {
            e.Handled = true;
            AnswerNoteBox.Text = string.Empty;
            ViewModel.EndComposingNote();
        }
    }

    private void AnswerNoteBox_TextChanged(object sender, TextChangedEventArgs e) => UpdateComposer();

    private void SetComposerFocused(bool focused)
    {
        _isComposerFocused = focused;
        if (AnswerNoteBorder is null) return;
        var dark = ThemeManager.OverlayIsDark;
        Color Primary(double alpha) => dark
            ? Color.FromArgb((byte)Math.Round(alpha * 255), 0xFF, 0xFF, 0xFF)
            : Color.FromArgb((byte)Math.Round(alpha * 255), 0x11, 0x18, 0x27);
        if (AnswerNoteFocusHalo is not null)
        {
            AnswerNoteFocusHalo.BorderBrush = new SolidColorBrush(Primary(0.07));
            AnswerNoteFocusHalo.Opacity = focused ? 1 : 0;
        }
        if (focused)
        {
            var focusStroke = new LinearGradientBrush { StartPoint = new Point(0, 0), EndPoint = new Point(1, 1) };
            focusStroke.GradientStops.Add(new GradientStop { Color = Primary(0.42), Offset = 0.0 });
            focusStroke.GradientStops.Add(new GradientStop { Color = Primary(0.10), Offset = 0.45 });
            focusStroke.GradientStops.Add(new GradientStop { Color = Primary(0.22), Offset = 1.0 });
            AnswerNoteBorder.BorderBrush = focusStroke;
        }
        else
        {
            var restStroke = new LinearGradientBrush { StartPoint = new Point(0, 0), EndPoint = new Point(0, 1) };
            restStroke.GradientStops.Add(new GradientStop { Color = Primary(0.17), Offset = 0.0 });
            restStroke.GradientStops.Add(new GradientStop { Color = Primary(0.06), Offset = 1.0 });
            AnswerNoteBorder.BorderBrush = restStroke;
        }
        AnswerNoteBorder.Background = new SolidColorBrush(Primary(focused ? 0.075 : 0.055));
    }

    private void AnswerNoteBorder_PointerEntered(object sender, PointerRoutedEventArgs e)
    {
        _isComposerHovered = true;
        UpdateComposer();
    }

    private void AnswerNoteBorder_PointerExited(object sender, PointerRoutedEventArgs e)
    {
        _isComposerHovered = false;
        UpdateComposer();
    }

    private void AnswerNoteBox_GotFocus(object sender, RoutedEventArgs e)
    {
        SetComposerFocused(true);
        UpdateComposer();
    }

    private void AnswerNoteBox_LostFocus(object sender, RoutedEventArgs e)
    {
        SetComposerFocused(false);
        UpdateComposer();
        if (string.IsNullOrWhiteSpace(AnswerNoteBox.Text) && AreaCaptureService.Shared.AttachmentJpeg is null) ViewModel.EndComposingNote();
    }

    private void AnswerNoteSend_Click(object sender, RoutedEventArgs e) => SendAnswerNote();
}
