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
        if (_report?.SessionId != report.SessionId) { _showAllQuestions = false; _animatePending = true; ReportScroll.ChangeView(null, 0, null, true); }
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
        BodyPanel.HorizontalAlignment = HorizontalAlignment.Left;
        BodyPanel.Spacing = 14;
        if (ShowsNotes) BodyPanel.Children.Add(Surface(new MeetingNotesView(report, _isLoadingInsights, _insightsError)));
        BodyPanel.Children.Add(BuildHero(report));
        // Coaching is the part people act on; it leads the analysis instead of trailing the charts.
        if (!string.IsNullOrWhiteSpace(report.AiInsights))
            BodyPanel.Children.Add(BuildFeedback(report));
        if (report.QuestionsAsked.Count > 0) BodyPanel.Children.Add(BuildQuestions(report));
        bool delivery = report.IsInterviewReport && report.HasPaceAssessment;
        bool mix = report.IsInterviewReport && report.SortedCategories.Count > 1;
        if (delivery && mix)
        {
            // Side by side when there is room, stacked when the report is shown narrow.
            var row = new AdaptiveCardPanel { MinimumCardWidth = 280, MaximumColumns = 2, Spacing = 14 };
            row.Children.Add(BuildDelivery(report));
            row.Children.Add(BuildCategories(report));
            BodyPanel.Children.Add(row);
        }
        else if (delivery) BodyPanel.Children.Add(BuildDelivery(report));
        else if (mix) BodyPanel.Children.Add(BuildCategories(report));
        if (report.FillInCues.Count > 0) BodyPanel.Children.Add(BuildFillInCues(report));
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
    private TextBlock Text(string value, double size = 12, string ink = "TextPrimary", bool bold = false) => new()
    {
        Text = value, FontSize = size, Foreground = ReportBrush(ink), TextWrapping = TextWrapping.Wrap,
        FontWeight = bold ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal,
        IsTextSelectionEnabled = true
    };
    private Border Surface(UIElement content, bool accent = false) => new()
    {
        Child = content, Padding = new Thickness(14), CornerRadius = new CornerRadius(14), BorderThickness = new Thickness(1),
        BorderBrush = accent ? new SolidColorBrush(Color.FromArgb(64, 255, 85, 0)) : ReportBrush("ReportBorder"),
        Background = new SolidColorBrush(ActualTheme == ElementTheme.Light ? Color.FromArgb(220, 255, 255, 255) : Color.FromArgb(225, 11, 11, 16))
    };
    private StackPanel Section(string title, string? glyph = null, string? trailing = null)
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
            var tint = new SolidColorBrush(Color.FromArgb(255, 52, 211, 153));
            status.Children.Add(new AppIcon { Glyph = "check-circle", FontSize = 11, Foreground = tint });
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
            var pills = new FlowLayoutPanel { HorizontalSpacing = 6, VerticalSpacing = 6, HorizontalAlignment = HorizontalAlignment.Left };
            void AddPill(string title, Color color, string glyph)
            {
                var label = Text(title, 11, bold: true); label.Foreground = new SolidColorBrush(color);
                var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5 };
                row.Children.Add(new AppIcon { Glyph = glyph, FontSize = 11, Foreground = new SolidColorBrush(color), VerticalAlignment = VerticalAlignment.Center });
                row.Children.Add(label);
                pills.Children.Add(new Border { Child = row, Padding = new Thickness(8, 4, 8, 4), CornerRadius = new CornerRadius(12), Background = new SolidColorBrush(Color.FromArgb(28, color.R, color.G, color.B)) });
            }
            // The headline already says how many were answered.
            if (unanswered > 0 && answered > 0) AddPill($"{unanswered} without an answer", Color.FromArgb(255, 128, 128, 138), "ph:minus");
            if (assists > 0) AddPill($"{assists} AI assist{(assists == 1 ? "" : "s")}", SpeakerColor, "ph:sparkle");
            if (r.HasPaceAssessment) AddPill($"{r.PaceLabel} pace", Color.FromArgb(255, 52, 211, 153), "ph:clock");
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
            ringPanel.Children.Add(Text($"You {Math.Round(fraction * 100):0}% · {(r.IsInterviewReport ? "Speaker" : "Others")} {Math.Round((1 - fraction) * 100):0}%", 11, "TextSecondary"));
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
        var p = Section("Delivery", "ph:waveform", $"{r.PaceLabel} " + "\u00B7" + $" {r.CandidateWordsPerMinute} wpm");
        var gauge = new Grid { Height = 12 };
        gauge.Children.Add(new Border { Height = 6, CornerRadius = new CornerRadius(3), Background = ReportBrush("ReportBorder") });
        var zone = new Border { Height = 6, CornerRadius = new CornerRadius(3), Background = new SolidColorBrush(Color.FromArgb(65, 52, 211, 153)), HorizontalAlignment = HorizontalAlignment.Left };
        var dot = new Ellipse { Width = 10, Height = 10, Fill = new SolidColorBrush(YouColor), HorizontalAlignment = HorizontalAlignment.Left };
        gauge.Children.Add(zone); gauge.Children.Add(dot);
        gauge.SizeChanged += (_, e) => { zone.Width = e.NewSize.Width * .25; zone.Margin = new Thickness(e.NewSize.Width * .35, 0, 0, 0); dot.Margin = new Thickness(Math.Max(0, e.NewSize.Width * Math.Clamp(r.CandidateWordsPerMinute / 280.0, 0, 1) - 5), 0, 0, 0); };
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
        p.Children.Add(Text(r.PaceLabel == "Natural" ? "Comfortable conversational speed — easy to follow without sounding rushed." : r.PaceLabel == "Slow" ? "Lead with the point first, then the detail, to lift the pace naturally." : "A short pause after each key point helps listeners follow.", 12.5, "TextSecondary"));
        if (r.CandidateResponses > 1) p.Children.Add(Text($"{r.ShortestAnswerWords}–{r.LongestAnswerWords} words, shortest to longest answer", 12, "TextSecondary"));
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
        foreach (var line in (r.AiInsights ?? "").Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).Distinct())
            p.Children.Add(Text("•  " + StripMarkdown(line.TrimStart('•', ' ')), 13.5));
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
        title.Children.Add(new AppIcon { Glyph = "\uE90A", FontSize = 14, Foreground = ReportBrush("AccentOrange"), VerticalAlignment = VerticalAlignment.Center });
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
            string glyph = q.AnswerWordCount > 0 ? "\uE73E" : q.AiAnswerWordCount > 0 ? "\uE734" : "\uE738";
            var row = new Grid { ColumnSpacing = 12 };
            row.ColumnDefinitions.Add(new() { Width = new GridLength(22) });
            row.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
            var rail = new Grid();
            if (!last) rail.Children.Add(new Border { Width = 1, Margin = new Thickness(0, 22, 0, 0), Background = ReportBrush("ReportBorder") });
            var node = new Grid { Width = 22, Height = 22, VerticalAlignment = VerticalAlignment.Top };
            node.Children.Add(new Microsoft.UI.Xaml.Shapes.Ellipse { Fill = new SolidColorBrush(Color.FromArgb(41, color.R, color.G, color.B)), Stroke = new SolidColorBrush(Color.FromArgb(115, color.R, color.G, color.B)), StrokeThickness = .8 });
            node.Children.Add(new FontIcon { Glyph = glyph, FontSize = 9, Foreground = new SolidColorBrush(color) });
            rail.Children.Add(node); row.Children.Add(rail);
            var content = new StackPanel { Spacing = 6, Padding = new Thickness(0, 0, 0, last ? 0 : 16) };
            content.Children.Add(Text(q.Text, 13.5));
            var metadata = new FlowLayoutPanel { HorizontalSpacing = 8, VerticalSpacing = 4, Alignment = FlowAlignment.Left };
            var time = Text(q.TimeText, 11, "TextDimmed"); time.FontFamily = new FontFamily("Cascadia Mono"); metadata.Children.Add(time);
            if (r.IsInterviewReport)
            {
            metadata.Children.Add(new Border { CornerRadius = new CornerRadius(8), Padding = new Thickness(6, 2, 6, 2), Background = new SolidColorBrush(Color.FromArgb(15, 128, 128, 128)), Child = Text(q.Category, 11, "TextSecondary") });
            var status = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
            status.Children.Add(new FontIcon { Glyph = glyph, FontSize = 10, Foreground = new SolidColorBrush(color) });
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
        p.Children.Add(Text(string.Join("  ·  ", r.FillInCues), 13));
        return Surface(p);
    }

    private Border BuildCaptures(MeetingReportModel r)
    {
        var p = Section("Screen captures", "ph:camera");
        foreach (var capture in r.Captures)
        {
            p.Children.Add(Text(capture.CapturedAt.ToLocalTime().ToString("t"), 11, "TextSecondary"));
            p.Children.Add(Text(capture.ScreenContext, 13));
            if (!string.IsNullOrWhiteSpace(capture.SolutionApproach)) p.Children.Add(Text(capture.SolutionApproach, 12.5));
            if (!string.IsNullOrWhiteSpace(capture.SolutionCode)) { var code = Text(capture.SolutionCode, 11.5); code.FontFamily = new FontFamily("Cascadia Mono"); p.Children.Add(code); }
        }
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

    private static string BuildPlainText(MeetingReportModel report) => ReportTextFormatter.Build(report);
}
