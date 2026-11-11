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

    private void TranscriptItem_Prepared(ItemsRepeater sender, ItemsRepeaterElementPreparedEventArgs args)
    {
        if (args.Element is not FrameworkElement element) return;
        if (element.FindName("TranscriptBody") is TextBlock body)
            body.SetBinding(TextBlock.FontSizeProperty, new Microsoft.UI.Xaml.Data.Binding
            {
                Source = ViewModel,
                Path = new PropertyPath(nameof(OverlayViewModel.AdjustedTranscriptFontSize))
            });
        StyleTranscriptLane(element);
        element.ActualThemeChanged -= TranscriptLane_ThemeChanged;
        element.ActualThemeChanged += TranscriptLane_ThemeChanged;
        if (_revealedTranscriptRows.Count > 512) _revealedTranscriptRows.Clear();
        if (element.DataContext is TranscriptItem item && _revealedTranscriptRows.Add(item))
            RevealOverlayElement(element, arrivingRow: true);
    }

    private void TranscriptLane_ThemeChanged(FrameworkElement sender, object args) => StyleTranscriptLane(sender);

    /// Speaker blue, candidate green, unattributed-microphone orange: shared by the
    /// transcript rows and the one-line ticker.
    private static Color TranscriptSpeakerColor(bool isSpeaker, bool isMicrophoneOnly, bool light) =>
        isMicrophoneOnly
            ? (light ? Color.FromArgb(255, 194, 94, 0) : Color.FromArgb(255, 255, 159, 64))
            : isSpeaker
            ? (light ? Color.FromArgb(255, 13, 89, 217) : Color.FromArgb(255, 115, 173, 255))
            : (light ? Color.FromArgb(255, 0, 122, 61) : Color.FromArgb(255, 92, 217, 140));

    private static void StyleTranscriptLane(FrameworkElement element)
    {
        if (element.DataContext is not TranscriptItem item) return;
        var light = element.ActualTheme == ElementTheme.Light;
        var color = TranscriptSpeakerColor(item.IsSpeaker && !item.IsUnattributedMicrophone, item.IsUnattributedMicrophone, light);
        if (element.FindName("TranscriptLane") is StackPanel lane)
            lane.Margin = item.IsSpeaker ? new Thickness(10, 0, 44, 0) : new Thickness(44, 0, 10, 0);
        if (element.FindName("SpeakerRule") is Border rule)
        {
            Grid.SetColumn(rule, item.IsSpeaker ? 0 : 2);
            rule.Background = new SolidColorBrush(Color.FromArgb(166, color.R, color.G, color.B));
        }
        if (element.FindName("SpeakerCaption") is TextBlock caption)
            caption.Foreground = new SolidColorBrush(color);
        if (element.FindName("TranscriptIdentity") is StackPanel identity)
        {
            Grid.SetColumn(identity, item.IsSpeaker ? 0 : 1);
            identity.HorizontalAlignment = item.IsSpeaker ? HorizontalAlignment.Left : HorizontalAlignment.Right;
            identity.FlowDirection = item.IsSpeaker ? FlowDirection.LeftToRight : FlowDirection.RightToLeft;
        }
        if (element.FindName("TranscriptSpeakerIcon") is Controls.AppIcon icon)
            icon.Foreground = new SolidColorBrush(color);
        if (element.FindName("TranscriptBubble") is Border bubble)
        {
            bubble.Background = new SolidColorBrush(Color.FromArgb(light ? (byte)28 : (byte)41, color.R, color.G, color.B));
            bubble.Margin = item.IsSpeaker ? new Thickness(0, 0, 40, 0) : new Thickness(40, 0, 0, 0);
        }
        if (element.FindName("TranscriptBody") is TextBlock body)
            body.TextAlignment = item.IsSpeaker ? TextAlignment.Left : TextAlignment.Right;
    }
}
