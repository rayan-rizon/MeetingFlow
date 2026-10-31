using System;
using System.Collections.Generic;
using System.Linq;

namespace MeetingFlow.WinUI.Services;

/// <summary>Where a calendar event came from. Windows reads Google and Outlook through the server.</summary>
internal enum CalendarSource { Google, Microsoft }

internal static class CalendarSourceText
{
    public static string Label(CalendarSource source) => source == CalendarSource.Google ? "Google Calendar" : "Outlook";

    public static CalendarSource Parse(string? value) =>
        string.Equals(value, "microsoft", StringComparison.OrdinalIgnoreCase) ? CalendarSource.Microsoft : CalendarSource.Google;
}

internal sealed record CalendarAttendee(string Name, string Email, bool IsCurrentUser);

/// <summary>
/// One calendar event reduced to what Meeting Flow uses.
/// macOS parity: <c>CalendarMeeting</c>.
/// </summary>
internal sealed record CalendarMeeting(
    string Id,
    string Title,
    DateTimeOffset Start,
    DateTimeOffset End,
    IReadOnlyList<CalendarAttendee> Attendees,
    string Notes,
    string Location,
    CalendarSource Source)
{
    public IEnumerable<CalendarAttendee> Others => Attendees.Where(a => !a.IsCurrentUser);

    public string? Conferencing => CalendarMeetingHeuristics.Conferencing($"{Location} {Notes}");
}

/// <summary>What Start applies to the active profile; null fields mean "no confident guess".</summary>
internal sealed record CalendarMeetingPrefill(string? MeetingType, string? CompanyName, string? Agenda);

/// <summary>
/// Pure rules for reading an event, kept free of UI so they can be tested.
/// macOS parity: <c>CalendarMeetingHeuristics</c>; the type labels are the ones the Windows picker uses.
/// </summary>
internal static class CalendarMeetingHeuristics
{
    public const string Interview = "Interview";
    public const string Presentation = "Presentation / Workshop";
    public const string Brainstorming = "Brainstorming / Ideation";
    public const string ClientCall = "Client / Support Call";
    public const string Meeting = "Business Meeting";

    // Checked in order. Interview wins: a "Client interview" is still an interview for the person asked.
    private static readonly (string Type, string[] Words)[] TypeKeywords = new (string Type, string[] Words)[]
    {
        (Interview, new[] { "interview", "phone screen", "recruiter screen", "technical screen",
            "onsite", "on-site", "hiring manager", "final round", "coding round", "system design round" }),
        (Presentation, new[] { "workshop", "webinar", "presentation", "all-hands", "all hands",
            "keynote", "training", "town hall", "demo day", "lecture" }),
        (Brainstorming, new[] { "brainstorm", "ideation", "idea jam", "whiteboard" }),
        (ClientCall, new[] { "client", "customer", "sales", "discovery call", "demo", "onboarding call",
            "support call", "renewal", "kickoff", "kick-off", "proposal" }),
        (Meeting, new[] { "sync", "standup", "stand-up", "1:1", "one-on-one", "planning", "retro",
            "review", "check-in", "check in", "catch up", "catch-up", "roadmap", "sprint" }),
    };

    internal static readonly HashSet<string> FreeMailDomains = new(StringComparer.OrdinalIgnoreCase)
    {
        "gmail.com", "googlemail.com", "outlook.com", "hotmail.com", "live.com", "msn.com",
        "yahoo.com", "ymail.com", "icloud.com", "me.com", "mac.com", "aol.com",
        "proton.me", "protonmail.com", "gmx.com", "zoho.com", "mail.com", "fastmail.com",
        // Calendar and conferencing services, not companies.
        "group.calendar.google.com", "resource.calendar.google.com", "zoom.us", "calendar.google.com",
    };

    /// <summary>How sure the rules are: a title keyword is firm, who is invited is only a hint.</summary>
    public enum Confidence { Title, Invitees, None }

    /// <summary>A confident guess from the title, else a weak one from who is invited, else null.</summary>
    public static string? MeetingType(CalendarMeeting meeting) => Guess(meeting).Type;

    public static (string? Type, Confidence Confidence) Guess(CalendarMeeting meeting)
    {
        var title = meeting.Title.ToLowerInvariant();
        foreach (var (type, words) in TypeKeywords)
            if (words.Any(w => title.Contains(w))) return (type, Confidence.Title);

        var others = meeting.Others.ToList();
        if (others.Count == 0) return (null, Confidence.None);
        var own = OwnDomain(meeting);
        var external = others.Select(a => DomainOf(a.Email))
            .Where(d => d is not null && !FreeMailDomains.Contains(d) && !string.Equals(d, own, StringComparison.OrdinalIgnoreCase));
        return (external.Any() ? ClientCall : Meeting, Confidence.Invitees);
    }

    /// <summary>The most common non-free, non-own email domain among the other attendees, as a company name.</summary>
    public static string? CompanyName(CalendarMeeting meeting)
    {
        var own = OwnDomain(meeting);
        var counts = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        foreach (var attendee in meeting.Others)
        {
            var domain = DomainOf(attendee.Email);
            if (domain is null || FreeMailDomains.Contains(domain) || string.Equals(domain, own, StringComparison.OrdinalIgnoreCase)) continue;
            counts[domain] = counts.GetValueOrDefault(domain) + 1;
        }
        // Ties break alphabetically so one event always gives one answer.
        var best = counts.OrderByDescending(p => p.Value).ThenBy(p => p.Key, StringComparer.Ordinal).FirstOrDefault();
        return best.Key is null ? null : DisplayName(best.Key);
    }

    internal static string? OwnDomain(CalendarMeeting meeting) =>
        meeting.Attendees.FirstOrDefault(a => a.IsCurrentUser) is { } self ? DomainOf(self.Email) : null;

    public static string? DomainOf(string email)
    {
        var address = email.Trim().ToLowerInvariant();
        if (address.StartsWith("mailto:", StringComparison.Ordinal)) address = address["mailto:".Length..];
        var at = address.LastIndexOf('@');
        if (at < 0) return null;
        var domain = address[(at + 1)..];
        return domain.Contains('.') ? domain : null;
    }

    /// <summary>"mail.acme-corp.co.uk" becomes "Acme Corp".</summary>
    internal static string? DisplayName(string domain)
    {
        var labels = domain.Split('.', StringSplitOptions.RemoveEmptyEntries);
        if (labels.Length < 2) return null;
        var secondLevel = new HashSet<string> { "co", "com", "org", "net", "ac", "gov", "edu" };
        var index = labels.Length - 2;
        if (labels.Length >= 3 && secondLevel.Contains(labels[^2]) && labels[^1].Length == 2) index = labels.Length - 3;
        var words = labels[index].Split(new[] { '-', '_' }, StringSplitOptions.RemoveEmptyEntries)
            .Select(w => char.ToUpperInvariant(w[0]) + w[1..]);
        var name = string.Join(' ', words);
        return name.Length == 0 ? null : name;
    }

    public static string? Conferencing(string text)
    {
        var lower = text.ToLowerInvariant();
        if (lower.Contains("zoom.us/") || lower.Contains("zoomgov.com/")) return "Zoom";
        if (lower.Contains("meet.google.com/")) return "Google Meet";
        if (lower.Contains("teams.microsoft.com/") || lower.Contains("teams.live.com/")) return "Microsoft Teams";
        if (lower.Contains("webex.com/")) return "Webex";
        return null;
    }

    /// <summary>A short, neutral name for the footer of a row.</summary>
    public static string KindLabel(string? type) => type switch
    {
        Interview => "Interview",
        Presentation => "Presentation",
        Brainstorming => "Brainstorm",
        ClientCall => "Client call",
        Meeting => "Team meeting",
        "Casual Conversation" => "Conversation",
        _ => "Meeting",
    };

    /// <summary>Everything Start applies. The agenda carries the title and who is invited.</summary>
    public static CalendarMeetingPrefill Prefill(CalendarMeeting meeting, string? resolvedType = null)
    {
        var names = meeting.Others.Take(6).Select(a => a.Name.Length == 0 ? a.Email : a.Name).ToList();
        var agenda = meeting.Title.Trim();
        if (names.Count > 0) agenda += (agenda.Length == 0 ? "With " : " — with ") + string.Join(", ", names);
        return new CalendarMeetingPrefill(resolvedType ?? MeetingType(meeting), CompanyName(meeting), agenda.Length == 0 ? null : agenda);
    }

    /// <summary>The profile the event would produce, applied in place; returns whether anything changed.</summary>
    public static bool Apply(CalendarMeetingPrefill prefill, UserProfileModel profile)
    {
        var changed = false;
        if (prefill.MeetingType is { } type && profile.MeetingType != type) { profile.MeetingType = type; changed = true; }
        if (MeetingModePolicy.IsInterview(profile.MeetingType))
        {
            // An interview's Target Company is the one field the user fills in for it.
            if (prefill.CompanyName is { } company && profile.CompanyName != company) { profile.CompanyName = company; changed = true; }
            return changed;
        }

        // Outside interviews the meeting-context block holds what is true of this meeting. The company
        // goes there, not into CompanyName: that field is only shown for interviews, so a value left in
        // it would reach the next meeting's prompt, and the next interview's, where nobody can see it.
        // An event with no outside company clears the last one for the same reason.
        var context = profile.MeetingContext ?? new MeetingContextData();
        var before = (context.Reference, context.Agenda);
        context.SetOtherPartyCompany(prefill.CompanyName);
        if (prefill.Agenda is { } agenda) context.Agenda = agenda.Length > 400 ? agenda[..400] : agenda;
        if ((context.Reference, context.Agenda) != before)
        {
            profile.MeetingContext = context;
            changed = true;
        }
        return changed;
    }
}

/// <summary>macOS parity: <c>CalendarMerge</c>. Two connected accounts can hold one invite.</summary>
internal static class CalendarMerge
{
    public static List<CalendarMeeting> Merge(IEnumerable<CalendarMeeting> meetings, int cap = 20)
    {
        var kept = new List<CalendarMeeting>();
        foreach (var candidate in meetings.OrderBy(m => m.Start))
            if (!kept.Any(k => IsSameMeeting(k, candidate))) kept.Add(candidate);
        return kept.Take(cap).ToList();
    }

    internal static bool IsSameMeeting(CalendarMeeting a, CalendarMeeting b) =>
        Math.Abs((a.Start - b.Start).TotalSeconds) < 60 && Fingerprint(a.Title) == Fingerprint(b.Title);

    private static string Fingerprint(string title) =>
        new(title.ToLowerInvariant().Where(char.IsLetterOrDigit).ToArray());
}

/// <summary>macOS parity: <c>CalendarDay</c>.</summary>
internal static class CalendarDay
{
    /// <summary>The server refuses a window over 48 h; stay inside it so a 25-hour DST day cannot tip a request over.</summary>
    internal static readonly TimeSpan MaxLookahead = TimeSpan.FromHours(47);

    /// <summary>From now to the end of tomorrow.</summary>
    public static (DateTimeOffset From, DateTimeOffset To) Window(DateTimeOffset now)
    {
        var local = now.ToLocalTime();
        var endOfTomorrow = new DateTimeOffset(local.Date.AddDays(2), TimeZoneInfo.Local.GetUtcOffset(local.Date.AddDays(2)));
        var end = endOfTomorrow < now + MaxLookahead ? endOfTomorrow : now + MaxLookahead;
        if (end < now.AddMinutes(1)) end = now.AddMinutes(1);
        return (now, end);
    }

    /// <summary>Today's remaining meetings and tomorrow's. A meeting that began yesterday and still runs counts as today's.</summary>
    public static (List<CalendarMeeting> Today, List<CalendarMeeting> Tomorrow) Partition(IEnumerable<CalendarMeeting> meetings, DateTimeOffset now)
    {
        var local = now.ToLocalTime();
        var tomorrowStart = new DateTimeOffset(local.Date.AddDays(1), TimeZoneInfo.Local.GetUtcOffset(local.Date.AddDays(1)));
        var dayAfterStart = new DateTimeOffset(local.Date.AddDays(2), TimeZoneInfo.Local.GetUtcOffset(local.Date.AddDays(2)));
        var sorted = meetings.OrderBy(m => m.Start).ToList();
        return (
            sorted.Where(m => m.End > now && m.Start < tomorrowStart).ToList(),
            sorted.Where(m => m.Start >= tomorrowStart && m.Start < dayAfterStart).ToList());
    }
}

internal enum TodayState { Loading, Meetings, Clear, Unavailable }

/// <summary>
/// What the Today list shows, decided in one place so the first moments after launch, an empty
/// day and a failed refresh can never be mixed up: before the first load, an empty list means
/// "not known yet", not "nothing on". macOS parity: <c>TodayContent</c>.
/// </summary>
internal static class TodayContent
{
    public static TodayState Resolve(IReadOnlyCollection<CalendarMeeting> today, bool hasLoaded, bool lastRefreshFailed)
    {
        if (today.Count > 0) return TodayState.Meetings;
        if (!hasLoaded) return lastRefreshFailed ? TodayState.Unavailable : TodayState.Loading;
        return TodayState.Clear;
    }
}

/// <summary>
/// Which calendar features need a paid plan. The list, Start and the reminder are free; reading the
/// meeting for you (its kind, the company and agenda put on your profile) is smart prep, for paid
/// plans. macOS parity: <c>CalendarSmartPrep</c>.
/// </summary>
internal static class CalendarSmartPrep
{
    /// <summary>Locked until the plan has loaded: before that the plan reads "free" for everyone.</summary>
    public static bool IsUnlocked(string planId, bool hasLoadedPlan) => hasLoadedPlan && planId != "free";

    public static bool IsUnlocked() =>
        IsUnlocked(SubscriptionService.Shared.PlanId, SubscriptionService.Shared.HasLoadedInitialData);
}
