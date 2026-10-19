using System;
using System.Collections.Generic;
using System.Linq;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Will the credits left last for the whole meeting? Answered before it starts, from the event's
/// booked length, so a top-up happens at the desk instead of mid-call. macOS parity:
/// <c>CalendarCreditCheck</c>; Windows uses the product's mixed estimate for every engine.
/// </summary>
internal static class CalendarCreditCheck
{
    /// <summary>A booked length past this is a placeholder (an all-day hold), not a call.</summary>
    internal const double MaxPlannedMinutes = 240;

    /// <summary>Null means nothing to warn about: enough credits, or an unlimited plan.</summary>
    public static (int CoversMinutes, int NeedsMinutes)? Check(double meetingMinutes, double? creditsRemaining, double creditsPerMinute)
    {
        if (creditsRemaining is not { } remaining || remaining < 0 || creditsPerMinute <= 0) return null;
        var covers = remaining / creditsPerMinute;
        var needs = Math.Min(Math.Max(meetingMinutes, 0), MaxPlannedMinutes);
        if (needs <= 0 || covers >= needs) return null;
        return ((int)Math.Floor(covers), (int)Math.Round(needs));
    }

    public static (int CoversMinutes, int NeedsMinutes)? Check(CalendarMeeting meeting, double? creditsRemaining) =>
        Check((meeting.End - meeting.Start).TotalMinutes, creditsRemaining, AppConfig.EstimatedMixedCreditsPerMinute);

    /// <summary>Remaining allowance plus pack credits, or null on an unlimited plan or before the plan has loaded.</summary>
    public static double? CreditsRemaining(SubscriptionService subscription)
    {
        // Before the plan loads the balance reads as zero, which would flag every meeting as unaffordable.
        if (!subscription.HasLoadedInitialData || subscription.CreditLimit < 0) return null;
        return Math.Max(0, subscription.CreditLimit - subscription.CreditsUsed - subscription.PendingLocalCredits)
            + subscription.PackCreditsAvailable;
    }
}

/// <summary>When to nudge about an upcoming meeting, and what to say. macOS parity: <c>CalendarReminder</c>.</summary>
internal static class CalendarReminder
{
    /// <summary>Shown from this long before the start…</summary>
    public static readonly TimeSpan LeadTime = TimeSpan.FromMinutes(5);

    /// <summary>…until this long after it, in case the user is late to press Start.</summary>
    public static readonly TimeSpan GraceAfterStart = TimeSpan.FromMinutes(10);

    /// <summary>The earliest meeting inside the window that has not been dismissed.</summary>
    public static CalendarMeeting? Next(IEnumerable<CalendarMeeting> meetings, DateTimeOffset now, ISet<string> dismissed) =>
        meetings
            .Where(m =>
            {
                var untilStart = m.Start - now;
                return !dismissed.Contains(m.Id) && untilStart <= LeadTime && -untilStart <= GraceAfterStart && m.End > now;
            })
            .OrderBy(m => m.Start)
            .FirstOrDefault();

    public static string Message(CalendarMeeting meeting, DateTimeOffset now)
    {
        var title = meeting.Title.Trim();
        var name = title.Length == 0 ? "Your meeting" : $"“{(title.Length > 48 ? title[..47] + "…" : title)}”";
        var untilStart = meeting.Start - now;
        if (untilStart.TotalSeconds > 60) return $"{name} starts in {(int)Math.Ceiling(untilStart.TotalMinutes)} min.";
        if (untilStart.TotalSeconds > -60) return $"{name} is starting now.";
        return $"{name} started {(int)Math.Floor(-untilStart.TotalMinutes)} min ago.";
    }
}

/// <summary>
/// Decides, every half minute, whether the overlay should offer to start an upcoming meeting. The
/// reminder is drawn inside the overlay, which Stealth Mode already hides from screen sharing; a
/// system toast would be visible to everyone watching a shared screen. macOS parity:
/// <c>CalendarReminderCenter</c>.
/// </summary>
internal sealed class CalendarReminderCenter
{
    public static readonly CalendarReminderCenter Shared = new();

    private readonly HashSet<string> _dismissed = [];
    private readonly object _gate = new();
    private System.Threading.Timer? _timer;

    public event Action? Changed;

    public CalendarMeeting? Current { get; private set; }
    public string Message { get; private set; } = string.Empty;

    private CalendarReminderCenter() { }

    /// <summary>Starts watching. Safe to call again.</summary>
    public void Start()
    {
        lock (_gate)
        {
            if (_timer is not null) return;
            // The calendar must be polling for a reminder to exist, even if Meetings was never opened.
            CalendarService.Shared.Start();
            CalendarService.Shared.Changed += Update;
            // The wording ("starts in 4 min") and the window both move with time.
            _timer = new System.Threading.Timer(_ => Update(), null, TimeSpan.FromSeconds(30), TimeSpan.FromSeconds(30));
        }
        Update();
    }

    public void Dismiss()
    {
        if (Current is { } meeting) _dismissed.Add(meeting.Id);
        Update();
    }

    public void StartCurrent()
    {
        if (Current is not { } meeting) return;
        _dismissed.Add(meeting.Id);
        CalendarService.Shared.StartMeeting(meeting);
        Update();
    }

    public void Update()
    {
        CalendarMeeting? meeting = null;
        // Once a meeting is running the reminder has done its job.
        if (AppPreferences.Shared.CalendarRemindersEnabled && CalendarService.Shared.IsEnabled && !CalendarService.Shared.IsMeetingActive)
            meeting = CalendarReminder.Next(CalendarService.Shared.Upcoming, DateTimeOffset.Now, _dismissed);

        var text = meeting is null ? string.Empty : CalendarReminder.Message(meeting, DateTimeOffset.Now);
        var changed = Current?.Id != meeting?.Id || Message != text;
        Current = meeting;
        Message = text;
        if (changed) Changed?.Invoke();
    }
}
