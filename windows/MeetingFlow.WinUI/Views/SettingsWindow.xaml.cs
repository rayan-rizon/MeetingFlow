using System;
using System.ComponentModel;
using System.Text;
using UglyToad.PdfPig;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage.Pickers;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

/// <summary>
/// Settings window code-behind — sidebar navigation, Mica, theme.
/// </summary>
public sealed partial class SettingsWindow : Window
{
    public SettingsViewModel ViewModel { get; }


    public SettingsWindow()
    {
        ViewModel = new SettingsViewModel();
        this.InitializeComponent();

        Title = "Settings — Meeting Flow";
        ExtendsContentIntoTitleBar = true;
        WindowHelper.ApplyModernWindowStyle(this);
        ThemeManager.Initialize(this);

        // macOS: 800×650 ideal, no minimize/maximize
        var appWindow = Microsoft.UI.Windowing.AppWindow.GetFromWindowId(
            Microsoft.UI.Win32Interop.GetWindowIdFromWindow(
                WinRT.Interop.WindowNative.GetWindowHandle(this)));

        // Size to macOS ideal: 800×650
        appWindow.Resize(new Windows.Graphics.SizeInt32(800, 650));

        // Hide minimize/maximize, keep close (macOS settings window parity)
        if (appWindow.Presenter is Microsoft.UI.Windowing.OverlappedPresenter presenter)
        {
            presenter.IsMinimizable = false;
            presenter.IsMaximizable = false;
            presenter.IsResizable = true;
        }

        // Center on screen
        var display = Microsoft.UI.Windowing.DisplayArea.GetFromWindowId(
            Microsoft.UI.Win32Interop.GetWindowIdFromWindow(
                WinRT.Interop.WindowNative.GetWindowHandle(this)),
            Microsoft.UI.Windowing.DisplayAreaFallback.Primary);
        if (display is not null)
        {
            var workArea = display.WorkArea;
            int x = (workArea.Width - 800) / 2 + workArea.X;
            int y = (workArea.Height - 650) / 2 + workArea.Y;
            appWindow.Move(new Windows.Graphics.PointInt32(x, y));
        }

        ViewModel.PropertyChanged += OnViewModelPropertyChanged;
    }

    public void SelectTab(int index)
    {
        ViewModel.SelectedTabIndex = index;
        if (index == SettingsViewModel.HistoryTabIndex)
            ViewModel.LoadSessions();
    }

    private void SettingsCloseButton_Click(object sender, RoutedEventArgs e)
    {
        this.Close();
    }

    private async void UploadResumeBtn_Click(object sender, RoutedEventArgs e)
    {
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

            await ParseAndApplyResumeAsync(rawText);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to open or parse file", ex);
        }
    }

    private async void PasteParseBtn_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var dataPackageView = Clipboard.GetContent();
            if (dataPackageView.Contains(StandardDataFormats.Text))
            {
                var text = await dataPackageView.GetTextAsync();
                await ParseAndApplyResumeAsync(text);
            }
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to parse from clipboard", ex);
        }
    }

    private async System.Threading.Tasks.Task ParseAndApplyResumeAsync(string rawText)
    {
        if (string.IsNullOrWhiteSpace(rawText)) return;

        try
        {
            // Parse using the new AI Service
            var result = await ResumeParsingService.Shared.ParseTextAsync(rawText);
            
            // Map to AppPreferences directly
            AppPreferences.Shared.JobRole = result.Role;
            AppPreferences.Shared.JobDescription = result.ExtraContext;
            AppPreferences.Shared.ExperienceLevel = result.ExperienceLevel;
            AppPreferences.Shared.Industry = result.Industry;
            AppPreferences.Shared.ResumeText = rawText;
            
            AppLogger.Core.Info("Resume auto-filled successfully.");
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("AI resume parsing failed", ex);
        }
    }

    private void AnimateTabChange()
    {
        if (ContentGrid is null) return;
        AnimationHelper.FadeIn(ContentGrid, TimeSpan.FromMilliseconds(250), 8);
    }

    private void OnViewModelPropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(SettingsViewModel.SelectedTabIndex))
        {
            // Liquid tab transition animation
            AnimateTabChange();

            if (ViewModel.SelectedTabIndex == SettingsViewModel.HistoryTabIndex)
            {
                ViewModel.LoadSessions();
                UpdateNoSessionsLabel();
            }
        }

        if (e.PropertyName == nameof(SettingsViewModel.SelectedSession))
        {
            UpdateSessionDetailPane();
        }
    }

    private void UpdateNoSessionsLabel()
    {
        if (NoSessionsLabel is null) return;
        NoSessionsLabel.Visibility = ViewModel.Sessions.Count == 0
            ? Visibility.Visible
            : Visibility.Collapsed;
    }

    private void UpdateSessionDetailPane()
    {
        if (SessionDetailPane is null || SessionEmptyState is null || DetailContentPanel is null)
            return;

        var session = ViewModel.SelectedSession;
        if (session is null)
        {
            SessionDetailPane.Visibility = Visibility.Collapsed;
            SessionEmptyState.Visibility = Visibility.Visible;
            return;
        }

        SessionDetailPane.Visibility = Visibility.Visible;
        SessionEmptyState.Visibility = Visibility.Collapsed;

        // Update tab button states
        if (ReportTabBtn is not null)
            ReportTabBtn.IsEnabled = session.HasReport;

        // Default to transcript tab
        ShowTranscriptContent(session);
    }

    private static string StripMarkdown(string text)
    {
        // Remove heading markers (## Title → Title)
        text = System.Text.RegularExpressions.Regex.Replace(text, @"(?m)^#{1,6} +", "");
        // Remove bold (**text** or __text__)
        text = System.Text.RegularExpressions.Regex.Replace(text, @"\*\*(.+?)\*\*", "$1");
        text = System.Text.RegularExpressions.Regex.Replace(text, @"__(.+?)__", "$1");
        // Remove italic (*text* or _text_)
        text = System.Text.RegularExpressions.Regex.Replace(text, @"\*(.+?)\*", "$1");
        text = System.Text.RegularExpressions.Regex.Replace(text, @"_(.+?)_", "$1");
        // Remove inline code (`text`)
        text = System.Text.RegularExpressions.Regex.Replace(text, @"`(.+?)`", "$1");
        return text.Trim();
    }

    private void ShowTranscriptContent(SessionHistoryItem item)
    {
        if (DetailContentPanel is null) return;
        DetailContentPanel.Children.Clear();

        foreach (var turn in item.Session.Turns)
        {
            bool isInterviewer = turn.Speaker == "interviewer";
            bool isAi = turn.Speaker is "ai" or "assistant";

            string labelText = isInterviewer ? "INTERVIEWER" : isAi ? "AI ASSIST" : "YOU";
            Color labelColor = isInterviewer
                ? Color.FromArgb(255, 91, 155, 255)
                : isAi
                    ? Color.FromArgb(255, 168, 85, 247)
                    : Color.FromArgb(255, 16, 185, 129);
            Color bubbleColor = isInterviewer
                ? Color.FromArgb(26, 91, 155, 255)
                : isAi
                    ? Color.FromArgb(20, 168, 85, 247)
                    : Color.FromArgb(26, 16, 185, 129);
            var hAlign = isInterviewer ? HorizontalAlignment.Left : HorizontalAlignment.Right;
            string displayText = isAi ? StripMarkdown(turn.Text) : turn.Text;

            var label = new TextBlock
            {
                Text = labelText,
                FontSize = 9,
                FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                Foreground = new SolidColorBrush(labelColor),
                HorizontalAlignment = hAlign
            };

            var bubble = new Border
            {
                CornerRadius = new CornerRadius(10),
                Padding = new Thickness(10, 8, 10, 8),
                MaxWidth = 360,
                HorizontalAlignment = hAlign,
                Background = new SolidColorBrush(bubbleColor),
                Child = new TextBlock
                {
                    Text = displayText,
                    FontSize = 12,
                    Foreground = new SolidColorBrush(Color.FromArgb(242, 255, 255, 255)),
                    TextWrapping = TextWrapping.Wrap
                }
            };

            var row = new StackPanel
            {
                Spacing = 3,
                HorizontalAlignment = hAlign,
                Margin = new Thickness(0, 4, 0, 4)
            };
            row.Children.Add(label);
            row.Children.Add(bubble);
            DetailContentPanel.Children.Add(row);
        }
    }

    // ── Tab button handlers ───────────────────────────────────

    private void TranscriptTabButton_Click(object sender, RoutedEventArgs e)
    {
        if (ViewModel.SelectedSession is { } session)
            ShowTranscriptContent(session);
    }

    private void ReportTabButton_Click(object sender, RoutedEventArgs e)
    {
        if (ViewModel.SelectedSession?.Report is { } report)
            ShowReportContent(report);
    }

    private void ShowReportContent(MeetingFlow.WinUI.Models.MeetingReportModel report)
    {
        if (DetailContentPanel is null) return;
        DetailContentPanel.Children.Clear();

        void AddRow(string label, string value)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Margin = new Thickness(0, 2, 0, 2) };
            row.Children.Add(new TextBlock
            {
                Text = label,
                FontSize = 11,
                Foreground = new SolidColorBrush(Color.FromArgb(153, 255, 255, 255)),
                Width = 140
            });
            row.Children.Add(new TextBlock
            {
                Text = value,
                FontSize = 11,
                FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                Foreground = new SolidColorBrush(Color.FromArgb(230, 255, 255, 255))
            });
            DetailContentPanel.Children.Add(row);
        }

        DetailContentPanel.Children.Add(new TextBlock
        {
            Text = "SESSION STATISTICS",
            FontSize = 10,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            CharacterSpacing = 40,
            Foreground = new SolidColorBrush(Color.FromArgb(153, 255, 255, 255)),
            Margin = new Thickness(0, 0, 0, 6)
        });

        AddRow("Duration", report.FormattedDuration);
        AddRow("Questions", report.InterviewerQuestions.ToString());
        AddRow("Responses", report.CandidateResponses.ToString());
        if (report.AvgCandidateWordCount > 0)
            AddRow("Avg Words/Answer", $"~{report.AvgCandidateWordCount}");
        AddRow("AI Assists", report.AiResponsesGenerated.ToString());
        if (report.AvgConfidence > 0)
            AddRow("Avg Confidence", report.FormattedConfidence);
        if (report.AvgResponseLatencyMs > 0)
            AddRow("Avg Response", report.FormattedLatency);
        AddRow("Est. Cost", report.FormattedCost);

        if (report.CategoryBreakdown.Count > 0)
        {
            DetailContentPanel.Children.Add(new TextBlock
            {
                Text = "QUESTION BREAKDOWN",
                FontSize = 10,
                FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                CharacterSpacing = 40,
                Foreground = new SolidColorBrush(Color.FromArgb(153, 255, 255, 255)),
                Margin = new Thickness(0, 12, 0, 6)
            });
            foreach (var (displayName, _, count) in report.SortedCategories)
                AddRow(displayName, count.ToString());
        }

        if (!string.IsNullOrWhiteSpace(report.AiInsights))
        {
            DetailContentPanel.Children.Add(new TextBlock
            {
                Text = "AI INSIGHTS",
                FontSize = 10,
                FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                CharacterSpacing = 40,
                Foreground = new SolidColorBrush(Color.FromArgb(153, 255, 255, 255)),
                Margin = new Thickness(0, 12, 0, 6)
            });
            foreach (var line in report.AiInsights.Split('\n', System.StringSplitOptions.RemoveEmptyEntries | System.StringSplitOptions.TrimEntries))
            {
                var raw = line.StartsWith("•") ? line[1..].TrimStart() : line;
                var text = StripMarkdown(raw);
                DetailContentPanel.Children.Add(new TextBlock
                {
                    Text = $"• {text}",
                    FontSize = 11,
                    TextWrapping = TextWrapping.Wrap,
                    Foreground = new SolidColorBrush(Color.FromArgb(200, 255, 255, 255)),
                    Margin = new Thickness(0, 2, 0, 2)
                });
            }
        }
    }

    /// <summary>
    /// x:Bind function helper — returns Visible when tabIndex == expected.
    /// </summary>
    public Visibility IsTabVisible(int tabIndex, int expected)
        => tabIndex == expected ? Visibility.Visible : Visibility.Collapsed;

    /// <summary>x:Bind helper — returns Collapsed when value is true, Visible when false.</summary>
    public Visibility InverseVisibility(bool value) =>
        value ? Visibility.Collapsed : Visibility.Visible;

    /// <summary>
    /// x:Bind function helper — collapses element when text is null or empty.
    /// </summary>
    public Visibility IsTextVisible(string? text)
        => string.IsNullOrEmpty(text) ? Visibility.Collapsed : Visibility.Visible;

    private void Window_Closed(object sender, WindowEventArgs args)
    {
        ViewModel.Dispose();
    }
}
