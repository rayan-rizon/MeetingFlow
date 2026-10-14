using System;
using System.Linq;
using Microsoft.UI.Xaml;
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

    // macOS SessionRow: "Oct 14 at 7:03 PM", then question and turn counts with their own icons.
    public string DateTimeText => Date.ToString("MMM d 'at' h:mm tt");
    public string QuestionCountPlain => QuestionCount.ToString();
    public string TurnCountPlain => Session.Turns.Count.ToString();
    public Visibility ReportIconVisibility => HasReport ? Visibility.Visible : Visibility.Collapsed;
}
