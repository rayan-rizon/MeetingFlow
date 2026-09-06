using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Serialization;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.Models;

/// <summary>
/// Post-meeting report model — port of macOS MeetingReport.swift.
/// All fields except AiInsights are computed locally (zero API cost).
/// </summary>
public sealed class MeetingReportModel
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public Guid SessionId { get; init; } = Guid.NewGuid();
    public DateTime Date { get; init; } = DateTime.Now;
    public string ProfileName { get; init; } = string.Empty;

    // ── Session Statistics ───────────────────────────────────
    public double DurationSeconds { get; init; }
    public int TotalTurns { get; init; }
    public int InterviewerQuestions { get; init; }
    public int CandidateResponses { get; init; }
    public int AiResponsesGenerated { get; init; }

    // ── Question Analysis ────────────────────────────────────
    /// <summary>QuestionCategory rawValue → count</summary>
    public Dictionary<string, int> CategoryBreakdown { get; init; } = new();
    public string TopCategory { get; init; } = "unknown";

    // ── Performance Metrics ──────────────────────────────────
    public int AvgResponseLatencyMs { get; init; }
    public float AvgConfidence { get; init; }
    public int TotalInputTokens { get; init; }
    public int TotalOutputTokens { get; init; }
    public double EstimatedCost { get; init; }

    /// <summary>Average words per candidate answer (computed locally from turn data).</summary>
    public int AvgCandidateWordCount { get; init; }

    // ── Optional AI insights (paid users only) ───────────────
    public string? AiInsights { get; set; }
    public IReadOnlyList<ReportCapture> Captures { get; init; } = Array.Empty<ReportCapture>();
    public bool HasContent => TotalTurns > 0 || Captures.Count > 0;

    // ── Convenience ─────────────────────────────────────────

    /// <summary>Human-readable duration (e.g. "4m 32s").</summary>
    public string FormattedDuration
    {
        get
        {
            var minutes = (int)DurationSeconds / 60;
            var seconds = (int)DurationSeconds % 60;
            return minutes > 0 ? $"{minutes}m {seconds}s" : $"{seconds}s";
        }
    }

    /// <summary>Sorted (displayName, rawValue, count) descending by count.</summary>
    public IReadOnlyList<(string DisplayName, string RawValue, int Count)> SortedCategories =>
        CategoryBreakdown
            .OrderByDescending(kv => kv.Value)
            .Select(kv => (CategoryDisplayName(kv.Key), kv.Key, kv.Value))
            .ToList();

    /// <summary>Bar fraction (0.0–1.0) relative to the most-common category.</summary>
    public double CategoryFraction(int count)
    {
        var max = CategoryBreakdown.Values.DefaultIfEmpty(0).Max();
        return max > 0 ? (double)count / max : 0;
    }

    public string FormattedLatency => AvgResponseLatencyMs > 0 ? $"{AvgResponseLatencyMs}ms" : "—";
    public string FormattedConfidence => AvgConfidence > 0 ? $"{(int)(AvgConfidence * 100)}%" : "—";
    public string FormattedCost => EstimatedCost > 0 ? $"${EstimatedCost:F4}" : "—";
    public string FormattedTokens => TotalInputTokens + TotalOutputTokens > 0
        ? $"{TotalInputTokens + TotalOutputTokens:N0} tokens"
        : "—";

    // ── Factory ──────────────────────────────────────────────

    /// <summary>Build a report from a completed <see cref="MeetingSession"/> plus session-level metrics.
    /// If <paramref name="session"/>.Report already contains persisted metrics, those take precedence.</summary>
    public static MeetingReportModel Build(
        MeetingSession session,
        int totalInputTokens = 0,
        int totalOutputTokens = 0,
        double sessionCost = 0,
        int avgResponseLatencyMs = 0,
        float avgConfidence = 0)
    {
        var interviewerTurns = session.Turns.Where(t => t.Speaker == "interviewer").ToList();
        var candidateTurns   = session.Turns.Where(t => t.Speaker == "candidate").ToList();

        // Prefer persisted report metrics over recomputed ones when available
        var saved = session.Report;

        var categoryBreakdown = saved?.CategoryBreakdown is { Count: > 0 }
            ? saved.CategoryBreakdown
            : interviewerTurns
                .Where(t => !string.IsNullOrWhiteSpace(t.Category))
                .GroupBy(t => t.Category!)
                .ToDictionary(g => g.Key, g => g.Count());

        var topCategory = categoryBreakdown
            .OrderByDescending(kv => kv.Value)
            .Select(kv => kv.Key)
            .FirstOrDefault() ?? "unknown";

        int totalWords = candidateTurns.Sum(
            t => t.Text.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length);
        int avgCandidateWordCount = saved?.AvgCandidateWordCount > 0
            ? saved.AvgCandidateWordCount
            : (candidateTurns.Count > 0 ? totalWords / candidateTurns.Count : 0);

        return new MeetingReportModel
        {
            SessionId             = session.Id,
            Captures              = saved?.Captures?.ToArray() ?? Array.Empty<ReportCapture>(),
            Date                  = session.StartedAt.ToLocalTime(),
            ProfileName           = session.ProfileName,
            DurationSeconds       = session.EndedAt.HasValue
                                        ? (session.EndedAt.Value - session.StartedAt).TotalSeconds
                                        : (DateTime.UtcNow - session.StartedAt).TotalSeconds,
            TotalTurns            = session.Turns.Count,
            InterviewerQuestions  = saved?.InterviewerQuestions > 0 ? saved.InterviewerQuestions : interviewerTurns.Count,
            CandidateResponses    = saved?.CandidateResponses > 0 ? saved.CandidateResponses : candidateTurns.Count,
            AiResponsesGenerated  = saved?.AiResponsesGenerated > 0 ? saved.AiResponsesGenerated
                                        : interviewerTurns.Count(t => !string.IsNullOrWhiteSpace(t.AiResponse)),
            AvgCandidateWordCount = avgCandidateWordCount,
            CategoryBreakdown     = categoryBreakdown,
            TopCategory           = topCategory,
            AvgResponseLatencyMs  = saved?.AvgResponseLatencyMs > 0 ? saved.AvgResponseLatencyMs : avgResponseLatencyMs,
            AvgConfidence         = saved?.AvgConfidence > 0 ? saved.AvgConfidence : avgConfidence,
            TotalInputTokens      = saved?.TotalInputTokens > 0 ? saved.TotalInputTokens : totalInputTokens,
            TotalOutputTokens     = saved?.TotalOutputTokens > 0 ? saved.TotalOutputTokens : totalOutputTokens,
            EstimatedCost         = saved?.EstimatedCost > 0 ? saved.EstimatedCost : sessionCost,
            AiInsights            = saved?.AiInsights,
        };
    }

    private static string CategoryDisplayName(string rawValue) => rawValue switch
    {
        "behavioral"   => "Behavioral",
        "technical"    => "Technical",
        "situational"  => "Situational",
        "competency"   => "Competency",
        "roleplay"     => "Role-play",
        "small_talk"   => "Small Talk",
        "case_study"   => "Case Study",
        "system_design"=> "System Design",
        "culture_fit"  => "Culture Fit",
        _              => "General"
    };
}
