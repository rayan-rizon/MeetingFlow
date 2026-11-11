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

    private void ConsumePendingNewProfile()
    {
        if (!PendingNewProfile || RootGrid?.XamlRoot is null) return;
        PendingNewProfile = false;
        DispatcherQueue.TryEnqueue(() => AddProfileBtn_Click(this, new RoutedEventArgs()));
    }

    private async void AddProfileBtn_Click(object sender, RoutedEventArgs e)
    {
        var nameBox = new TextBox { PlaceholderText = "e.g. Google SWE Meeting", MinWidth = 260 };
        var dialog = new ContentDialog
        {
            Title = "New Profile",
            Content = new StackPanel
            {
                Spacing = 10,
                Children =
                {
                    nameBox,
                    new TextBlock
                    {
                        Text = ViewModel.ProfileLimitDescription,
                        FontSize = 11,
                        TextWrapping = TextWrapping.Wrap,
                        Foreground = SettingsBrush("TextSecondary")
                    }
                }
            },
            PrimaryButtonText = "Create",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
            XamlRoot = RootGrid.XamlRoot,
            RequestedTheme = RootGrid.ActualTheme
        };

        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        var createResult = await ViewModel.TryCreateProfileAsync(nameBox.Text);
        if (!createResult.Success)
        {
            await new ContentDialog
            {
                Title = "Profile not created",
                Content = new TextBlock { Text = createResult.Error, TextWrapping = TextWrapping.Wrap },
                CloseButtonText = "OK",
                XamlRoot = RootGrid.XamlRoot,
                RequestedTheme = RootGrid.ActualTheme
            }.ShowAsync();
        }
    }

    private async void RenameProfileBtn_Click(object sender, RoutedEventArgs e)
    {
        var nameBox = new TextBox { Text = ViewModel.ActiveProfileName, MinWidth = 260 };
        nameBox.SelectAll();
        var dialog = new ContentDialog
        {
            Title = "Rename Profile",
            Content = nameBox,
            PrimaryButtonText = "Save",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
            XamlRoot = RootGrid.XamlRoot,
            RequestedTheme = RootGrid.ActualTheme
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        ViewModel.RenameActiveProfile(nameBox.Text);
    }

    private async void DeleteProfileBtn_Click(object sender, RoutedEventArgs e)
    {
        if (!ViewModel.CanDeleteActiveProfile) return;
        if (await ConfirmDestructiveAsync(
                $"Delete “{ViewModel.ActiveProfileName}”?",
                "Its job details, résumé and answer settings are removed. Meetings already saved stay in History.",
                "Delete Profile"))
        {
            ViewModel.DeleteActiveProfile();
        }
    }
    private (Guid Generation, Guid ProfileId, string? UserId) CaptureResumeContext() =>
        (ProfileManager.Shared.EditGeneration, ProfileManager.Shared.ActiveProfile.Id, SupabaseService.Shared.CurrentUser?.Id);
    private bool IsResumeContextCurrent((Guid Generation, Guid ProfileId, string? UserId) context) =>
        !_resumeWindowClosed && context == CaptureResumeContext();

    private async void UploadResumeBtn_Click(object sender, RoutedEventArgs e)
    {
        var context = CaptureResumeContext();
        try
        {
            var picker = new FileOpenPicker();
            WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(this));
            picker.ViewMode = PickerViewMode.List;
            picker.SuggestedStartLocation = PickerLocationId.DocumentsLibrary;
            picker.FileTypeFilter.Add(".pdf");
            picker.FileTypeFilter.Add(".txt");

            var file = await picker.PickSingleFileAsync();
            if (file is null) return;

            string rawText;
            if (file.FileType.Equals(".pdf", StringComparison.OrdinalIgnoreCase))
            {
                using var stream = await file.OpenStreamForReadAsync();
                using var document = PdfDocument.Open(stream);
                var sb = new StringBuilder();
                foreach (var page in document.GetPages())
                {
                    sb.AppendLine(page.Text);
                }
                rawText = sb.ToString();
            }
            else
            {
                rawText = await Windows.Storage.FileIO.ReadTextAsync(file);
            }

            await ParseAndApplyResumeAsync(rawText, context);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to open or parse file", ex);
        }
    }

    // ── Reference documents ───────────────────────────────────────────────

    private void RenderReferenceDocuments()
    {
        var store = ReferenceDocumentStore.Shared;
        store.ReloadForActiveProfile();
        ReferenceDocsList.Children.Clear();
        foreach (var document in store.Documents)
        {
            var row = new Grid { ColumnSpacing = 10 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var text = new StackPanel { Spacing = 1 };
            text.Children.Add(new TextBlock { Text = document.Name, FontSize = 12, TextTrimming = TextTrimming.CharacterEllipsis });
            text.Children.Add(new TextBlock
            {
                Text = $"{document.Text.Length:N0} characters",
                FontSize = 11,
                Opacity = 0.7,
            });
            var remove = new Button { Content = "Remove", FontSize = 11, Padding = new Thickness(10, 3, 10, 3), CornerRadius = new CornerRadius(12) };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(remove, $"Remove {document.Name}");
            var id = document.Id;
            remove.Click += (_, _) => store.Remove(id);
            Grid.SetColumn(remove, 1);
            row.Children.Add(text);
            row.Children.Add(remove);
            ReferenceDocsList.Children.Add(row);
        }
        string? status = store.Indexing switch
        {
            ReferenceDocumentStore.IndexingPhase.Indexing => $"Indexing for search… {store.IndexedDone} of {store.IndexedTotal} passages",
            ReferenceDocumentStore.IndexingPhase.Failed => "Searching by words only for now. Indexing retries when a meeting starts.",
            _ => null,
        };
        if (status is not null)
            ReferenceDocsList.Children.Add(new TextBlock { Text = status, FontSize = 11, Opacity = 0.7, TextWrapping = TextWrapping.Wrap });
        AddReferenceDocBtn.IsEnabled = store.Documents.Count < ReferenceDocumentStore.MaxDocuments;
    }

    private async void AddReferenceDocBtn_Click(object sender, RoutedEventArgs e)
    {
        ReferenceDocsError.Visibility = Visibility.Collapsed;
        try
        {
            var picker = new FileOpenPicker();
            WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(this));
            picker.ViewMode = PickerViewMode.List;
            picker.SuggestedStartLocation = PickerLocationId.DocumentsLibrary;
            foreach (var type in new[] { ".pdf", ".docx", ".txt", ".md" }) picker.FileTypeFilter.Add(type);

            var files = await picker.PickMultipleFilesAsync();
            foreach (var file in files)
            {
                using var stream = await file.OpenStreamForReadAsync();
                var name = file.Name;
                await Task.Run(() => ReferenceDocumentStore.Shared.Add(name, stream));
            }
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Reference document not added: {ex.Message}");
            ReferenceDocsError.Text = ex is InvalidOperationException ? ex.Message : "Couldn't add that file. Try again.";
            ReferenceDocsError.Visibility = Visibility.Visible;
        }
        RenderReferenceDocuments();
    }

    private async void PasteParseBtn_Click(object sender, RoutedEventArgs e)
    {
        var context = CaptureResumeContext();
        try
        {
            var typedText = ResumeTextBox?.Text;
            if (!string.IsNullOrWhiteSpace(typedText))
            {
                await ParseAndApplyResumeAsync(typedText, context);
                return;
            }

            var dataPackageView = Clipboard.GetContent();
            if (dataPackageView.Contains(StandardDataFormats.Text))
            {
                var clipboardText = await dataPackageView.GetTextAsync();
                await ParseAndApplyResumeAsync(clipboardText, context);
            }
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to parse from clipboard", ex);
        }
    }

    private async System.Threading.Tasks.Task ParseAndApplyResumeAsync(string rawText, (Guid Generation, Guid ProfileId, string? UserId) context)
    {
        if (string.IsNullOrWhiteSpace(rawText) || !IsResumeContextCurrent(context)) return;

        try
        {
            // Parse using the new AI Service
            var result = await ResumeParsingService.Shared.ParseTextAsync(rawText);
            if (!IsResumeContextCurrent(context)) return;

            // Persist to the ACTIVE PROFILE — this is what the AI runtime reads.
            // (Mirrors macOS InterviewSetupView.parseRawText writing to activeProfile.)
            var profile = ProfileManager.Shared.ActiveProfile;
            var changed = ParsedProfileChanges(result, profile);
            if (!string.IsNullOrWhiteSpace(result.Role)) profile.Role = result.Role;
            // Keep the full text. The parser's summary is 2-3 sentences; replacing
            // the CV with it left the answer model without the employers, metrics,
            // degree and certifications it is told to answer from.
            profile.ResumeText = rawText;
            if (!string.IsNullOrWhiteSpace(result.ExperienceLevel)) profile.ExperienceLevel = result.ExperienceLevel;
            if (!string.IsNullOrWhiteSpace(result.Industry)) profile.Industry = result.Industry;
            ProfileManager.Shared.SaveProfile(profile);
            ConversationContextManager.Shared.InvalidateSystemPromptCache();

            // Refresh the bound settings fields so the UI reflects the parsed values.
            ViewModel.RefreshProfileFields();
            // Re-sync the SelectionChanged-driven dropdowns to the parsed profile.
            _initializingSelections = true;
            try
            {
                SelectComboValue(ToneBox, MeetingModePolicy.ToneLabel(ViewModel.Tone));
                SelectComboValue(LengthBox, MeetingModePolicy.LengthLabel(ViewModel.ResponseLength));
                SelectComboValue(MeetingTypeBox, ViewModel.MeetingType);
                SelectLanguageOption();
            }
            finally { _initializingSelections = false; }

            AppLogger.Core.Info("Resume auto-filled successfully.");
            ProfileParseErrorText.Visibility = Visibility.Collapsed;
            ProfileParseConfirmText.Text = changed.Count == 0
                ? "✓ Résumé read. Nothing new to fill in."
                : "✓ Updated your " + JoinNatural(changed) + " below.";
            ProfileParseConfirmText.Visibility = Visibility.Visible;
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("AI resume parsing failed", ex);
            ProfileParseConfirmText.Visibility = Visibility.Collapsed;
            ProfileParseErrorText.Text = "Couldn't read that résumé. Try again or paste the text instead.";
            ProfileParseErrorText.Visibility = Visibility.Visible;
        }
    }

    private static System.Collections.Generic.List<string> ParsedProfileChanges(ResumeParseResult result, UserProfileModel profile)
    {
        var changed = new System.Collections.Generic.List<string>();
        if (!string.IsNullOrWhiteSpace(result.Role) && result.Role != profile.Role) changed.Add("role");
        if (!string.IsNullOrWhiteSpace(result.ExperienceLevel) && result.ExperienceLevel != profile.ExperienceLevel) changed.Add("level");
        if (!string.IsNullOrWhiteSpace(result.Industry) && result.Industry != profile.Industry) changed.Add("industry");
        return changed;
    }

    private static string JoinNatural(System.Collections.Generic.IReadOnlyList<string> parts) => parts.Count switch
    {
        1 => parts[0],
        2 => $"{parts[0]} and {parts[1]}",
        _ => string.Join(", ", parts.Take(parts.Count - 1)) + $" and {parts[^1]}",
    };
}
