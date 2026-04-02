using System;
using System.Linq;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.ViewModels;

/// <summary>
/// View model wrapper for a persisted session shown in the history list.
/// Mirrors macOS SessionSummary + on-demand full-session load pattern.
/// </summary>
public sealed class SessionHistoryItem
{
    public SessionHistoryItem(MeetingSession session, MeetingReportModel? report = null)
    {
        Session = session;
        Report  = report;
    }

    public MeetingSession Session { get; }
    public MeetingReportModel? Report { get; }

    // ── Summary display properties ──────────────────────────
    public Guid   Id            => Session.Id;
    public string ProfileName   => Session.ProfileName;
    public DateTime Date        => Session.StartedAt.ToLocalTime();
    public string DateText      => Date.ToString("MMM d, yyyy");
    public string TimeText      => Date.ToString("h:mm tt");
    public int    QuestionCount => Session.Turns.Count(t => t.Speaker == "interviewer");
    public string QuestionCountText => $"{QuestionCount} Qs";
    public bool   HasReport     => Report is not null;
}
