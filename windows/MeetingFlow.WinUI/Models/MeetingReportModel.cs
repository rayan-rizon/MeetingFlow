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
    public string? MeetingType { get; init; }
    public string AnswerLanguage { get; init; } = "en";
    public DateTime StartedAt { get; init; }
    public MeetingRecap? Recap { get; set; }
    public bool IsInterviewReport => MeetingType is null || MeetingModePolicy.IsInterview(MeetingType);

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
    public int CandidateWordTotal { get; init; }
    public int SpeakerWordTotal { get; init; }
    public int CandidateWordsPerMinute { get; init; }
    public int ShortestAnswerWords { get; init; }
    public int LongestAnswerWords { get; init; }
    public IReadOnlyList<ReportQuestionModel> QuestionsAsked { get; init; } = Array.Empty<ReportQuestionModel>();
    public int TotalMeasuredWords => CandidateWordTotal + SpeakerWordTotal;
    public double CandidateTalkFraction => TotalMeasuredWords > 0 ? (double)CandidateWordTotal / TotalMeasuredWords : 0;
    public bool HasPaceAssessment => CandidateWordsPerMinute > 0 && CandidateWordTotal >= 40;
    // macOS MeetingReport.paceAssessment: <110 Slow, 110..<170 Natural, otherwise Rushed.
    public string PaceLabel => CandidateWordsPerMinute < 110 ? "Slow" : CandidateWordsPerMinute < 170 ? "Natural" : "Rushed";
    public int AnsweredQuestionCount => QuestionsAsked.Count(q => q.AnswerWordCount > 0);

    /// <summary>A plain sentence, not a count of turns (macOS MeetingReportView.overviewDescription).</summary>
    public string OverviewTitle
    {
        get
        {
            if (!IsInterviewReport)
                return TotalMeasuredWords == 0 ? $"{FormattedDuration} of conversation"
                    : CandidateTalkFraction < 0.35 ? "You mostly listened"
                    : CandidateTalkFraction > 0.65 ? "You did most of the talking" : "A balanced conversation";
            int total = QuestionsAsked.Count, answered = AnsweredQuestionCount;
            if (total > 0 && answered > 0)
                return answered == total ? $"You answered all {total} question{(total == 1 ? "" : "s")}" : $"You answered {answered} of {total} questions";
            return InterviewerQuestions > 0 && CandidateResponses > 0
                ? $"{InterviewerQuestions} question{(InterviewerQuestions == 1 ? "" : "s")}, {CandidateResponses} answer{(CandidateResponses == 1 ? "" : "s")}"
                : InterviewerQuestions > 0 ? $"{InterviewerQuestions} question{(InterviewerQuestions == 1 ? "" : "s")} captured"
                : CandidateResponses > 0 ? $"{CandidateResponses} answer{(CandidateResponses == 1 ? "" : "s")} captured"
                : Captures.Count > 0 ? "Screen analysis from this session" : "No spoken exchange captured";
        }
    }

    /// <summary>The figures and the talk ring carry duration and share; the subline adds what they do not.</summary>
    public string OverviewSubtitle => TotalMeasuredWords > 0
        ? $"{CandidateWordTotal} words from you, {SpeakerWordTotal} from {(IsInterviewReport ? "the interviewer" : "everyone else")}."
        : Captures.Count > 0 ? $"{FormattedDuration} · {Captures.Count} screen capture{(Captures.Count == 1 ? "" : "s")}"
        : $"{FormattedDuration} · No speech captured";

    // ── Optional AI insights (paid users only) ───────────────
    public string? AiInsights { get; set; }
    public IReadOnlyList<ReportCapture> Captures { get; init; } = Array.Empty<ReportCapture>();
    /// <summary>«your …» cues the answers had to leave blank ("your notice period"), shown after
    /// the meeting so the user fills Quick facts once, not mid-conversation (macOS parity).</summary>
    public IReadOnlyList<string> FillInCues { get; init; } = Array.Empty<string>();
    public bool HasContent => TotalTurns > 0 || Captures.Count > 0;

    // ── Convenience ─────────────────────────────────────────

    /// <summary>Human-readable duration (e.g. "4m 32s", "2h 5m").</summary>
    public string FormattedDuration
    {
        get
        {
            var minutes = (int)DurationSeconds / 60;
            var seconds = (int)DurationSeconds % 60;
            if (minutes >= 60) return $"{minutes / 60}h {minutes % 60}m";
            return minutes > 0 ? $"{minutes}m {seconds}s" : $"{seconds}s";
        }
    }

    /// <summary>Sorted (displayName, rawValue, count) descending by count.</summary>
    public IReadOnlyList<(string DisplayName, string RawValue, int Count)> SortedCategories =>
        CategoryBreakdown
            .GroupBy(kv => CategoryDisplayName(kv.Key), StringComparer.OrdinalIgnoreCase)
            .Select(group => (DisplayName: group.Key, RawValue: group.First().Key, Count: group.Sum(kv => kv.Value)))
            .OrderByDescending(category => category.Count)
            .ToList();

    /// <summary>Bar fraction (0.0–1.0) relative to the most-common category.</summary>
    public double CategoryFraction(int count)
    {
        var max = SortedCategories.Select(category => category.Count).DefaultIfEmpty(0).Max();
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

        int[] candidateWordCounts = candidateTurns.Select(t => WordCount(t.Text)).ToArray();
        int totalWords = candidateWordCounts.Sum();
        double duration = ResolveDurationSeconds(session);
        // Match the Mac's bounded estimate, based on candidate turns rather than
        // session wall-clock time. Show it only with enough captured speech.
        double speakingSeconds = candidateWordCounts.Sum(words => Math.Max(1.0, words / 2.5));
        if (duration > 0) speakingSeconds = Math.Min(speakingSeconds, duration);
        int avgCandidateWordCount = saved?.AvgCandidateWordCount > 0
            ? saved.AvgCandidateWordCount
            : (candidateTurns.Count > 0 ? totalWords / candidateTurns.Count : 0);

        return new MeetingReportModel
        {
            SessionId             = session.Id,
            MeetingType           = saved?.MeetingType,
            AnswerLanguage        = saved?.AnswerLanguage ?? "en",
            StartedAt             = session.StartedAt,
            Recap                 = saved?.Recap,
            Captures              = saved?.Captures?.ToArray() ?? Array.Empty<ReportCapture>(),
            FillInCues            = uniffi.meeting_flow_core.MeetingFlowCoreMethods.FillInCues(session.Turns
                                        .Select(t => t.Speaker == "ai" ? t.Text : t.AiResponse)
                                        .Where(text => !string.IsNullOrWhiteSpace(text)).Select(text => text!).ToList()),
            Date                  = session.StartedAt.ToLocalTime(),
            ProfileName           = session.ProfileName,
            DurationSeconds       = saved?.DurationSeconds > 0 ? saved.DurationSeconds : duration,
            TotalTurns            = session.Turns.Count,
            InterviewerQuestions  = saved?.InterviewerQuestions > 0 ? saved.InterviewerQuestions : interviewerTurns.Count,
            CandidateResponses    = saved?.CandidateResponses > 0 ? saved.CandidateResponses : candidateTurns.Count,
            AiResponsesGenerated  = saved?.AiResponsesGenerated > 0 ? saved.AiResponsesGenerated
                                        : interviewerTurns.Count(t => !string.IsNullOrWhiteSpace(t.AiResponse)),
            AvgCandidateWordCount = avgCandidateWordCount,
            CandidateWordTotal    = totalWords,
            SpeakerWordTotal      = interviewerTurns.Sum(t => WordCount(t.Text)),
            CandidateWordsPerMinute = speakingSeconds > 0 ? (int)(totalWords / speakingSeconds * 60) : 0,
            ShortestAnswerWords   = candidateWordCounts.DefaultIfEmpty(0).Min(),
            LongestAnswerWords    = candidateWordCounts.DefaultIfEmpty(0).Max(),
            QuestionsAsked        = BuildQuestions(session.Turns, session.StartedAt),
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

    internal static int WordCount(string? text) =>
        string.IsNullOrWhiteSpace(text) ? 0 : text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Length;

    /// <summary>Matches macOS MeetingReport duration fallback so incomplete sessions never grow to UtcNow.</summary>
    private static double ResolveDurationSeconds(MeetingSession session)
    {
        if (session.EndedAt is { } ended)
            return Math.Max(0, (ended - session.StartedAt).TotalSeconds);
        if (session.Turns.Count >= 2)
            return Math.Max(0, (session.Turns[^1].Timestamp - session.Turns[0].Timestamp).TotalSeconds);
        if (session.Report?.Captures is { Count: >= 2 } captures)
            return Math.Max(0, (captures[^1].CapturedAt - captures[0].CapturedAt).TotalSeconds);
        return 0;
    }

    private static IReadOnlyList<ReportQuestionModel> BuildQuestions(IReadOnlyList<ConversationTurn> turns, DateTime startedAt)
    {
        var questions = new List<ReportQuestionModel>();
        for (int i = 0; i < turns.Count; i++)
        {
            var turn = turns[i];
            if (turn.Speaker != "interviewer" || string.IsNullOrWhiteSpace(turn.Text)) continue;
            int answerWords = 0;
            int aiWords = WordCount(turn.AiResponse);
            for (int next = i + 1; next < turns.Count && turns[next].Speaker != "interviewer"; next++)
            {
                if (turns[next].Speaker == "candidate") answerWords += WordCount(turns[next].Text);
                // An attached answer is authoritative; a standalone AI turn is
                // used only when older saved sessions do not have that field.
                if (aiWords == 0 && turns[next].Speaker == "ai") aiWords = WordCount(turns[next].Text);
            }
            questions.Add(new(turn.Text.Trim(), CategoryDisplayName(turn.Category ?? "unknown"),
                Math.Max(0, (turn.Timestamp - startedAt).TotalSeconds), answerWords, aiWords));
        }
        return questions;
    }

    private static string CategoryDisplayName(string rawValue) => rawValue.Trim().ToLowerInvariant().Replace('-', '_').Replace(' ', '_') switch
    {
        "behavioral"   => "Behavioral",
        "technical"    => "Technical",
        "situational"  => "Situational",
        "competency"   => "Competency",
        "roleplay" or "role_play" => "Role-play",
        "small_talk"   => "Small Talk",
        "case_study"   => "Case Study",
        "system_design"=> "System Design",
        "culture_fit"  => "Culture Fit",
        _              => "General"
    };
}

public sealed record ReportQuestionModel(string Text, string Category, double AskedAfterSeconds,
    int AnswerWordCount, int AiAnswerWordCount)
{
    public string Status => AnswerWordCount > 0 ? $"You answered · {AnswerWordCount} words"
        : AiAnswerWordCount > 0 ? $"AI assist · {AiAnswerWordCount} words" : "No answer captured";
    public string TimeText => $"{(int)AskedAfterSeconds / 60}:{(int)AskedAfterSeconds % 60:00}";
}
