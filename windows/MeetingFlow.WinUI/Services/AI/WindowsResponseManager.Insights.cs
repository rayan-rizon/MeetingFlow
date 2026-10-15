using System;
using System.Collections.Generic;
using System.Linq;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// AI insights for a finished meeting (macOS <c>MeetingReportService.generateAIInsights</c>).
/// The report's statistics are computed locally for free; this is the single
/// paid call (about one credit), limited to plans with AI insights. The report
/// panel already had a place for the result, but nothing on Windows ever
/// produced it, so paid users never received personalized feedback.
/// </summary>
internal sealed partial class WindowsResponseManager
{
    private CancellationTokenSource? _insightsCts;

    /// <summary>The paid capability the proxy gates to Pro and Premium (<c>x-capability</c>).</summary>
    internal const string MeetingInsightsCapability = "meeting_insights";

    /// <summary>
    /// Starts insight generation for <paramref name="report"/> when the plan allows
    /// it and there is a transcript to reflect on (a capture-only session has
    /// nothing to say). Progress is published as <see cref="MeetingInsightsUpdate"/>.
    /// </summary>
    private void BeginMeetingInsights(MeetingReportModel report, IReadOnlyList<ConversationTurn> turns)
    {
        if (!SubscriptionService.Shared.CanUseAIInsights || turns.Count == 0) return;

        CancellationTokenSource cts;
        lock (_requestLock)
        {
            _insightsCts?.Cancel();
            _insightsCts?.Dispose();
            _insightsCts = new CancellationTokenSource();
            cts = _insightsCts;
        }

        EventBus.Shared.PublishMeetingInsightsChanged(new MeetingInsightsUpdate(report, IsLoading: true));
        _ = GenerateMeetingInsightsAsync(report, turns, cts);
    }

    private async Task GenerateMeetingInsightsAsync(
        MeetingReportModel report,
        IReadOnlyList<ConversationTurn> turns,
        CancellationTokenSource cts)
    {
        try
        {
            string prompt = BuildMeetingInsightsPrompt(report, turns);
            ProxyGenerationResult result = await GenerateViaProxyAsync(new ProxyRequestOptions(
                RequestTypeForModel(AppConfig.PrimaryGeminiModel, streaming: false),
                prompt,
                string.Empty,
                AppConfig.PrimaryGeminiModel,
                0.4,
                512,
                HttpCompletionOption.ResponseContentRead,
                cts.Token)
            {
                Capability = MeetingInsightsCapability,
            });

            cts.Token.ThrowIfCancellationRequested();
            string insights = result.Text.Trim();
            if (insights.Length == 0) throw new InvalidOperationException("Empty insights response.");

            report.AiInsights = insights;
            PersistMeetingInsights(report.SessionId, insights);
            AppLogger.AI.Info("MeetingReport: AI insights generated");
            EventBus.Shared.PublishMeetingInsightsChanged(new MeetingInsightsUpdate(report, IsLoading: false));
        }
        catch (OperationCanceledException)
        {
            // A new meeting or dismissal replaced this request.
        }
        catch (Exception ex)
        {
            AppLogger.AI.Warning($"MeetingReport: AI insights failed — {ex.Message}");
            EventBus.Shared.PublishMeetingInsightsChanged(
                new MeetingInsightsUpdate(report, IsLoading: false, Error: "Couldn't generate insights right now."));
        }
    }

    private static void PersistMeetingInsights(Guid sessionId, string insights)
    {
        try
        {
            if (SessionStore.Shared.Load(sessionId) is not { } session) return;
            session.Report ??= new MeetingFlow.WinUI.Services.MeetingReport();
            session.Report.AiInsights = insights;
            SessionStore.Shared.Save(session);
        }
        catch (Exception ex)
        {
            AppLogger.AI.Warning($"Could not save AI insights with the session: {ex.Message}");
        }
    }

    internal static string BuildMeetingInsightsPrompt(MeetingReportModel report, IReadOnlyList<ConversationTurn> turns)
    {
        // Feed the locally-measured facts in explicitly. Without them the model
        // invented plausible-sounding but unfounded observations about pacing and
        // balance; with them it can only restate and interpret what was measured.
        var measured = new List<string>
        {
            $"Duration: {report.FormattedDuration}",
            $"Questions asked: {report.InterviewerQuestions}",
            $"Top question category: {report.TopCategory}",
        };
        if (report.TotalMeasuredWords > 0)
            measured.Add($"Share of words spoken by the candidate: {(int)Math.Round(report.CandidateTalkFraction * 100, MidpointRounding.AwayFromZero)}%");
        if (report.AvgCandidateWordCount > 0)
            measured.Add($"Average answer length: {report.AvgCandidateWordCount} words");
        if (report.CandidateResponses > 1 && report.LongestAnswerWords > 0)
            measured.Add($"Answer length range: {report.ShortestAnswerWords}–{report.LongestAnswerWords} words");
        if (report.HasPaceAssessment)
            measured.Add($"Speaking pace: {report.CandidateWordsPerMinute} words/min ({report.PaceLabel})");
        int unanswered = report.QuestionsAsked.Count(q => q.AnswerWordCount == 0 && q.AiAnswerWordCount == 0);
        if (unanswered > 0)
            measured.Add($"Questions with no captured candidate answer or AI assist: {unanswered}");

        string measuredLines = string.Join("\n", measured.Select(m => $"- {m}"));
        string summary = BuildCompactInsightsSummary(turns);

        return $$"""
        You are an expert interview and meeting coach. Write feedback for the candidate about the session below.

        Profile: {{report.ProfileName}}

        Measured facts (these are accurate — do not contradict them):
        {{measuredLines}}

        Transcript Summary:
        {{summary}}

        Write exactly 4-5 bullet points, each a single concise sentence starting with "•":
        1. What the candidate handled well, quoting or naming a specific moment.
        2. The weakest answer or clearest missed opportunity, named specifically.
        3. One observation about communication patterns, grounded in the measured facts above.
        4. One concrete, actionable change for next time.

        Rules:
        - Address the candidate as "you".
        - Refer to actual content from the transcript. Never invent details, numbers, employers, or moments that are not present above.
        - If the transcript is too short to judge something, say so plainly instead of guessing.
        - No headers, no numbering, no preamble.
        """;
    }

    /// <summary>
    /// Token-efficient summary of the session for the prompt: key Q&amp;A pairs
    /// rather than the full transcript (first 20 spoken turns).
    /// </summary>
    internal static string BuildCompactInsightsSummary(IReadOnlyList<ConversationTurn> turns)
    {
        var entries = new List<string>();
        foreach (var turn in turns.Where(t => t.Speaker != "ai").Take(20))
        {
            bool interviewer = turn.Speaker == "interviewer";
            string category = (turn.Category ?? "unknown").Trim().ToLowerInvariant().Replace('-', '_').Replace(' ', '_');
            string entry = $"{(interviewer ? "Speaker" : "You")} [{category}]: {Truncate(turn.Text, 220)}";
            if (interviewer && !string.IsNullOrWhiteSpace(turn.AiResponse))
                entry += $"\nAI assist: {Truncate(turn.AiResponse, 160)}";
            entries.Add(entry);
        }

        return entries.Count == 0 ? "No transcribed speech was captured." : string.Join("\n\n", entries);
    }

    private static string Truncate(string? text, int length)
    {
        string value = text ?? string.Empty;
        return value.Length <= length ? value : value[..length];
    }
}
