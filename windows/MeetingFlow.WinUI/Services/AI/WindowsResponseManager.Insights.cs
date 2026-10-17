using System;
using System.Collections.Generic;
using System.Linq;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.Services;

/// <summary>Explicit, server-metered creation/finalization of saved meeting notes.</summary>
internal sealed partial class WindowsResponseManager
{
    private CancellationTokenSource? _insightsCts;
    private bool _notesInFlight;

    /// <summary>The paid capability the proxy gates to Pro and Premium (<c>x-capability</c>).</summary>
    internal const string MeetingInsightsCapability = "meeting_insights";

    /// <summary>
    /// Finalizes the saved transcript only when its coverage changed. Existing
    /// reviews survive regeneration; progress uses <see cref="MeetingInsightsUpdate"/>.
    /// </summary>
    internal void FinalizeMeetingNotes(MeetingReportModel report)
    {
        if (!SubscriptionService.Shared.CanUseAIInsights || !SubscriptionService.Shared.CanStartBillableRequest
            || SupabaseService.Shared.CurrentUser?.Id is not { } account
            || SessionStore.Shared.Load(report.SessionId) is not { } saved) return;
        var turns = saved.Turns.ToArray();
        report.Recap = saved.Report?.Recap ?? report.Recap;
        if (!turns.Any(t => t.Speaker != "ai" && !string.IsNullOrWhiteSpace(t.Text))
            || report.Recap?.NeedsUpdate(LiveMeetingNotesService.Sources(turns)) == false) return;

        CancellationTokenSource cts;
        lock (_requestLock)
        {
            if (_notesInFlight) return;
            _notesInFlight = true;
            _insightsCts?.Dispose();
            _insightsCts = new CancellationTokenSource();
            cts = _insightsCts;
        }

        EventBus.Shared.PublishMeetingInsightsChanged(new MeetingInsightsUpdate(report, IsLoading: true));
        _ = GenerateMeetingInsightsAsync(report, turns, cts, account);
    }

    private async Task GenerateMeetingInsightsAsync(
        MeetingReportModel report,
        IReadOnlyList<ConversationTurn> turns,
        CancellationTokenSource cts, string account)
    {
        var usageTicket = SubscriptionService.Shared.BeginMeteredAIRequest();
        try
        {
            string prompt = BuildMeetingInsightsPrompt(report, turns);
            ProxyGenerationResult result = await GenerateViaProxyAsync(new ProxyRequestOptions(
                RequestTypeForModel(AppConfig.PrimaryGeminiModel, streaming: false),
                prompt,
                string.Empty,
                AppConfig.PrimaryGeminiModel,
                0.1,
                2048,
                HttpCompletionOption.ResponseContentRead,
                cts.Token)
            {
                Capability = MeetingInsightsCapability,
            });

            cts.Token.ThrowIfCancellationRequested();
            if (SupabaseService.Shared.CurrentUser?.Id != account || _insightsCts != cts
                || SessionStore.Shared.Load(report.SessionId) is not { } latest) return;
            string insights = result.Text.Trim();
            if (insights.Length == 0) throw new InvalidOperationException("Empty insights response.");

            var sources = turns.Select(t => new RecapSource(t.Text, t.Speaker, t.Timestamp, t.Id.ToString(), t.DisplaySpeaker)).ToArray();
            report.Recap = MeetingRecapBuilder.Parse(insights, sources, report.StartedAt)
                .PreservingReviews(latest.Report?.Recap ?? report.Recap);
            PersistMeetingInsights(report.SessionId, report.Recap);
            AppLogger.AI.Info("MeetingReport: AI insights generated");
            EventBus.Shared.PublishMeetingInsightsChanged(new MeetingInsightsUpdate(report, IsLoading: false));
        }
        catch (OperationCanceledException)
        {
            // A new meeting or dismissal replaced this request.
        }
        catch (Exception ex)
        {
            if (SupabaseService.Shared.CurrentUser?.Id != account || _insightsCts != cts) return;
            AppLogger.AI.Warning($"MeetingReport: AI insights failed — {ex.Message}");
            EventBus.Shared.PublishMeetingInsightsChanged(
                new MeetingInsightsUpdate(report, IsLoading: false, Error: "Couldn't update notes. Your previous notes and transcript are still saved. Try again."));
        }
        finally {
            SubscriptionService.Shared.FinishMeteredAIRequest(usageTicket);
            lock (_requestLock) { if (_insightsCts == cts) _notesInFlight = false; }
        }
    }

    private static void PersistMeetingInsights(Guid sessionId, MeetingRecap recap)
    {
        try
        {
            SessionStore.Shared.UpdateRecap(sessionId, recap);
        }
        catch (Exception ex)
        {
            AppLogger.AI.Warning($"Could not save AI insights with the session: {ex.Message}");
        }
    }

    internal static string BuildMeetingInsightsPrompt(MeetingReportModel report, IReadOnlyList<ConversationTurn> turns)
    {
        return MeetingRecapBuilder.Prompt(turns.Select(t => new RecapSource(t.Text, t.Speaker, t.Timestamp, t.Id.ToString(), t.DisplaySpeaker)).ToArray(), report.AnswerLanguage);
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
