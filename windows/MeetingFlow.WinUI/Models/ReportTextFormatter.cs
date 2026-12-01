using System.Collections.Generic;
using System.Linq;
namespace MeetingFlow.WinUI.Models;

internal enum ReportLineKind { Title, Metadata, Heading, Question, Body, Code, Space }
internal sealed record ReportTextLine(string Text, ReportLineKind Kind = ReportLineKind.Body);

/// <summary>Shared measured evidence with presentation roles for text/PDF.</summary>
internal static class ReportTextFormatter
{
    internal static string Build(MeetingReportModel report) => string.Join("\n", Lines(report).Select(line => line.Text)) + "\n";

    internal static IReadOnlyList<ReportTextLine> Lines(MeetingReportModel report)
    {
        var lines = new List<ReportTextLine>();
        void Add(string? text, ReportLineKind kind = ReportLineKind.Body)
        {
            foreach (string line in (text ?? "").Split('\n')) lines.Add(new(line.TrimEnd(), string.IsNullOrWhiteSpace(line) ? ReportLineKind.Space : kind));
        }
        void Section(string title) { Add(""); Add(title, ReportLineKind.Heading); }
        Add("Meeting Flow — Session report", ReportLineKind.Title);
        Add($"{report.Date:g} · {report.ProfileName}", ReportLineKind.Metadata);
        if (report.Recap is { } recap) { Section("Meeting recap · Review before sharing"); Add(recap.PlainText); }
        Section("Session wrap-up");
        Add(report.OverviewTitle, ReportLineKind.Question);
        Add($"Duration: {report.FormattedDuration}");
        if (report.InterviewerQuestions > 0) Add($"{(report.IsInterviewReport ? "Questions" : "Speaker turns")}: {report.InterviewerQuestions}");
        if (report.CandidateResponses > 0) Add($"{(report.IsInterviewReport ? "Recorded answers" : "Your turns")}: {report.CandidateResponses}");
        if (report.TotalMeasuredWords > 0) Add($"Captured word share: You {report.CandidateTalkFraction:P0}; Speaker {1 - report.CandidateTalkFraction:P0}");
        if (report.IsInterviewReport && report.AvgCandidateWordCount > 0) Add($"Words per answer: {report.AvgCandidateWordCount}");
        if (report.IsInterviewReport && report.HasPaceAssessment) Add($"Delivery: {report.PaceLabel} · {report.CandidateWordsPerMinute} words/min");
        if (report.IsInterviewReport && report.CategoryBreakdown.Count > 1)
        {
            Section("Question mix");
            foreach (var (name, _, count) in report.SortedCategories) Add($"{name}: {count}");
        }
        if (!string.IsNullOrWhiteSpace(report.AiInsights)) { Section("Personalized feedback"); Add(report.AiInsights); }
        if (report.QuestionsAsked.Count > 0)
        {
            Section(report.IsInterviewReport ? "Questions" : "Captured discussion");
            foreach (var q in report.QuestionsAsked) { Add(q.Text, ReportLineKind.Question); Add(report.IsInterviewReport ? $"{q.TimeText} · {q.Category} · {q.Status}" : q.TimeText, ReportLineKind.Metadata); Add(""); }
        }
        if (report.Captures.Count > 0)
        {
            Section("Captured screens");
            foreach (var c in report.Captures)
            {
                var meta = string.IsNullOrWhiteSpace(c.Language)
                    ? $"{c.ProblemType} · {c.CapturedAt.ToLocalTime():t}"
                    : $"{c.ProblemType} · {c.Language} · {c.CapturedAt.ToLocalTime():t}";
                Add(meta, ReportLineKind.Metadata);
                Add(!string.IsNullOrWhiteSpace(c.ProblemText) ? c.ProblemText : c.ScreenContext);
                if (!string.IsNullOrWhiteSpace(c.SolutionApproach))
                {
                    Add("Approach", ReportLineKind.Metadata);
                    Add(c.SolutionApproach);
                }
                if (!string.IsNullOrWhiteSpace(c.SolutionCode))
                    Add(c.SolutionCode, ReportLineKind.Code);
                else if (c.ContainsCode)
                    Add("No solution was generated for this capture.", ReportLineKind.Metadata);
                Add("");
            }
        }
        return lines;
    }
}
