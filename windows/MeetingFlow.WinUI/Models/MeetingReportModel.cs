using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Serialization;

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

    // ── Optional AI insights (paid users only) ───────────────
    public string? AiInsights { get; set; }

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
