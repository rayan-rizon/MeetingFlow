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
    /// <summary>Opens a small editor on the transcript line (macOS TranscriptRow fix field).</summary>
    private void FixTranscriptLine_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: TranscriptItem item } button) return;
        var reanswers = ViewModel.FixReanswers(item);
        var box = new TextBox { Text = item.Text, TextWrapping = TextWrapping.Wrap, AcceptsReturn = false, Width = 300, MaxHeight = 120 };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(box, "Corrected words");
        var save = new Button { Content = reanswers ? "Re-answer" : "Save", IsEnabled = false };
        var flyout = new Flyout();
        void Submit()
        {
            ViewModel.CorrectTranscriptLine(item, box.Text);
            flyout.Hide();
        }
        box.TextChanged += (_, _) => save.IsEnabled = box.Text.Trim().Length > 0 && box.Text.Trim() != item.Text.Trim();
        box.KeyDown += (_, args) => { if (args.Key == Windows.System.VirtualKey.Enter && save.IsEnabled) { args.Handled = true; Submit(); } };
        save.Click += (_, _) => Submit();
        var panel = new StackPanel { Spacing = 8 };
        panel.Children.Add(box);
        var row = new Grid { ColumnSpacing = 8 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.Children.Add(new TextBlock { Text = reanswers ? "Fix the misheard words, then re-answer." : "Fix the misheard words.", FontSize = 11, Opacity = 0.7, VerticalAlignment = VerticalAlignment.Center, TextWrapping = TextWrapping.Wrap });
        Grid.SetColumn(save, 1);
        row.Children.Add(save);
        panel.Children.Add(row);
        flyout.Content = panel;
        flyout.Opened += (_, _) => { box.Focus(FocusState.Programmatic); box.SelectAll(); };
        UiZoom.Prepare(flyout);
        flyout.ShowAt(button);
    }

    private void AskAI_Click(object sender, RoutedEventArgs e) => EventBus.Shared.PublishExplicitReplyRequested(sender is Button { Tag: TranscriptItem item } ? item.TurnId : null);
    private async void NameSpeaker_Click(object sender, RoutedEventArgs e) {
        if (sender is not Button { Tag: TranscriptItem item }) return;
        var name = new TextBox { Header = "Speaker name (blank resets label)", Text = item.SpeakerName ?? "", MaxLength = 80 };
        var all = new CheckBox { Content = "Apply to this detected voice", IsChecked = item.SpeakerIdentityId != null, IsEnabled = item.SpeakerIdentityId != null };
        var form = new StackPanel { Spacing = 12 }; form.Children.Add(name); form.Children.Add(all); form.Children.Add(new TextBlock { Text = "Voice detection can be wrong. Correct individual turns when needed.", TextWrapping = TextWrapping.Wrap });
        var dialog = new ContentDialog { XamlRoot = MainContainer.XamlRoot, Title = "Speaker label", Content = form, PrimaryButtonText = "Save label", CloseButtonText = "Cancel" };
        if (await dialog.ShowAsync() == ContentDialogResult.Primary) EventBus.Shared.PublishSpeakerLabel(item.TurnId, name.Text.Trim(), all.IsChecked == true);
    }
}
