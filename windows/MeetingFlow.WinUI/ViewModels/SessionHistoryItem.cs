using System;
using System.Collections.Generic;
using System.Linq;
using Microsoft.UI.Xaml;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using Windows.UI;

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

    /// <summary>Notes or speaker names changed: rebuild the report from the saved session next time.</summary>
    public void InvalidateReport() => _reportBuilt = false;

    // ── Summary display properties ──────────────────────────
    public Guid   Id            => Session.Id;
    public string ProfileName   => Session.ProfileName;
    public DateTime Date        => Session.StartedAt.ToLocalTime();
    public string DateText      => Date.ToString("MMM d, yyyy");
    public string TimeText      => Date.ToString("h:mm tt");
    public int    QuestionCount => Session.Turns.Count(t => t.Speaker == "interviewer");
    public string QuestionCountText => $"{QuestionCount} Qs";

    /// <summary>Nil for sessions saved before the type was recorded; those were interviews.</summary>
    public string? MeetingType => Session.Report?.MeetingType;
    public bool IsInterview => MeetingType is null || MeetingModePolicy.IsInterview(MeetingType);
    public bool HasNotes => Session.Report?.Recap is { } recap && recap.Sections.Any(section => section.Items.Count > 0);
    public MeetingKindStyle Kind => MeetingKindStyle.For(MeetingType);

    /// <summary>
    /// What the meeting was about once there are notes, else its kind and company; never the first
    /// thing said (macOS SessionSummary.displayTitle).
    /// </summary>
    public string DisplayTitle => MeetingTitle.Display(Session.Report?.Recap?.Title, HasNotes, MeetingType, Session.Company);

    public bool HasTopicTitle => HasNotes && !string.IsNullOrEmpty(Session.Report?.Recap?.Title);

    /// <summary>"Client call · Acme": the kind of meeting and who it was with.</summary>
    public string ContextLine => MeetingTitle.Context(MeetingType, Session.Company);

    public double DurationSeconds
    {
        get
        {
            if (Session.EndedAt is { } ended) return Math.Max(0, (ended - Session.StartedAt).TotalSeconds);
            if (Session.Turns.Count < 2) return 0;
            return Math.Max(0, (Session.Turns[^1].Timestamp - Session.Turns[0].Timestamp).TotalSeconds);
        }
    }

    public string? DurationText => HistoryFormat.Duration(DurationSeconds);
    public string? ProfileLabel => HistoryFormat.Profile(ProfileName);

    /// <summary>"9:36 PM · 14 min · Acme SWE" — the second line of a list row.</summary>
    public string RowMetaText
    {
        get
        {
            // A topic title leaves the kind and company to this line; a title that is the kind and
            // company already says them.
            var parts = new List<string>();
            if (HasTopicTitle) parts.Add(ContextLine);
            parts.Add(TimeText);
            if (DurationText is { } duration) parts.Add(duration);
            if (ProfileLabel is { } profile) parts.Add(profile);
            return string.Join(" · ", parts);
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

/// <summary>How each kind of meeting is drawn in the list and the detail header (macOS MeetingKindStyle).</summary>
public sealed record MeetingKindStyle(string Label, string Glyph, Color Tint)
{
    // macOS MeetingKindStyle: one neutral tint for every kind so the icon and label identify it quietly.
    public static readonly Color Neutral = Color.FromArgb(255, 142, 142, 150);

    public static MeetingKindStyle For(string? type)
    {
        if (type is null || MeetingModePolicy.IsInterview(type)) return new(MeetingTitle.Label(type), "ph:briefcase-fill", Neutral);
        if (MeetingModePolicy.IsClient(type)) return new(MeetingTitle.Label(type), "ph:chat-circle-fill", Neutral);
        if (MeetingModePolicy.IsPresentation(type)) return new(MeetingTitle.Label(type), "ph:desktop-fill", Neutral);
        return type switch
        {
            "Casual Conversation" or "Networking Event" => new(MeetingTitle.Label(type), "ph:chats-circle-fill", Neutral),
            "Brainstorming / Ideation" => new(MeetingTitle.Label(type), "ph:lightbulb-fill", Neutral),
            "Business Meeting" or "Team Sync / Standup" or "1:1 Meeting" or "Project Planning" => new(MeetingTitle.Label(type), "ph:user-list-fill", Neutral),
            _ => new(MeetingTitle.Label(type), "ph:waveform", Neutral),
        };
    }
}

/// <summary>Plain-language formatting shared by the Meetings list and detail (macOS HistoryFormat).</summary>
public static class HistoryFormat
{
    /// <summary>"14 min", "1 h 5 min", "Under 1 min"; null when nothing was timed.</summary>
    public static string? Duration(double seconds)
    {
        if (seconds <= 0) return null;
        int minutes = (int)Math.Round(seconds / 60);
        if (minutes < 1) return "Under 1 min";
        if (minutes < 60) return $"{minutes} min";
        int rest = minutes % 60;
        return rest == 0 ? $"{minutes / 60} h" : $"{minutes / 60} h {rest} min";
    }

    /// <summary>The profile only when it tells meetings apart ("Acme SWE" yes, "Default Profile" no).</summary>
    public static string? Profile(string? name)
    {
        var clean = (name ?? string.Empty).Trim();
        return clean.Length == 0 || clean == "Default Profile" ? null : clean;
    }

    public static string Offset(DateTime time, DateTime? start)
    {
        int value = Math.Max(0, (int)(time - (start ?? time)).TotalSeconds);
        return value >= 3600 ? $"{value / 3600}:{value % 3600 / 60:00}:{value % 60:00}" : $"{value / 60}:{value % 60:00}";
    }

    /// <summary>Today, Yesterday, Previous 7 Days, Previous 30 Days, then by month. Expects newest first.</summary>
    public static List<(string Title, List<SessionHistoryItem> Items)> Group(IEnumerable<SessionHistoryItem> items, DateTime now)
    {
        var today = now.Date;
        var groups = new List<(string Title, List<SessionHistoryItem> Items)>();
        foreach (var item in items)
        {
            int days = (today - item.Date.Date).Days;
            string title = days < 1 ? "Today" : days == 1 ? "Yesterday" : days < 7 ? "Previous 7 Days" : days < 30 ? "Previous 30 Days"
                : item.Date.Year == now.Year ? item.Date.ToString("MMMM") : item.Date.ToString("MMMM yyyy");
            if (groups.Count == 0 || groups[^1].Title != title) groups.Add((title, new List<SessionHistoryItem>()));
            groups[^1].Items.Add(item);
        }
        return groups;
    }
}
