using System.Threading;
using System.Threading.Tasks;
using System;
using System.ComponentModel;
using System.Linq;
using System.Text;
using UglyToad.PdfPig;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage.Pickers;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

public sealed partial class SettingsWindow
{
    /// <summary>The current light/dark value of a subtle chrome brush (white-alpha in dark, ink-alpha in light).</summary>
    private Windows.UI.Color SubtleChrome(string key) =>
        RootGrid.Resources[key] is SolidColorBrush brush ? brush.Color : Windows.UI.Color.FromArgb(10, 0xFF, 0xFF, 0xFF);


    private void SettingsRoot_Loaded(object sender, RoutedEventArgs e)
    {
        if (ViewModel.SelectedTabIndex == SettingsViewModel.HistoryTabIndex) _meetingsPage.Refresh();
        _initializingSelections = true;
        try
        {
            SelectComboValue(ToneBox, MeetingModePolicy.ToneLabel(ViewModel.Tone));
            SelectComboValue(LengthBox, MeetingModePolicy.LengthLabel(ViewModel.ResponseLength));
            SelectComboValue(MeetingTypeBox, ViewModel.MeetingType);
            SelectLanguageOption();
            SelectModelOption();
            SelectComboValue(MeetingAudioLangBox, ViewModel.MeetingAudioLanguage);
            MeetingAudioLangBox.ItemEnabled = item => ViewModel.IsMeetingAudioLanguageSelectable(item as string);
            MeetingAudioLangBox.ItemLabel = item => ViewModel.MeetingAudioLanguageLabel(item as string);
            SelectComboValue(WhisperModelBox, ViewModel.SelectedWhisperModel);
            SelectComboValue(ThemeBox, ViewModel.Theme);
            UpdateLayoutStyleCards();
            AnimateAnswerFormatSelection(animate: false);
            AnimateBillingSelection(animate: false);
            PauseBox.SelectedIndex = ViewModel.PauseIndex;
            if (ProfileBox is not null) ProfileBox.SelectedItem = ViewModel.ActiveProfile;
            if (RoutingModeBox is not null)
                RoutingModeBox.SelectedIndex = ViewModel.SelectedTranscriptionRoutingIndex;
            UpdateRoutingCards();
            WhisperModelBox.ItemLabel = item => SttEngineCatalog.WhisperModelTitle(item as string);
            if (STTEngineBox is not null) STTEngineBox.SelectedIndex = ViewModel.SelectedSTTEngineIndex;
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to initialize settings selections", ex);
        }
        finally
        {
            _initializingSelections = false;
        }
    }

    /// <summary>Select the option whose text matches <paramref name="value"/> (or the
    /// closest canonical match), without firing model writes.</summary>
    private static void SelectComboValue(ComboBox? box, string? value)
    {
        if (box is null) return;
        if (string.IsNullOrEmpty(value)) { box.SelectedIndex = -1; return; }

        // Exact matches take precedence over every prefix match.
        var exact = FindComboIndex(box, item => string.Equals(item?.ToString(), value, StringComparison.OrdinalIgnoreCase));
        if (exact >= 0) { box.SelectedIndex = exact; return; }

        box.SelectedIndex = FindComboIndex(box, candidate =>
        {
            var item = candidate?.ToString() ?? string.Empty;
            return item.StartsWith(value, StringComparison.OrdinalIgnoreCase) ||
                value.StartsWith(item.Split(' ')[0], StringComparison.OrdinalIgnoreCase);
        });
    }

    private static int FindComboIndex(ComboBox box, Func<object?, bool> matches)
    {
        for (int i = 0; i < box.Items.Count; i++)
            if (matches(box.Items[i])) return i;
        return -1;
    }

    private void SelectLanguageOption()
    {
        if (OutputLangBox is null) return;
        var code = ViewModel.InterviewLanguage;
        for (int i = 0; i < ViewModel.OutputLanguageOptions.Count; i++)
        {
            if (string.Equals(ViewModel.OutputLanguageOptions[i].Code, code, StringComparison.OrdinalIgnoreCase))
            {
                OutputLangBox.SelectedIndex = i;
                return;
            }
        }
        OutputLangBox.SelectedIndex = 0; // default English
    }

    private void ToneBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (ToneBox?.SelectedItem is string value)
        {
            ViewModel.SetTone(value);
            // Deferred: never re-enter the binding engine inside SelectionChanged.
            DispatcherQueue.TryEnqueue(ViewModel.NotifyStylePreview);
        }
    }

    private void PauseBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        ViewModel.SetPauseIndex(PauseBox.SelectedIndex);
    }

    private void LengthBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (LengthBox?.SelectedItem is string value)
        {
            ViewModel.SetResponseLength(value);
            DispatcherQueue.TryEnqueue(ViewModel.NotifyStylePreview);
        }
    }

    private void MeetingTypeBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (MeetingTypeBox?.SelectedItem is string value)
            ViewModel.SetMeetingType(value);
    }

    private void OutputLangBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (OutputLangBox?.SelectedItem is SupportedLanguageOption opt)
            ViewModel.SetInterviewLanguage(opt.Code);
    }

    private void ModelBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (ModelBox?.SelectedItem is SettingsViewModel.ModelOptionItem option)
            ViewModel.SetSelectedModel(option.RawValue);
    }

    private void SelectModelOption()
    {
        if (ModelBox is null) return;
        for (int i = 0; i < ModelBox.Items.Count; i++)
        {
            if (ModelBox.Items[i] is SettingsViewModel.ModelOptionItem option &&
                string.Equals(option.RawValue, ViewModel.SelectedModel, StringComparison.OrdinalIgnoreCase))
            {
                ModelBox.SelectedIndex = i;
                return;
            }
        }

        ModelBox.SelectedIndex = ModelBox.Items.Count > 0 ? 0 : -1;
    }

    private void ProfileBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (ProfileBox?.SelectedItem is UserProfileModel profile)
            ViewModel.SetActiveProfile(profile.Id);
    }

    private void RoutingModeBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (RoutingModeBox is null) return;
        if (RoutingModeBox.SelectedIndex < 0) return;
        if (RoutingModeBox.SelectedIndex >= ViewModel.TranscriptionRoutingModeValues.Count) return;

        ViewModel.SetTranscriptionRoutingMode(
            ViewModel.TranscriptionRoutingModeValues[RoutingModeBox.SelectedIndex]);
        UpdateRoutingCards();

        _initializingSelections = true;
        try
        {
            if (STTEngineBox is not null)
                STTEngineBox.SelectedIndex = ViewModel.SelectedSTTEngineIndex;
        }
        finally { _initializingSelections = false; }
    }

    private void RoutingCard_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: string tag }) return;
        if (!int.TryParse(tag, out var index)) return;
        if (RoutingModeBox is null) return;
        RoutingModeBox.SelectedIndex = index; // runs RoutingModeBox_SelectionChanged
    }

    /// <summary>Selected mode: brand-tinted fill and stroke; others neutral.</summary>
    private void UpdateRoutingCards()
    {
        var selected = ViewModel.SelectedTranscriptionRoutingIndex;
        var cards = new[] { RoutingCard0, RoutingCard1, RoutingCard2 };
        for (var i = 0; i < cards.Length; i++)
        {
            if (cards[i] is null) continue;
            var on = i == selected;
            cards[i].Background = new SolidColorBrush(on ? Windows.UI.Color.FromArgb(26, 0xFF, 0x55, 0x00) : SubtleChrome("SubtleFill"));
            cards[i].BorderBrush = new SolidColorBrush(on ? Windows.UI.Color.FromArgb(140, 0xFF, 0x55, 0x00) : SubtleChrome("SubtleStroke"));
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetItemStatus(cards[i], on ? "Selected" : string.Empty);
        }
    }

    private void STTEngineBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (STTEngineBox is not null && STTEngineBox.SelectedIndex >= 0)
            ViewModel.SetSelectedSTTEngineByIndex(STTEngineBox.SelectedIndex);
    }

    private void WhisperModelBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (WhisperModelBox?.SelectedItem is string value)
            ViewModel.SetSelectedWhisperModel(value);
    }

    private void MeetingAudioLangBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (MeetingAudioLangBox?.SelectedItem is string value)
            ViewModel.SetMeetingAudioLanguage(value);
    }

    private void LayoutStyleCard_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: string style }) return;
        ViewModel.SetOverlayLayoutStyle(style);
        UpdateLayoutStyleCards();
    }

    private void UpdateLayoutStyleCards()
    {
        var isRefined = string.Equals(ViewModel.OverlayLayoutStyleLabel, "Refined", StringComparison.OrdinalIgnoreCase);
        var cards = new (Button? Card, Border? Frame, Border? Check, bool Selected)[]
        {
            (ClassicLayoutCard, ClassicLayoutFrame, ClassicLayoutCheck, !isRefined),
            (RefinedLayoutCard, RefinedLayoutFrame, RefinedLayoutCheck, isRefined),
        };
        foreach (var (card, frame, check, selected) in cards)
        {
            if (card is null) continue;
            if (frame is not null)
            {
                bool isLight = RootGrid.ActualTheme == ElementTheme.Light;
                frame.Background = new SolidColorBrush(isLight
                    ? Windows.UI.Color.FromArgb(204, 255, 255, 255)
                    : SubtleChrome("SubtleFill"));
                frame.BorderBrush = new SolidColorBrush(selected
                    ? Windows.UI.Color.FromArgb(204, 0xFF, 0x55, 0x00)
                    : (isLight ? Windows.UI.Color.FromArgb(46, 0, 0, 0) : Windows.UI.Color.FromArgb(36, 255, 255, 255)));
                frame.BorderThickness = new Thickness(1.5);
            }
            if (check is not null) check.Visibility = selected ? Visibility.Visible : Visibility.Collapsed;
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetItemStatus(card, selected ? "Selected" : string.Empty);
        }
    }

    private void ThemeBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (ThemeBox?.SelectedItem is string value)
            ViewModel.SetTheme(value);
    }
}
