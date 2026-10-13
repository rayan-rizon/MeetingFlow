using System;
using System.Collections.Generic;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;
using Windows.Storage.Pickers;
using Windows.UI;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Post-meeting report panel — WinUI 3 port of macOS MeetingReportView.swift.
/// Displays session stats, category breakdown bar chart, AI insights, and performance metrics.
/// </summary>
public sealed partial class MeetingReportPanel : UserControl
{
    private MeetingReportModel? _report;
    private double _balanceSpeakerFraction;
    private bool _isFreePlan;
    private bool _isLoadingInsights;
    private string? _insightsError;

    /// <summary>Window handle required for FileSavePicker. Set by the parent window.</summary>
    public IntPtr WindowHandle { get; set; }

    // ── Category color map (macOS parity) ────────────────────
    private static Color CategoryColor(string rawValue) => rawValue switch
    {
        "technical"    => Color.FromArgb(255,  91, 155, 255),  // blue
        "behavioral"   => Color.FromArgb(255, 245, 158,  11),  // orange
        "situational"  => Color.FromArgb(255,  16, 185, 129),  // green
        "competency"   => Color.FromArgb(255,  20, 184, 166),  // teal
        "system_design"=> Color.FromArgb(255,  99, 102, 241),  // indigo
        "case_study"   => Color.FromArgb(255,   6, 182, 212),  // cyan
        "culture_fit"  => Color.FromArgb(255, 236,  72, 153),  // pink
        "roleplay"     => Color.FromArgb(255,  52, 211, 153),  // mint
        "small_talk"   => Color.FromArgb(255, 148, 163, 184),  // slate
        _              => Color.FromArgb(255, 148, 163, 184),   // gray
    };

    public MeetingReportPanel()
    {
        this.InitializeComponent();
        SizeChanged += (_, args) => ApplyResponsiveMetricLayout(args.NewSize.Width);
        BalanceBarContainer.SizeChanged += (_, args) =>
        {
            BalanceSpeakerFill.Width = Math.Max(4, args.NewSize.Width * _balanceSpeakerFraction);
        };
        ActualThemeChanged += (_, _) =>
        {
            ApplyAdaptiveReportTheme();
            if (_report is { } report)
            {
                SetReport(report, _isFreePlan, _isLoadingInsights, _insightsError);
            }
        };
        ApplyAdaptiveReportTheme();
    }

    /// <summary>Populate the panel with a completed session report.</summary>
    public void SetReport(MeetingReportModel report, bool isFreePlan = false, bool isLoadingInsights = false, string? insightsError = null)
    {
        _report = report;
        _isFreePlan = isFreePlan;
        _isLoadingInsights = isLoadingInsights;
        _insightsError = insightsError;
        ReportMetaText.Text = $"{report.Date:g}  \u00B7  {report.ProfileName}";
        PopulateStats(report);
        PopulateConversationBalance(report);
        PopulateCategoryBreakdown(report);
        PopulateInsights(report, isFreePlan, isLoadingInsights, insightsError);
        PopulatePerformance(report);
        CaptureSection.Visibility = report.Captures.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        CaptureItems.ItemsSource = report.Captures;
        ApplyResponsiveMetricLayout(ActualWidth);
    }

    internal static int ResolveMetricColumnCount(double availableWidth) =>
        availableWidth >= 620 ? 4 : 2;

    private void ApplyResponsiveMetricLayout(double availableWidth)
    {
        int columnCount = ResolveMetricColumnCount(availableWidth);
        ConfigureMetricGrid(
            StatsGrid,
            [StatCard0, StatCard1, StatCard2, StatCard3],
            columnCount);
        ConfigureMetricGrid(
            PerformanceGrid,
            [PerfCard0, PerfCard1, PerfCard2, PerfCard3],
            columnCount);
    }

    private static void ConfigureMetricGrid(
        Grid grid,
        IReadOnlyList<FrameworkElement> cards,
        int columnCount)
    {
        grid.ColumnDefinitions.Clear();
        for (int index = 0; index < columnCount; index++)
        {
            grid.ColumnDefinitions.Add(new ColumnDefinition
            {
                Width = new GridLength(1, GridUnitType.Star)
            });
        }

        for (int index = 0; index < cards.Count; index++)
        {
            Grid.SetColumn(cards[index], index % columnCount);
            Grid.SetRow(cards[index], index / columnCount);
        }
    }

    private void ApplyAdaptiveReportTheme()
    {
        bool isLight = ActualTheme == ElementTheme.Light;
        SetResourceBrush("ReportCardBg", isLight ? Color.FromArgb(217, 255, 255, 255) : Color.FromArgb(64, 0, 0, 0));
        SetResourceBrush("ReportBorder", isLight ? Color.FromArgb(31, 17, 24, 39) : Color.FromArgb(31, 255, 255, 255));
        SetResourceBrush("TextPrimary", isLight ? Color.FromArgb(255, 17, 24, 39) : Color.FromArgb(240, 240, 240, 240));
        SetResourceBrush("TextSecondary", isLight ? Color.FromArgb(255, 75, 85, 99) : Color.FromArgb(179, 255, 255, 255));
        SetResourceBrush("TextDimmed", isLight ? Color.FromArgb(255, 107, 114, 128) : Color.FromArgb(128, 255, 255, 255));
    }

    private void SetResourceBrush(string key, Color color)
    {
        if (Resources[key] is SolidColorBrush brush)
        {
            brush.Color = color;
        }
    }

    private SolidColorBrush ReportBrush(string key) =>
        Resources[key] as SolidColorBrush ?? new SolidColorBrush(Microsoft.UI.Colors.Gray);

    // ── Stats Grid ───────────────────────────────────────────

    private void PopulateStats(MeetingReportModel report)
    {
        StatDuration.Text = report.FormattedDuration;
        StatQuestions.Text = report.InterviewerQuestions.ToString();
        StatAvgWords.Text = report.AvgCandidateWordCount > 0 ? report.AvgCandidateWordCount.ToString() : "—";

        if (report.AvgConfidence > 0)
        {
            StatConfidence.Text = report.FormattedConfidence;

            // Dynamic confidence color (macOS: green > 0.8, yellow > 0.6, red otherwise)
            Color tintColor;
            if (report.AvgConfidence >= 0.80f)
                tintColor = Color.FromArgb(255, 16, 185, 129);   // green
            else if (report.AvgConfidence >= 0.60f)
                tintColor = Color.FromArgb(255, 246, 165, 13);   // amber
            else
                tintColor = Color.FromArgb(255, 239, 68, 68);    // red

            ConfidenceIcon.Foreground = new SolidColorBrush(tintColor);
            ConfidenceTintBg.Color = Color.FromArgb(26, tintColor.R, tintColor.G, tintColor.B);
            ConfidenceTintBorder.Color = tintColor;
        }
        else
        {
            StatConfidence.Text = "—";
        }
    }

    // ── Conversation Balance ─────────────────────────────────

    private void PopulateConversationBalance(MeetingReportModel report)
    {
        int total = report.InterviewerQuestions + report.CandidateResponses;
        if (total == 0)
        {
            BalanceSection.Visibility = Visibility.Collapsed;
            return;
        }

        BalanceSection.Visibility = Visibility.Visible;
        _balanceSpeakerFraction = (double)report.InterviewerQuestions / total;
        BalanceSpeakerFill.Width = Math.Max(4, BalanceBarContainer.ActualWidth * _balanceSpeakerFraction);

        BalanceSpeakerLabel.Text = $"Interviewer ({report.InterviewerQuestions})";
        BalanceCandidateLabel.Text = $"You ({report.CandidateResponses})";
        if (report.AvgCandidateWordCount > 0)
            BalanceWordsLabel.Text = $"~{report.AvgCandidateWordCount} words / answer";
        else
            BalanceWordsLabel.Text = string.Empty;
    }

    // ── Category Breakdown ───────────────────────────────────

    private void PopulateCategoryBreakdown(MeetingReportModel report)
    {
        CategoryBarsPanel.Children.Clear();

        if (report.CategoryBreakdown.Count == 0)
        {
            CategorySection.Visibility = Visibility.Collapsed;
            return;
        }

        CategorySection.Visibility = Visibility.Visible;
        var sorted = report.SortedCategories;

        foreach (var (displayName, rawValue, count) in sorted)
        {
            var fraction = report.CategoryFraction(count);
            var barColor = CategoryColor(rawValue);
            var barRow = BuildCategoryBar(displayName, count, fraction, barColor);
            CategoryBarsPanel.Children.Add(barRow);
        }
    }

    /// <summary>Builds one bar row: [track+fill] [name (count)]</summary>
    private Grid BuildCategoryBar(string name, int count, double fraction, Color color)
    {
        var grid = new Grid { ColumnSpacing = 10 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        // Track (background) + fill (foreground) using a RelativePanel as progress bar
        var track = new Border
        {
            Height = 8,
            CornerRadius = new CornerRadius(4),
            Background = ReportBrush("ReportBorder"),
            VerticalAlignment = VerticalAlignment.Center
        };

        var fillBorder = new Border
        {
            Height = 8,
            CornerRadius = new CornerRadius(4),
            HorizontalAlignment = HorizontalAlignment.Left,
            VerticalAlignment = VerticalAlignment.Center
        };
        fillBorder.Background = new LinearGradientBrush
        {
            StartPoint = new Windows.Foundation.Point(0, 0),
            EndPoint = new Windows.Foundation.Point(1, 0),
            GradientStops = new GradientStopCollection
            {
                new GradientStop { Color = Color.FromArgb(179, color.R, color.G, color.B), Offset = 0 },
                new GradientStop { Color = color, Offset = 1 }
            }
        };

        // Use SizeChanged to compute width relative to parent track
        track.SizeChanged += (sender, e) =>
        {
            fillBorder.Width = e.NewSize.Width * Math.Max(0.04, fraction);
        };

        var barGrid = new Grid();
        barGrid.Children.Add(track);
        barGrid.Children.Add(fillBorder);
        Grid.SetColumn(barGrid, 0);

        // Label: "Name (count)"
        var labelPanel = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 4
        };
        labelPanel.Children.Add(new TextBlock
        {
            Text = name,
            FontSize = 11,
            FontWeight = Microsoft.UI.Text.FontWeights.Medium,
            FontFamily = new FontFamily("Segoe UI Variable Small"),
            Foreground = ReportBrush("TextSecondary"),
            VerticalAlignment = VerticalAlignment.Center
        });
        labelPanel.Children.Add(new TextBlock
        {
            Text = $"({count})",
            FontSize = 10,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            FontFamily = new FontFamily("Cascadia Mono"),
            Foreground = ReportBrush("TextDimmed"),
            VerticalAlignment = VerticalAlignment.Center
        });
        Grid.SetColumn(labelPanel, 1);

        grid.Children.Add(barGrid);
        grid.Children.Add(labelPanel);
        return grid;
    }

    // ── AI Insights ──────────────────────────────────────────

    private void PopulateInsights(MeetingReportModel report, bool isFreePlan, bool isLoadingInsights, string? insightsError)
    {
        InsightsSection.Visibility = isFreePlan || isLoadingInsights || insightsError is not null || !string.IsNullOrWhiteSpace(report.AiInsights)
            ? Visibility.Visible : Visibility.Collapsed;
        // Reset all insight states
        InsightsLoading.Visibility = Visibility.Collapsed;
        InsightsPaidGate.Visibility = Visibility.Collapsed;
        InsightsPaidGateLabel.Visibility = Visibility.Collapsed;
        InsightsBullets.Visibility = Visibility.Collapsed;
        InsightsError.Visibility = Visibility.Collapsed;
        UpgradeButton.Visibility = Visibility.Collapsed;

        if (isFreePlan)
        {
            UpgradeButton.Visibility = Visibility.Visible;
            InsightsPaidGate.Visibility = Visibility.Visible;
            InsightsPaidGateLabel.Visibility = Visibility.Visible;
            return;
        }

        if (isLoadingInsights)
        {
            InsightsLoading.Visibility = Visibility.Visible;
            return;
        }

        if (insightsError is not null)
        {
            InsightsError.Visibility = Visibility.Visible;
            InsightsErrorText.Text = insightsError;
            return;
        }

        if (string.IsNullOrWhiteSpace(report.AiInsights))
            return;

        // Build bullet list
        InsightsBulletsPanel.Children.Clear();
        var bullets = report.AiInsights.Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        foreach (var raw in bullets)
        {
            var stripped = raw.StartsWith("•") ? raw[1..].TrimStart() : raw;
            var text = StripMarkdown(stripped);
            var row = new Grid { ColumnSpacing = 8 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

            // Bullet dot
            var bullet = new Ellipse
            {
                Width = 5, Height = 5,
                Fill = new SolidColorBrush(Color.FromArgb(153, 124, 58, 237)),
                VerticalAlignment = VerticalAlignment.Top,
                Margin = new Thickness(0, 5, 0, 0)
            };
            Grid.SetColumn(bullet, 0);
            row.Children.Add(bullet);

            var bulletText = new TextBlock
            {
                Text = text,
                FontSize = 12,
                FontFamily = new FontFamily("Segoe UI Variable Small"),
                Foreground = ReportBrush("TextPrimary"),
                TextWrapping = TextWrapping.Wrap,
                LineHeight = 18
            };
            Grid.SetColumn(bulletText, 1);
            row.Children.Add(bulletText);

            InsightsBulletsPanel.Children.Add(row);
        }

        InsightsBullets.Visibility = Visibility.Visible;
    }

    // ── Helpers ──────────────────────────────────────────────

    private static string StripMarkdown(string text)
    {
        text = Regex.Replace(text, @"(?m)^#{1,6} +", "");
        text = Regex.Replace(text, @"\*\*(.+?)\*\*", "$1");
        text = Regex.Replace(text, @"__(.+?)__", "$1");
        text = Regex.Replace(text, @"\*(.+?)\*", "$1");
        text = Regex.Replace(text, @"_(.+?)_", "$1");
        text = Regex.Replace(text, @"`(.+?)`", "$1");
        return text.Trim();
    }

    // ── Performance ──────────────────────────────────────────

    private void PopulatePerformance(MeetingReportModel report)
    {
        PerfLatency.Text = report.FormattedLatency;
        PerfAiResponses.Text = report.AiResponsesGenerated.ToString();
        PerfTokens.Text = report.FormattedTokens;
        PerfCost.Text = report.FormattedCost;

        // Color-coded latency badge (Fast / Good / Slow)
        if (report.AvgResponseLatencyMs > 0)
        {
            LatencyBadge.Visibility = Visibility.Visible;
            if (report.AvgResponseLatencyMs < 500)
            {
                LatencyBadgeText.Text = "Fast";
                LatencyBadge.Background = new SolidColorBrush(Color.FromArgb(38, 16, 185, 129));
                LatencyBadgeText.Foreground = new SolidColorBrush(Color.FromArgb(255, 16, 185, 129));
            }
            else if (report.AvgResponseLatencyMs < 1000)
            {
                LatencyBadgeText.Text = "Good";
                LatencyBadge.Background = new SolidColorBrush(Color.FromArgb(38, 246, 165, 13));
                LatencyBadgeText.Foreground = new SolidColorBrush(Color.FromArgb(255, 246, 165, 13));
            }
            else
            {
                LatencyBadgeText.Text = "Slow";
                LatencyBadge.Background = new SolidColorBrush(Color.FromArgb(38, 239, 68, 68));
                LatencyBadgeText.Foreground = new SolidColorBrush(Color.FromArgb(255, 239, 68, 68));
            }
        }
        else
        {
            LatencyBadge.Visibility = Visibility.Collapsed;
        }
    }

    // ── Button Handlers ──────────────────────────────────────

    private void CopyButton_Click(object sender, RoutedEventArgs e)
    {
        if (_report is null) return;
        var text = BuildPlainText(_report);
        var package = new DataPackage();
        package.SetText(text);
        Clipboard.SetContent(package);

        // Brief visual feedback: switch to checkmark
        CopyIcon.Glyph = "\uE73E"; // checkmark
        CopyIcon.Foreground = new SolidColorBrush(Color.FromArgb(255, 16, 185, 129));
        var timer = new Microsoft.UI.Xaml.DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            CopyIcon.Glyph = "\uE8C8"; // doc on doc
            CopyIcon.Foreground = ReportBrush("TextSecondary");
        };
        timer.Start();
    }

    private void DismissButton_Click(object sender, RoutedEventArgs e)
    {
        Dismissed?.Invoke(this, EventArgs.Empty);
    }

    private async void ExportPdfButton_Click(object sender, RoutedEventArgs e)
    {
        if (_report is null) return;

        ExportStatus.IsOpen = false;
        ExportPdfButton.IsEnabled = false;
        ExportPdfIcon.Glyph = "\uE895";
        try
        {
            var savePicker = new FileSavePicker();
            WinRT.Interop.InitializeWithWindow.Initialize(savePicker, WindowHandle);
            savePicker.SuggestedStartLocation = PickerLocationId.DocumentsLibrary;
            savePicker.FileTypeChoices.Add("PDF Document", [".pdf"]);
            var safeProfile = _report.ProfileName.Replace(" ", "-");
            var dateStr = _report.Date.ToString("yyyy-MM-dd");
            savePicker.SuggestedFileName = $"MeetingFlow-Report-{safeProfile}-{dateStr}";

            StorageFile? file = await savePicker.PickSaveFileAsync();
            if (file is null) return;

            var pdfBytes = ReportPdfBuilder.Build(_report);
            await FileIO.WriteBytesAsync(file, pdfBytes);

            ExportStatus.Severity = InfoBarSeverity.Success;
            ExportStatus.Message = $"Saved {file.Name}";
            ExportStatus.IsOpen = true;

            // Brief visual feedback: checkmark
            ExportPdfIcon.Glyph = "\uE73E";
            ExportPdfIcon.Foreground = new SolidColorBrush(Color.FromArgb(255, 16, 185, 129));
            var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2.5) };
            timer.Tick += (_, _) =>
            {
                timer.Stop();
                ExportPdfIcon.Glyph = "\uEDE1";
                ExportPdfIcon.Foreground = ReportBrush("TextSecondary");
            };
            timer.Start();
        }
        catch (Exception ex)
        {
            AppLogger.App.Error("PDF export failed", ex);
            ExportStatus.Severity = InfoBarSeverity.Error;
            ExportStatus.Message = "The PDF could not be exported. Please choose another location and try again.";
            ExportStatus.IsOpen = true;
            ExportPdfIcon.Glyph = "\uE7BA";
            ExportPdfIcon.Foreground = new SolidColorBrush(Color.FromArgb(255, 246, 165, 13));
        }
        finally
        {
            ExportPdfButton.IsEnabled = true;
        }
    }

    private void UpgradeButton_Click(object sender, RoutedEventArgs e)
    {
        EventBus.Shared.PublishSettingsOpenRequested("Subscription");
    }

    /// <summary>Raised when user clicks Dismiss. The parent should hide this panel.</summary>
    public event EventHandler? Dismissed;

    // ── Plain Text Export ─────────────────────────────────────

    private static string BuildPlainText(MeetingReportModel report)
    {
        var sb = new StringBuilder();
        sb.AppendLine("═══ Meeting Flow — Session Report ═══");
        sb.AppendLine();
        sb.AppendLine($"Date:     {report.Date:yyyy-MM-dd HH:mm}");
        sb.AppendLine($"Profile:  {report.ProfileName}");
        sb.AppendLine($"Duration: {report.FormattedDuration}");
        sb.AppendLine();
        sb.AppendLine("── Statistics ──");
        sb.AppendLine($"Questions:        {report.InterviewerQuestions}");
        sb.AppendLine($"Your Responses:   {report.CandidateResponses}");
        if (report.AvgCandidateWordCount > 0)
            sb.AppendLine($"Avg Words/Answer: ~{report.AvgCandidateWordCount}");
        sb.AppendLine($"AI Responses:     {report.AiResponsesGenerated}");
        sb.AppendLine($"Avg Confidence:   {report.FormattedConfidence}");
        sb.AppendLine($"Avg Response:     {report.FormattedLatency}");
        sb.AppendLine();

        if (report.CategoryBreakdown.Count > 0)
        {
            sb.AppendLine("── Question Breakdown ──");
            foreach (var (displayName, _, count) in report.SortedCategories)
                sb.AppendLine($"  {displayName}: {count}");
            sb.AppendLine();
        }

        if (!string.IsNullOrWhiteSpace(report.AiInsights))
        {
            sb.AppendLine("── AI Insights ──");
            sb.AppendLine(report.AiInsights);
            sb.AppendLine();
        }

        sb.AppendLine("── Performance ──");
        sb.AppendLine($"Tokens:     {report.FormattedTokens}");
        sb.AppendLine($"Est. Cost:  {report.FormattedCost}");

        return sb.ToString();
    }
}
