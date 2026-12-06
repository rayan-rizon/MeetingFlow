using System;
using System.Linq;
using System.Collections.Generic;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;
using Windows.Storage.Pickers;
using Windows.UI;
using Windows.Foundation;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.Controls;

/// <summary>Evidence-first report shared by the overlay and saved history.</summary>
public sealed partial class MeetingReportPanel : UserControl
{
    private MeetingReportModel? _report;
    private bool _isFreePlan, _isLoadingInsights, _showAllQuestions, _animatePending;
    private string? _insightsError;
    public IntPtr WindowHandle { get; set; }
    public bool IsEmbedded { get; set; }
    /// <summary>Meetings shows notes in their own tab; the post-meeting overlay leads with them.</summary>
    public bool ShowsNotes { get; set; } = true;
    internal static int ResolveMetricColumnCount(double width) => AdaptiveCardPanel.ResolveColumnCount(width, 112, 8, 5);
    private static readonly Color YouColor = Color.FromArgb(255, 242, 80, 0);
    private static readonly Color SpeakerColor = Color.FromArgb(255, 91, 141, 239);

    public MeetingReportPanel()
    {
        InitializeComponent();
        Loaded += (_, _) => { EventBus.Shared.OnMeetingInsightsChanged += NotesChanged; AnimateSections(); };
        Unloaded += (_, _) => EventBus.Shared.OnMeetingInsightsChanged -= NotesChanged;
        ActualThemeChanged += (_, _) => { ApplyAdaptiveReportTheme(); if (_report is { } r) SetReport(r, _isFreePlan, _isLoadingInsights, _insightsError); };
        ApplyAdaptiveReportTheme();
        foreach (var button in new[] { CopyButton, ExportPdfButton, DismissButton })
            AnimationHelper.ApplyHoverScale(button, 1f, .92f);
    }

    public void SetReport(MeetingReportModel report, bool isFreePlan = false, bool isLoadingInsights = false, string? insightsError = null)
    {
        bool sameSession = _report?.SessionId == report.SessionId;
        bool insightsOnlyUpdate = sameSession
            && string.Equals(_report?.AiInsights, report.AiInsights, StringComparison.Ordinal)
            && _report?.TotalTurns == report.TotalTurns
            && _report?.Captures.Count == report.Captures.Count
            && _isFreePlan == isFreePlan
            && BodyPanel.Children.Count > 0;
        if (insightsOnlyUpdate)
        {
            _report = report;
            _isLoadingInsights = isLoadingInsights;
            _insightsError = insightsError;
            HeaderTitle.Text = report.Recap?.Title ?? "Meeting report";
            return;
        }

        if (!sameSession) { _showAllQuestions = false; _animatePending = true; ReportScroll.ChangeView(null, 0, null, true); }
        _report = report;
        _isFreePlan = isFreePlan; _isLoadingInsights = isLoadingInsights; _insightsError = insightsError;
        // Embedded in Meetings, the page header already carries the title, copy and export.
        Header.Visibility = IsEmbedded ? Visibility.Collapsed : Visibility.Visible;
        HeaderDivider.Visibility = Header.Visibility;
        HeaderTitle.Text = report.Recap?.Title ?? "Meeting report";
        ReportMetaText.Text = $"{report.Date:g} · {report.ProfileName}";
        // The overlay window already provides the glass surface and outer border (macOS MeetingReportView).
        ReportFrame.Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
        ReportFrame.BorderThickness = new Thickness(0);
        BodyPanel.Children.Clear();
        BodyPanel.Margin = IsEmbedded ? new Thickness(24, 20, 24, 28) : new Thickness(20, 12, 20, 28);
        BodyPanel.MaxWidth = IsEmbedded ? 760 : double.PositiveInfinity;
        BodyPanel.HorizontalAlignment = IsEmbedded ? HorizontalAlignment.Left : HorizontalAlignment.Stretch;
        BodyPanel.Spacing = 14;
        if (ShowsNotes) BodyPanel.Children.Add(Surface(new MeetingNotesView(report, _isLoadingInsights, _insightsError)));
        BodyPanel.Children.Add(BuildHero(report));
        // Coaching is the part people act on; it leads the analysis instead of trailing the charts.
        if (!string.IsNullOrWhiteSpace(report.AiInsights))
            BodyPanel.Children.Add(BuildFeedback(report));
        if (report.QuestionsAsked.Count > 0) BodyPanel.Children.Add(BuildQuestions(report));
        if (report.FillInCues.Count > 0) BodyPanel.Children.Add(BuildFillInCues(report));
        bool delivery = report.IsInterviewReport && report.HasPaceAssessment;
        bool mix = report.IsInterviewReport && report.SortedCategories.Count > 1;
        if (delivery && mix)
        {
            // Side by side when there is room, stacked when the report is shown narrow.
            // macOS analysisRow: side by side only when Delivery gets 300 (Mix 260); at the 640 overlay they stack.
            var row = new AdaptiveCardPanel { MinimumCardWidth = 300, MaximumColumns = 2, Spacing = 14 };
            row.Children.Add(BuildDelivery(report));
            row.Children.Add(BuildCategories(report));
            BodyPanel.Children.Add(row);
        }
        else if (delivery) BodyPanel.Children.Add(BuildDelivery(report));
        else if (mix) BodyPanel.Children.Add(BuildCategories(report));
        if (report.Captures.Count > 0) BodyPanel.Children.Add(BuildCaptures(report));
        if (IsLoaded) AnimateSections();
    }

    private void AnimateSections()
    {
        if (!_animatePending || !IsLoaded) return;
        _animatePending = false;
        int step = 0;
        foreach (var section in BodyPanel.Children)
            AnimationHelper.Reveal(section, TimeSpan.FromMilliseconds(500), step++ * 50, 10);
    }

    private void ApplyAdaptiveReportTheme()
    {
        bool light = ActualTheme == ElementTheme.Light;
        SetResourceBrush("ReportCardBg", light ? Color.FromArgb(244, 247, 247, 249) : Color.FromArgb(225, 31, 31, 34));
        SetResourceBrush("ReportBorder", light ? Color.FromArgb(22, 0, 0, 0) : Color.FromArgb(31, 255, 255, 255));
        SetResourceBrush("TextPrimary", light ? Color.FromArgb(255, 25, 25, 28) : Color.FromArgb(245, 245, 245, 247));
        SetResourceBrush("TextSecondary", light ? Color.FromArgb(255, 87, 87, 94) : Color.FromArgb(179, 255, 255, 255));
        SetResourceBrush("TextDimmed", light ? Color.FromArgb(255, 105, 105, 112) : Color.FromArgb(128, 255, 255, 255));
    }
    private void SetResourceBrush(string key, Color color) { if (Resources[key] is SolidColorBrush brush) brush.Color = color; }
    private SolidColorBrush ReportBrush(string key) => (SolidColorBrush)Resources[key];
    private FontFamily? Rounded => Application.Current.Resources.TryGetValue("RoundedFont", out var font) ? font as FontFamily : null;
    private TextBlock Text(string value, double size = 12, string ink = "TextPrimary", bool bold = false)
    {
        var block = new TextBlock
        {
            Text = value, FontSize = size, Foreground = ReportBrush(ink), TextWrapping = TextWrapping.Wrap,
            FontWeight = bold ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal,
            IsTextSelectionEnabled = true
        };
        if (Rounded is { } font) block.FontFamily = font;
        return block;
    }
    private Border Surface(UIElement content, bool accent = false)
    {
        bool light = ActualTheme == ElementTheme.Light;
        var baseColor = light ? Color.FromArgb(220, 255, 255, 255) : Color.FromArgb(225, 11, 11, 16);
        UIElement body = content;
        if (accent)
        {
            var host = new Grid();
            host.Children.Add(new Border
            {
                CornerRadius = new CornerRadius(14),
                Margin = new Thickness(-14),
                IsHitTestVisible = false,
                Background = new LinearGradientBrush
                {
                    StartPoint = new Point(0, 0),
                    EndPoint = new Point(0.65, 0.75),
                    GradientStops =
                    {
                        new GradientStop { Color = Color.FromArgb((byte)(light ? 20 : 34), 255, 85, 0), Offset = 0 },
                        new GradientStop { Color = Color.FromArgb(0, 255, 85, 0), Offset = 1 },
                    }
                }
            });
            host.Children.Add(content);
            body = host;
        }
        return new Border
        {
            Child = body, Padding = new Thickness(14), CornerRadius = new CornerRadius(14), BorderThickness = new Thickness(1),
            BorderBrush = accent ? new SolidColorBrush(Color.FromArgb(64, 255, 85, 0)) : ReportBrush("ReportBorder"),
            Background = new SolidColorBrush(baseColor)
        };
    }
    private StackPanel Section(string title, string? glyph = null, string? trailing = null, bool trailingIsIdeal = true)
    {
        var p = new StackPanel { Spacing = 12 };
        if (glyph is null) { p.Children.Add(Text(title, 15, "TextPrimary", true)); return p; }
        // macOS card headers: an orange symbol before the title, and an optional status on the right.
        var heading = new Grid { ColumnSpacing = 8 };
        heading.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        heading.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        heading.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        heading.Children.Add(new AppIcon { Glyph = glyph, FontSize = 14, Foreground = ReportBrush("AccentOrange"), VerticalAlignment = VerticalAlignment.Center });
        var label = Text(title, 15, "TextPrimary", true); Grid.SetColumn(label, 1); heading.Children.Add(label);
        if (trailing is not null)
        {
            var status = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5, VerticalAlignment = VerticalAlignment.Center };
            var tint = new SolidColorBrush(trailingIsIdeal ? Color.FromArgb(255, 52, 211, 153) : YouColor);
            status.Children.Add(new AppIcon { Glyph = trailingIsIdeal ? "ph:check-circle" : "ph:warning-circle", FontSize = 11, Foreground = tint });
            var text = Text(trailing, 11.5, bold: true); text.Foreground = tint; status.Children.Add(text);
            Grid.SetColumn(status, 2); heading.Children.Add(status);
        }
        p.Children.Add(heading);
        return p;
    }

    private Border BuildHero(MeetingReportModel r)
    {
        var grid = new Grid { ColumnSpacing = 16 };
        grid.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var content = new StackPanel { Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        content.Children.Add(Text(r.IsInterviewReport ? "HOW IT WENT" : "AT A GLANCE", 10.5, "AccentOrange", true));
        content.Children.Add(Text(r.OverviewTitle, 22, bold: true));
        content.Children.Add(Text(r.OverviewSubtitle, 13, "TextSecondary"));
        if (r.IsInterviewReport && r.QuestionsAsked.Count > 0)
        {
            int answered = r.AnsweredQuestionCount;
            int assists = r.QuestionsAsked.Count(q => q.AiAnswerWordCount > 0);
            int unanswered = r.QuestionsAsked.Count - answered - assists;
            var pills = new FlowLayoutPanel { HorizontalSpacing = 6, VerticalSpacing = 6, Alignment = FlowAlignment.Left, HorizontalAlignment = HorizontalAlignment.Left };
            void AddPill(string title, Color color, string glyph)
            {
                var label = Text(title, 11, bold: true); label.Foreground = new SolidColorBrush(color);
                var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5 };
                row.Children.Add(new AppIcon { Glyph = glyph, FontSize = 11, Foreground = new SolidColorBrush(color), VerticalAlignment = VerticalAlignment.Center });
                row.Children.Add(label);
                pills.Children.Add(new Border
                {
                    Child = row,
                    Padding = new Thickness(8, 4, 8, 4),
                    CornerRadius = new CornerRadius(12),
                    BorderThickness = new Thickness(1),
                    BorderBrush = new SolidColorBrush(Color.FromArgb(56, color.R, color.G, color.B)),
                    Background = new SolidColorBrush(Color.FromArgb(28, color.R, color.G, color.B))
                });
            }
            // The headline already says how many were answered.
            if (unanswered > 0 && answered > 0) AddPill($"{unanswered} without an answer", Color.FromArgb(255, 128, 128, 138), "ph:minus");
            if (assists > 0) AddPill($"{assists} AI assist{(assists == 1 ? "" : "s")}", SpeakerColor, "ph:sparkle");
            if (r.HasPaceAssessment)
            {
                var paceColor = r.PaceLabel == "Natural" ? Color.FromArgb(255, 52, 211, 153) : YouColor;
                AddPill($"{r.PaceLabel} pace", paceColor, "ph:clock");
            }
            if (pills.Children.Count > 0) content.Children.Add(pills);
        }
        grid.Children.Add(content);
        if (r.TotalMeasuredWords > 0)
        {
            var ringPanel = new StackPanel { Spacing = 8, HorizontalAlignment = HorizontalAlignment.Center };
            var ring = new Grid { Width = 92, Height = 92 };
            var canvas = new Canvas { Width = 92, Height = 92 };
            double fraction = r.CandidateTalkFraction;
            AddArc(canvas, fraction <= 0 ? SpeakerColor : YouColor, 0, fraction >= 1 || fraction <= 0 ? 1 : fraction);
            if (fraction > 0 && fraction < 1) AddArc(canvas, SpeakerColor, fraction, 1 - fraction);
            ring.Children.Add(canvas);
            var value = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Spacing = 2 };
            value.Children.Add(Text($"{Math.Round(fraction * 100):0}%", 21, bold: true));
            value.Children.Add(Text("you spoke", 10.5, "TextSecondary"));
            ring.Children.Add(value); ringPanel.Children.Add(ring);
            var legend = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, HorizontalAlignment = HorizontalAlignment.Center };
            void AddLegendItem(Color dotColor, string text)
            {
                var item = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5, VerticalAlignment = VerticalAlignment.Center };
                item.Children.Add(new Ellipse { Width = 7, Height = 7, Fill = new SolidColorBrush(dotColor), VerticalAlignment = VerticalAlignment.Center });
                item.Children.Add(Text(text, 11, "TextSecondary"));
                legend.Children.Add(item);
            }
            AddLegendItem(YouColor, $"You {Math.Round(fraction * 100):0}%");
            AddLegendItem(SpeakerColor, $"{(r.IsInterviewReport ? "Speaker" : "Others")} {Math.Round((1 - fraction) * 100):0}%");
            ringPanel.Children.Add(legend);
            Grid.SetColumn(ringPanel, 1); grid.Children.Add(ringPanel);
        }
        // Figures sit inside the summary card: a card per number repeated its border five times.
        var hero = new StackPanel { Spacing = 16 };
        hero.Children.Add(grid);
        hero.Children.Add(new Border { Height = 1, Background = ReportBrush("ReportBorder") });
        hero.Children.Add(BuildStats(r));
        return Surface(hero, true);
    }

    private static void AddArc(Canvas canvas, Color color, double start, double fraction)
    {
        if (fraction >= 1) { canvas.Children.Add(new Ellipse { Width = 82, Height = 82, Margin = new Thickness(5), Stroke = new SolidColorBrush(color), StrokeThickness = 10 }); return; }
        double gap = Math.Min(.006, fraction / 4);
        Point PointAt(double turn) => new(46 + 41 * Math.Cos(turn * Math.PI * 2 - Math.PI / 2), 46 + 41 * Math.Sin(turn * Math.PI * 2 - Math.PI / 2));
        var figure = new PathFigure { StartPoint = PointAt(start + gap) };
        figure.Segments.Add(new ArcSegment { Point = PointAt(start + fraction - gap), Size = new Size(41, 41), IsLargeArc = fraction - gap * 2 > .5, SweepDirection = SweepDirection.Clockwise });
        var geometry = new PathGeometry(); geometry.Figures.Add(figure);
        canvas.Children.Add(new Microsoft.UI.Xaml.Shapes.Path { Data = geometry, Stroke = new SolidColorBrush(color), StrokeThickness = 10 });
    }

    private AdaptiveCardPanel BuildStats(MeetingReportModel r)
    {
        var panel = new AdaptiveCardPanel { MinimumCardWidth = 104, MaximumColumns = 5, Spacing = 10 };
        void Add(string label, string value, string glyph) {
            var p = new StackPanel { Spacing = 4 };
            p.Children.Add(Text(value, 20, bold: true));
            var caption = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5 };
            caption.Children.Add(new AppIcon { Glyph = glyph, FontSize = 11, Foreground = ReportBrush("TextSecondary"), VerticalAlignment = VerticalAlignment.Center });
            caption.Children.Add(Text(label, 11.5, "TextSecondary"));
            p.Children.Add(caption);
            panel.Children.Add(p);
        }
        Add("Duration", r.FormattedDuration, "ph:clock");
        if (r.InterviewerQuestions > 0) Add(r.IsInterviewReport ? "Questions" : "Speaker turns", r.InterviewerQuestions.ToString(), "ph:chat-circle-dots");
        if (r.CandidateResponses > 0) Add(r.IsInterviewReport ? "Your answers" : "Your turns", r.CandidateResponses.ToString(), "ph:user-circle");
        if (r.IsInterviewReport && r.HasPaceAssessment) Add("Words / min", r.CandidateWordsPerMinute.ToString(), "ph:lightning");
        if (r.IsInterviewReport && r.AvgCandidateWordCount > 0) Add("Words / answer", r.AvgCandidateWordCount.ToString(), "ph:list-bullets");
        return panel;
    }

    private Border BuildDelivery(MeetingReportModel r)
    {
        bool isIdeal = r.PaceLabel == "Natural";
        var p = Section("Delivery", "ph:waveform", $"{r.PaceLabel} " + "\u00B7" + $" {r.CandidateWordsPerMinute} wpm", trailingIsIdeal: isIdeal);
        var gauge = new Grid { Height = 14 };
        gauge.Children.Add(new Border { Height = 8, CornerRadius = new CornerRadius(4), Background = ReportBrush("ReportBorder") });
        var zone = new Border { Height = 8, CornerRadius = new CornerRadius(4), Background = new SolidColorBrush(Color.FromArgb(72, 52, 211, 153)), HorizontalAlignment = HorizontalAlignment.Left };
        var dotBg = ActualTheme == ElementTheme.Light ? Color.FromArgb(255, 255, 255, 255) : Color.FromArgb(255, 11, 11, 16);
        var dot = new Ellipse { Width = 14, Height = 14, Fill = new SolidColorBrush(YouColor), Stroke = new SolidColorBrush(dotBg), StrokeThickness = 2, HorizontalAlignment = HorizontalAlignment.Left };
        gauge.Children.Add(zone); gauge.Children.Add(dot);
        // macOS PaceGauge: 60–220 wpm track with the natural 110–170 wpm band (31.25%..68.75%).
        const double lower = 60.0, upper = 220.0, idealLow = 110.0, idealHigh = 170.0;
        gauge.SizeChanged += (_, e) =>
        {
            double w = e.NewSize.Width;
            double bandLeft = (idealLow - lower) / (upper - lower);
            double bandWidth = (idealHigh - idealLow) / (upper - lower);
            zone.Width = w * bandWidth;
            zone.Margin = new Thickness(w * bandLeft, 0, 0, 0);
            double fraction = Math.Clamp((r.CandidateWordsPerMinute - lower) / (upper - lower), 0, 1);
            double x = Math.Clamp(w * fraction - 7, 0, Math.Max(0, w - 14));
            dot.Margin = new Thickness(x, 0, 0, 0);
        };
        p.Children.Add(gauge); {
            // macOS: Slow at the left edge, the natural band label centred, Rushed at the right edge.
            var scale = new Grid();
            scale.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
            scale.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
            scale.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
            var slow = Text("Slow", 10.5, "TextSecondary");
            var natural = Text("Natural \u00B7 110\u2013170", 10.5, "TextSecondary"); natural.HorizontalAlignment = HorizontalAlignment.Center; Grid.SetColumn(natural, 1);
            var rushed = Text("Rushed", 10.5, "TextSecondary"); rushed.HorizontalAlignment = HorizontalAlignment.Right; Grid.SetColumn(rushed, 2);
            scale.Children.Add(slow); scale.Children.Add(natural); scale.Children.Add(rushed);
            p.Children.Add(scale);
        }
        p.Children.Add(Text(isIdeal
            ? "Comfortable conversational speed — easy to follow without sounding rushed."
            : r.CandidateWordsPerMinute < 110
                ? "A little slow. Leading with the point first, then the detail, usually lifts the pace naturally."
                : "Faster than most listeners follow comfortably. A short pause after each key point helps.", 12.5, "TextSecondary"));
        if (r.CandidateResponses > 1 && r.LongestAnswerWords > 0)
        {
            // macOS: the range in semibold primary, the explanation secondary.
            var range = Text("", 12, "TextSecondary");
            range.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run
            {
                Text = $"{r.ShortestAnswerWords}–{r.LongestAnswerWords}",
                FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                Foreground = ReportBrush("TextPrimary"),
            });
            range.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run { Text = " words, shortest to longest answer" });
            p.Children.Add(range);
        }
        return Surface(p);
    }

    private Border BuildCategories(MeetingReportModel r)
    {
        var p = Section("Question mix", "ph:list-bullets");
        foreach (var (name, _, count) in r.SortedCategories)
        {
            var row = new Grid { ColumnSpacing = 10 };
            row.ColumnDefinitions.Add(new() { Width = new GridLength(108) }); row.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) }); row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            row.Children.Add(Text(name, 12, "TextSecondary"));
            var track = new Grid { Height = 8, VerticalAlignment = VerticalAlignment.Center };
            track.Children.Add(new Border { CornerRadius = new CornerRadius(4), Background = ReportBrush("ReportBorder") });
            var fill = new Border { CornerRadius = new CornerRadius(4), Background = new SolidColorBrush(YouColor), HorizontalAlignment = HorizontalAlignment.Left };
            track.Children.Add(fill); track.SizeChanged += (_, e) => fill.Width = Math.Min(e.NewSize.Width, Math.Max(8, e.NewSize.Width * r.CategoryFraction(count)));
            Grid.SetColumn(track, 1); row.Children.Add(track);
            var number = Text(count.ToString(), 12, "TextSecondary", true); Grid.SetColumn(number, 2); row.Children.Add(number); p.Children.Add(row);
        }
        return Surface(p);
    }

    private void NotesChanged(MeetingInsightsUpdate update) {
        // MeetingNotesView redraws itself; rebuilding the whole report here reset the scroll.
        if (_report?.SessionId != update.Report.SessionId) return;
        _report.Recap = update.Report.Recap;
        _isLoadingInsights = update.IsLoading; _insightsError = update.Error;
        HeaderTitle.Text = _report.Recap?.Title ?? "Meeting report";
    }

    private Border BuildFeedback(MeetingReportModel r)
    {
        var p = Section("Coaching for next time", "ph:sparkle");
        var bullets = (r.AiInsights ?? "")
            .Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .Select(line => StripMarkdown(line.TrimStart('•', ' ')))
            .Where(line => !string.IsNullOrWhiteSpace(line))
            .Distinct()
            .ToArray();
        for (int i = 0; i < bullets.Length; i++)
        {
            var row = new Grid { ColumnSpacing = 10 };
            row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
            var numText = Text((i + 1).ToString(), 11, "AccentOrange", bold: true);
            numText.HorizontalAlignment = HorizontalAlignment.Center;
            numText.VerticalAlignment = VerticalAlignment.Center;
            var badge = new Border
            {
                Width = 22, Height = 22, CornerRadius = new CornerRadius(11),
                Background = new SolidColorBrush(Color.FromArgb(36, 255, 85, 0)),
                VerticalAlignment = VerticalAlignment.Top,
                Child = numText
            };
            row.Children.Add(badge);
            var body = Text(bullets[i], 13.5);
            Grid.SetColumn(body, 1);
            row.Children.Add(body);
            p.Children.Add(row);
        }
        return Surface(p, true);
    }

    private Border BuildQuestions(MeetingReportModel r)
    {
        var p = new StackPanel { Spacing = 12 };
        var heading = new Grid { ColumnSpacing = 7 };
        heading.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        heading.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        heading.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        heading.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var title = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        title.Children.Add(new AppIcon { Glyph = "ph:chat-text", FontSize = 14, Foreground = ReportBrush("AccentOrange"), VerticalAlignment = VerticalAlignment.Center });
        title.Children.Add(Text(r.IsInterviewReport ? "Questions" : "Captured discussion", 15, bold: true));
        heading.Children.Add(title);
        var count = Text(r.QuestionsAsked.Count.ToString(), 12, "TextSecondary");
        count.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(count, 1); heading.Children.Add(count); p.Children.Add(heading);
        bool collapse = r.QuestionsAsked.Count > 6;
        if (collapse)
        {
            var toggle = new Button { Content = _showAllQuestions ? "Show less" : $"Show all {r.QuestionsAsked.Count}", FontSize = 12, Padding = new Thickness(8, 4, 8, 4), CornerRadius = new CornerRadius(12) };
            toggle.Click += (_, _) => { double offset = ReportScroll.VerticalOffset; _showAllQuestions = !_showAllQuestions; SetReport(r, _isFreePlan, _isLoadingInsights, _insightsError); ReportScroll.ChangeView(null, offset, null, true); };
            Grid.SetColumn(toggle, 3); heading.Children.Add(toggle);
        }
        var questions = r.QuestionsAsked.Take(collapse && !_showAllQuestions ? 5 : r.QuestionsAsked.Count).ToArray();
        var timeline = new StackPanel { Spacing = 0 };
        for (int i = 0; i < questions.Length; i++)
        {
            var q = questions[i];
            bool last = i == questions.Length - 1;
            var color = q.AnswerWordCount > 0 ? Color.FromArgb(255, 52, 211, 153)
                : q.AiAnswerWordCount > 0 ? Color.FromArgb(255, 125, 211, 252) : Color.FromArgb(255, 128, 128, 138);
            string glyph = q.AnswerWordCount > 0 ? "ph:check" : q.AiAnswerWordCount > 0 ? "ph:sparkle" : "ph:minus";
            var row = new Grid { ColumnSpacing = 12 };
            row.ColumnDefinitions.Add(new() { Width = new GridLength(22) });
            row.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
            var rail = new Grid();
            if (!last) rail.Children.Add(new Border { Width = 1, Margin = new Thickness(0, 22, 0, 0), Background = ReportBrush("ReportBorder") });
            var node = new Grid { Width = 22, Height = 22, VerticalAlignment = VerticalAlignment.Top };
            node.Children.Add(new Microsoft.UI.Xaml.Shapes.Ellipse { Fill = new SolidColorBrush(Color.FromArgb(41, color.R, color.G, color.B)), Stroke = new SolidColorBrush(Color.FromArgb(115, color.R, color.G, color.B)), StrokeThickness = .8 });
            node.Children.Add(new AppIcon { Glyph = glyph, FontSize = 9, Foreground = new SolidColorBrush(color), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center });
            rail.Children.Add(node); row.Children.Add(rail);
            var content = new StackPanel { Spacing = 6, Padding = new Thickness(0, 0, 0, last ? 0 : 16) };
            content.Children.Add(Text(q.Text, 13.5));
            var metadata = new FlowLayoutPanel { HorizontalSpacing = 8, VerticalSpacing = 4, Alignment = FlowAlignment.Left };
            var time = Text(q.TimeText, 11, "TextDimmed"); metadata.Children.Add(time); // macOS: the UI font with even-width digits, not a code font
            if (r.IsInterviewReport)
            {
            metadata.Children.Add(new Border { CornerRadius = new CornerRadius(8), Padding = new Thickness(6, 2, 6, 2), Background = new SolidColorBrush(Color.FromArgb(15, 128, 128, 128)), Child = Text(q.Category, 11, "TextSecondary") });
            var status = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
            status.Children.Add(new AppIcon { Glyph = glyph, FontSize = 10, Foreground = new SolidColorBrush(color), VerticalAlignment = VerticalAlignment.Center });
            status.Children.Add(Text(q.Status, 11, "TextSecondary")); metadata.Children.Add(status);
            }
            content.Children.Add(metadata); Grid.SetColumn(content, 1); row.Children.Add(content); timeline.Children.Add(row);
        }
        p.Children.Add(timeline);
        return Surface(p);
    }

    /// <summary>The blanks the answers left. Filling Quick facts once lets the next meeting say them (macOS parity).</summary>
    private Border BuildFillInCues(MeetingReportModel r)
    {
        var p = Section("Fill in for next time", "ph:identification-card");
        p.Children.Add(Text("Answers left these blank. Add them under Settings › Quick facts and future answers will use them.", 12.5, "TextSecondary"));
        var pills = new FlowLayoutPanel { HorizontalSpacing = 6, VerticalSpacing = 6, Alignment = FlowAlignment.Left, HorizontalAlignment = HorizontalAlignment.Left };
        foreach (var cue in r.FillInCues)
        {
            pills.Children.Add(new Border
            {
                Padding = new Thickness(10, 4, 10, 4),
                CornerRadius = new CornerRadius(12),
                Background = new SolidColorBrush(Color.FromArgb(36, 255, 85, 0)),
                Child = Text(cue, 12, bold: true)
            });
        }
        p.Children.Add(pills);
        return Surface(p);
    }

    private Border BuildCaptures(MeetingReportModel r)
    {
        bool light = ActualTheme == ElementTheme.Light;
        var p = new StackPanel { Spacing = 12 };
        var heading = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 7 };
        heading.Children.Add(new AppIcon { Glyph = "camera-viewfinder", FontSize = 14, Foreground = ReportBrush("AccentOrange"), VerticalAlignment = VerticalAlignment.Center });
        heading.Children.Add(Text("Screen captures", 15, bold: true));
        var count = Text(r.Captures.Count.ToString(), 12, "TextSecondary", bold: true);
        count.VerticalAlignment = VerticalAlignment.Center;
        heading.Children.Add(count);
        p.Children.Add(heading);

        var list = new StackPanel { Spacing = 12 };
        foreach (var capture in r.Captures)
        {
            var card = new StackPanel { Spacing = 9 };
            var top = new Grid { ColumnSpacing = 6 };
            top.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
            top.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            var pills = new FlowLayoutPanel { HorizontalSpacing = 6, VerticalSpacing = 4, Alignment = FlowAlignment.Left };
            void AddCapturePill(string label, Color color, string glyph)
            {
                var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5 };
                row.Children.Add(new AppIcon { Glyph = glyph, FontSize = 10.5, Foreground = new SolidColorBrush(color), VerticalAlignment = VerticalAlignment.Center });
                var txt = Text(label, 11, bold: true); txt.Foreground = new SolidColorBrush(color);
                row.Children.Add(txt);
                pills.Children.Add(new Border
                {
                    Padding = new Thickness(8, 3.5, 8, 3.5),
                    CornerRadius = new CornerRadius(12),
                    BorderThickness = new Thickness(1),
                    BorderBrush = new SolidColorBrush(Color.FromArgb(56, color.R, color.G, color.B)),
                    Background = new SolidColorBrush(Color.FromArgb(28, color.R, color.G, color.B)),
                    Child = row
                });
            }
            if (!string.IsNullOrWhiteSpace(capture.ProblemType))
                AddCapturePill(capture.ProblemType, SpeakerColor, "ph:browsers");
            if (!string.IsNullOrWhiteSpace(capture.Language))
            {
                var lang = char.ToUpperInvariant(capture.Language[0]) + capture.Language[1..];
                AddCapturePill(lang, YouColor, "ph:code");
            }
            top.Children.Add(pills);
            var time = Text(capture.CapturedAt.ToLocalTime().ToString("t"), 11, "TextSecondary");
            time.FontFamily = new FontFamily("Cascadia Mono, Consolas");
            time.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(time, 1);
            top.Children.Add(time);
            card.Children.Add(top);

            var problem = !string.IsNullOrWhiteSpace(capture.ProblemText) ? capture.ProblemText : capture.ScreenContext;
            if (!string.IsNullOrWhiteSpace(problem))
                card.Children.Add(Text(problem, 13));

            if (!string.IsNullOrWhiteSpace(capture.SolutionApproach))
            {
                var approach = new StackPanel { Spacing = 4 };
                approach.Children.Add(Text("Approach", 11, "TextSecondary", bold: true));
                approach.Children.Add(Text(capture.SolutionApproach, 12.5, "TextSecondary"));
                card.Children.Add(approach);
            }

            if (!string.IsNullOrWhiteSpace(capture.SolutionCode))
            {
                var code = Text(capture.SolutionCode, 11.5);
                code.FontFamily = new FontFamily("Cascadia Mono, Consolas");
                card.Children.Add(new Border
                {
                    Padding = new Thickness(10),
                    CornerRadius = new CornerRadius(8),
                    Background = new SolidColorBrush(light ? Color.FromArgb(15, 0, 0, 0) : Color.FromArgb(61, 0, 0, 0)),
                    Child = code
                });
            }
            else if (capture.ContainsCode)
            {
                card.Children.Add(Text("No solution was generated for this capture.", 12, "TextSecondary"));
            }

            list.Children.Add(new Border
            {
                Padding = new Thickness(12),
                CornerRadius = new CornerRadius(10),
                BorderThickness = new Thickness(1),
                BorderBrush = ReportBrush("ReportBorder"),
                Background = new SolidColorBrush(light ? Color.FromArgb(6, 0, 0, 0) : Color.FromArgb(9, 255, 255, 255)),
                Child = card
            });
        }
        p.Children.Add(list);
        return Surface(p);
    }
    private static string StripMarkdown(string text) => Regex.Replace(text, @"\*\*|__|`", "").Trim();

    private void CopyButton_Click(object sender, RoutedEventArgs e)
    {
        if (_report is null) return;
        var text = BuildPlainText(_report);
        var package = new DataPackage();
        package.SetText(text);
        Clipboard.SetContent(package);

        // Brief visual feedback: switch to checkmark
        CopyIcon.Glyph = "ph:check";
        CopyIcon.Foreground = new SolidColorBrush(Color.FromArgb(255, 16, 185, 129));
        var timer = new Microsoft.UI.Xaml.DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            CopyIcon.Glyph = "ph:copy";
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
        ExportPdfIcon.Glyph = "ph:clock";
        try
        {
            var savePicker = new FileSavePicker();
            WinRT.Interop.InitializeWithWindow.Initialize(savePicker, WindowHandle);
            savePicker.SuggestedStartLocation = PickerLocationId.DocumentsLibrary;
            savePicker.FileTypeChoices.Add("PDF Document", [".pdf"]);
            savePicker.SuggestedFileName = ReportPdfBuilder.SuggestedFileName(_report);

            StorageFile? file = await savePicker.PickSaveFileAsync();
            if (file is null)
            {
                ExportPdfIcon.Glyph = "ph:export";
                return;
            }

            var pdfBytes = ReportPdfBuilder.Build(_report);
            await FileIO.WriteBytesAsync(file, pdfBytes);

            ExportStatus.Severity = InfoBarSeverity.Success;
            ExportStatus.Message = $"Saved {file.Name}";
            ExportStatus.IsOpen = true;

            // Brief visual feedback: checkmark
            ExportPdfIcon.Glyph = "ph:check";
            ExportPdfIcon.Foreground = new SolidColorBrush(Color.FromArgb(255, 16, 185, 129));
            var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2.5) };
            timer.Tick += (_, _) =>
            {
                timer.Stop();
                ExportPdfIcon.Glyph = "ph:export";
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
            ExportPdfIcon.Glyph = "ph:warning";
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

    private static string BuildPlainText(MeetingReportModel report) => ReportTextFormatter.Build(report);
}
