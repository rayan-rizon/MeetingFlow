using System;
using System.Linq;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// "Resume" on a saved meeting: put its notes on the active profile as the last meeting, then open
/// the same start check as the Start button (macOS parity: MeetingResumeStarter).
/// </summary>
public static class MeetingResumeStarter
{
    private static (MeetingSession Session, DateTime QueuedAtUtc)? _pending;

    /// <summary>The Resume waiting for its meeting to start; taken once, by the response manager's session start.</summary>
    internal static (MeetingSession Session, DateTime QueuedAtUtc)? TakePending()
    {
        var pending = _pending;
        _pending = null;
        return pending;
    }

    /// <summary>
    /// "Start Again": a new meeting with the same kind and company, and this one's notes as context.
    /// No transcript is carried over and nothing is saved back into this meeting.
    /// </summary>
    public static void StartAgain(MeetingSession session)
    {
        if (CalendarService.Shared.IsMeetingActive) return;
        var profiles = ProfileManager.Shared;
        profiles.FlushPendingSave();
        var recap = session.Report?.Recap;
        var note = MeetingResume.Note(session.StartedAt.ToLocalTime(), recap?.Title, recap?.Summary.Select(x => x.ReviewedText) ?? []);
        var profile = profiles.ActiveProfile;
        if (MeetingResume.ApplyStartAgain(session.Report?.MeetingType ?? "Interview", session.Company, note, profile))
            profiles.SaveProfile(profile);
        // An abandoned Resume must not bring its transcript back into this meeting.
        _pending = null;
        EventBus.Shared.PublishCalendarMeetingStartRequested();
    }

    public static void Start(MeetingSession session)
    {
        // Never swap the profile under a meeting that is already being answered.
        if (CalendarService.Shared.IsMeetingActive) return;
        var profiles = ProfileManager.Shared;
        // A half-typed edit would otherwise be overwritten by the saved copy.
        profiles.FlushPendingSave();
        var recap = session.Report?.Recap;
        var note = MeetingResume.Note(session.StartedAt.ToLocalTime(), recap?.Title, recap?.Summary.Select(x => x.ReviewedText) ?? []);
        var profile = profiles.ActiveProfile;
        // Sessions saved before the type was recorded were interviews.
        if (MeetingResume.Apply(session.Report?.MeetingType ?? "Interview", note, profile))
            profiles.SaveProfile(profile);
        // The meeting that starts next shows this one's transcript and saves back into it.
        _pending = (session, DateTime.UtcNow);
        EventBus.Shared.PublishCalendarMeetingStartRequested();
    }
}
