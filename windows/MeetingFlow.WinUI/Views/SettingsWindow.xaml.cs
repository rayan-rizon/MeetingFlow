using System.ComponentModel;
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

    private bool _sessionTabWired;

    public SettingsWindow()
    {
        ViewModel = new SettingsViewModel();
        this.InitializeComponent();

        Title = "Settings — Meeting Flow";
        ExtendsContentIntoTitleBar = true;
        WindowHelper.ApplyModernWindowStyle(this);
        ThemeManager.Initialize(this);

        ViewModel.PropertyChanged += OnViewModelPropertyChanged;
    }

    public void SelectTab(int index)
    {
        ViewModel.SelectedTabIndex = index;
        if (index == SettingsViewModel.HistoryTabIndex)
            ViewModel.LoadSessions();
    }

    private void OnViewModelPropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(SettingsViewModel.SelectedTabIndex) &&
            ViewModel.SelectedTabIndex == SettingsViewModel.HistoryTabIndex)
        {
            ViewModel.LoadSessions();
            UpdateNoSessionsLabel();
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

    private void ShowTranscriptContent(SessionHistoryItem item)
    {
        if (DetailContentPanel is null) return;
        DetailContentPanel.Children.Clear();

        foreach (var turn in item.Session.Turns)
        {
            bool isInterviewer = turn.Speaker == "interviewer";

            var label = new TextBlock
            {
                Text = isInterviewer ? "INTERVIEWER" : "YOU",
                FontSize = 9,
                FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                Foreground = new SolidColorBrush(isInterviewer
                    ? Color.FromArgb(255, 91, 155, 255)
                    : Color.FromArgb(255, 16, 185, 129)),
                HorizontalAlignment = isInterviewer ? HorizontalAlignment.Left : HorizontalAlignment.Right
            };

            var bubble = new Border
            {
                CornerRadius = new CornerRadius(10),
                Padding = new Thickness(10, 8, 10, 8),
                MaxWidth = 360,
                HorizontalAlignment = isInterviewer ? HorizontalAlignment.Left : HorizontalAlignment.Right,
                Background = new SolidColorBrush(isInterviewer
                    ? Color.FromArgb(26, 91, 155, 255)
                    : Color.FromArgb(26, 16, 185, 129)),
                Child = new TextBlock
                {
                    Text = turn.Text,
                    FontSize = 12,
                    Foreground = new SolidColorBrush(Color.FromArgb(242, 255, 255, 255)),
                    TextWrapping = TextWrapping.Wrap
                }
            };

            var row = new StackPanel
            {
                Spacing = 3,
                HorizontalAlignment = isInterviewer ? HorizontalAlignment.Left : HorizontalAlignment.Right,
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
                var text = line.StartsWith("•") ? line[1..].TrimStart() : line;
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
    public static Visibility IsTabVisible(int tabIndex, int expected)
        => tabIndex == expected ? Visibility.Visible : Visibility.Collapsed;

    /// <summary>
    /// x:Bind function helper — collapses element when text is null or empty.
    /// </summary>
    public static Visibility IsTextVisible(string? text)
        => string.IsNullOrEmpty(text) ? Visibility.Collapsed : Visibility.Visible;

    private void Window_Closed(object sender, WindowEventArgs args)
    {
        ViewModel.Dispose();
    }
}
