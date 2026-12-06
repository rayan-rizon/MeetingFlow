using System;
using System.Collections.Generic;
using System.ComponentModel;
using MeetingFlow.WinUI.Models;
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
        // Recycled rows keep their handlers; detach first so each row has exactly one.
        element.PointerEntered -= TranscriptRow_PointerEntered;
        element.PointerExited -= TranscriptRow_PointerExited;
        element.PointerCanceled -= TranscriptRow_PointerExited;
        element.GotFocus -= TranscriptRow_FocusChanged;
        element.LostFocus -= TranscriptRow_FocusChanged;
        element.PointerEntered += TranscriptRow_PointerEntered;
        element.PointerExited += TranscriptRow_PointerExited;
        element.PointerCanceled += TranscriptRow_PointerExited;
        element.GotFocus += TranscriptRow_FocusChanged;
        element.LostFocus += TranscriptRow_FocusChanged;
        SetTranscriptActionsShown(element, false, animate: false);
        if (_revealedTranscriptRows.Count > 512) _revealedTranscriptRows.Clear();
        if (element.DataContext is TranscriptItem item && _revealedTranscriptRows.Add(item) && !ReplacesLiveBubble(item))
            RevealOverlayElement(element, arrivingRow: true);
    }

    /// <summary>
    /// macOS isLiveHandoff: a committed line that takes over its lane's live bubble appears at once. Fading it in
    /// (80 ms late) after the bubble had already gone left a blank beat, and the line flashed on every commit.
    /// </summary>
    private bool ReplacesLiveBubble(TranscriptItem item)
    {
        bool speaker = item.Speaker == SpeakerLabel.Interviewer;
        bool visible = speaker ? _speakerBubbleWasVisible : _candidateBubbleWasVisible;
        var hiddenAt = speaker ? _speakerBubbleHiddenAt : _candidateBubbleHiddenAt;
        return visible || DateTime.UtcNow - hiddenAt < LiveHandoffWindow;
    }

    private static readonly TimeSpan LiveHandoffWindow = TimeSpan.FromMilliseconds(700);
    private DateTime _speakerBubbleHiddenAt = DateTime.MinValue;
    private DateTime _candidateBubbleHiddenAt = DateTime.MinValue;

    private void TranscriptLane_ThemeChanged(FrameworkElement sender, object args) => StyleTranscriptLane(sender);

    // macOS TranscriptRow: the row's tools show while the pointer is over the line (or a tool has
    // keyboard focus), as an opacity fade, so the header never reflows.
    private void TranscriptRow_PointerEntered(object sender, PointerRoutedEventArgs e)
    {
        if (sender is FrameworkElement row) SetTranscriptActionsShown(row, true, animate: true);
    }

    private void TranscriptRow_PointerExited(object sender, PointerRoutedEventArgs e)
    {
        if (sender is FrameworkElement row) SetTranscriptActionsShown(row, HasFocusWithin(row), animate: true);
    }

    private void TranscriptRow_FocusChanged(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement row) SetTranscriptActionsShown(row, HasFocusWithin(row), animate: true);
    }

    private static bool HasFocusWithin(FrameworkElement row)
    {
        if (row.XamlRoot is null) return false;
        for (var node = FocusManager.GetFocusedElement(row.XamlRoot) as DependencyObject; node is not null; node = VisualTreeHelper.GetParent(node))
            if (ReferenceEquals(node, row)) return true;
        return false;
    }

    private static readonly TimeSpan TranscriptActionsFade = TimeSpan.FromMilliseconds(150); // macOS easeOut 0.15

    private static void SetTranscriptActionsShown(FrameworkElement row, bool shown, bool animate)
    {
        if (row.FindName("TranscriptActions") is not UIElement actions) return;
        actions.OpacityTransition = animate ? new ScalarTransition { Duration = TranscriptActionsFade } : null;
        actions.Opacity = shown ? 1 : 0;
    }

    private void TogglePinLine_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: TranscriptItem item } button) return;
        ViewModel.TogglePinCommand.Execute(item);
        for (DependencyObject? node = button; node is not null; node = VisualTreeHelper.GetParent(node))
            if (node is FrameworkElement { Name: "TranscriptRowFrame" } row) { StyleTranscriptLane(row); break; }
    }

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
        var light = !ThemeManager.OverlayIsDark;
        var color = TranscriptSpeakerColor(item.IsSpeaker && !item.IsUnattributedMicrophone, item.IsUnattributedMicrophone, light);
        if (element.FindName("TranscriptLane") is StackPanel lane)
            lane.Margin = item.IsSpeaker ? new Thickness(10, 0, 44, 0) : new Thickness(44, 0, 10, 0);
        if (element.FindName("SpeakerRule") is Border rule)
        {
            Grid.SetColumn(rule, item.IsSpeaker ? 0 : 2);
            // A pinned line's rule turns brand orange (macOS ruleColor: .brandOrange).
            rule.Background = item.IsPinned
                ? new SolidColorBrush(Color.FromArgb(255, 0xFF, 0x55, 0x00))
                : new SolidColorBrush(Color.FromArgb(166, color.R, color.G, color.B));
        }
        if (element.FindName("TranscriptPinMark") is UIElement pinMark)
            pinMark.Visibility = item.IsPinned ? Visibility.Visible : Visibility.Collapsed;
        if (element.FindName("TranscriptPinButton") is Button pinButton)
        {
            var pinText = item.IsPinned ? "Unpin this line" : "Pin this line";
            ToolTipService.SetToolTip(pinButton, pinText);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(pinButton, pinText);
        }
        if (element.FindName("TranscriptPinIcon") is Controls.AppIcon pinIcon)
            pinIcon.Glyph = item.IsPinned ? "ph:push-pin-fill" : "ph:push-pin";
        if (element.FindName("SpeakerCaption") is TextBlock caption)
            caption.Foreground = new SolidColorBrush(color);
        if (element.FindName("TranscriptIdentity") is StackPanel identity)
        {
            Grid.SetColumn(identity, item.IsSpeaker ? 0 : 1);
            identity.HorizontalAlignment = item.IsSpeaker ? HorizontalAlignment.Left : HorizontalAlignment.Right;
            identity.FlowDirection = item.IsSpeaker ? FlowDirection.LeftToRight : FlowDirection.RightToLeft;
        }
        if (element.FindName("TranscriptSpeakerIcon") is Controls.AppIcon icon)
        {
            // macOS TranscriptSpeaker: person for people, a microphone for unattributed mic audio.
            icon.Glyph = item.IsUnattributedMicrophone ? "ph:microphone-fill" : "ph:user-fill";
            icon.Foreground = new SolidColorBrush(color);
        }
        if (element.FindName("TranscriptBubble") is Border bubble)
        {
            bubble.Background = new SolidColorBrush(Color.FromArgb(light ? (byte)28 : (byte)41, color.R, color.G, color.B));
            bubble.Margin = item.IsSpeaker ? new Thickness(0, 0, 40, 0) : new Thickness(40, 0, 0, 0);
        }
        if (element.FindName("TranscriptBody") is TextBlock body)
            body.TextAlignment = item.IsSpeaker ? TextAlignment.Left : TextAlignment.Right;
    }
}
