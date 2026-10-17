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
    private MeetingReportModel? _report;
    private bool _reportBuilt;

    public SessionHistoryItem(MeetingSession session)
    {
        Session = session;
    }

    public MeetingSession Session { get; }

    /// <summary>Built on first use: opening the History tab used to build every saved report up front, which is most of its load time.</summary>
    public MeetingReportModel? Report
    {
        get
        {
            if (!_reportBuilt)
            {
                _report = Session.Report is not null ? MeetingReportModel.Build(Session) : null;
                _reportBuilt = true;
            }
            return _report;
        }
    }

    // ── Summary display properties ──────────────────────────
    public Guid   Id            => Session.Id;
    public string ProfileName   => Session.ProfileName;
    public DateTime Date        => Session.StartedAt.ToLocalTime();
    public string DateText      => Date.ToString("MMM d, yyyy");
    public string TimeText      => Date.ToString("h:mm tt");
    public int    QuestionCount => Session.Turns.Count(t => t.Speaker == "interviewer");
    public string QuestionCountText => $"{QuestionCount} Qs";

    /// <summary>
    /// The first question, shortened — something to tell meetings apart by (macOS parity).
    /// Every row used to be titled with the profile name ("Default Profile").
    /// </summary>
    public string DisplayTitle
    {
        get
        {
            var first = Session.Turns.FirstOrDefault(t => t.Speaker == "interviewer")?.Text?.Trim();
            if (string.IsNullOrEmpty(first)) return $"Meeting at {Date:h:mm tt}";
            if (first.Length <= 60) return first;
            var cut = first[..60];
            var space = cut.LastIndexOf(' ');
            if (space > 20) cut = cut[..space];
            return cut.TrimEnd(' ', ',', '.', ';', ':') + "…";
        }
    }

    /// <summary>Date, then the profile when it says something ("Default Profile" does not).</summary>
    public string SubtitleText
    {
        get
        {
            var profile = (ProfileName ?? string.Empty).Trim();
            return profile.Length == 0 || profile == "Default Profile" ? DateTimeText : $"{DateTimeText} · {profile}";
        }
    }
    public bool   HasReport     => Session.Report is not null;

    // macOS SessionRow: "Oct 14 at 7:03 PM", then question and turn counts with their own icons.
    public string DateTimeText => Date.ToString("MMM d 'at' h:mm tt");
    public string QuestionCountPlain => QuestionCount.ToString();
    public string TurnCountPlain => Session.Turns.Count.ToString();
    public Visibility ReportIconVisibility => HasReport ? Visibility.Visible : Visibility.Collapsed;
}
