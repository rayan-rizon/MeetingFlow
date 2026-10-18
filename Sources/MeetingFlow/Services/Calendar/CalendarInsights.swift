import Foundation

/// Will the credits left last for the whole meeting? Answered before it
/// starts, from the event's booked length, so a top-up happens at the desk
/// instead of mid-call.
public enum CalendarCreditCheck {
    public enum Result: Equatable, Sendable {
        /// Nothing to warn about: enough credits, an unlimited plan, or an
        /// on-device engine that costs no credits to transcribe.
        case enough
        /// The balance covers `coversMinutes` of a `needsMinutes` meeting.
        case short(coversMinutes: Int, needsMinutes: Int)
    }

    /// A booked length past this is a placeholder (an all-day hold), not a call.
    static let maxPlannedMinutes = 240.0

    public static func check(
        meetingMinutes: Double,
        creditsRemaining: Double?,
        engine: TranscriptionEngine
    ) -> Result {
        guard let remaining = creditsRemaining,
              let covers = MeetingCreditEstimate.minutes(credits: remaining, engine: engine) else { return .enough }
        let needs = min(max(meetingMinutes, 0), maxPlannedMinutes)
        guard needs > 0, covers < needs else { return .enough }
        return .short(coversMinutes: Int(covers.rounded(.down)), needsMinutes: Int(needs.rounded()))
    }

    public static func check(for meeting: CalendarMeeting, creditsRemaining: Double?, engine: TranscriptionEngine) -> Result {
        check(
            meetingMinutes: meeting.end.timeIntervalSince(meeting.start) / 60,
            creditsRemaining: creditsRemaining,
            engine: engine
        )
    }
}

/// When to nudge about an upcoming meeting, and what to say.
public enum CalendarReminder {
    /// Shown from this long before the start…
    public static let leadTime: TimeInterval = 5 * 60
    /// …until this long after it, in case the user is late to press Start.
    public static let graceAfterStart: TimeInterval = 10 * 60

    /// The earliest meeting inside the window that has not been dismissed.
    public static func next(
        in meetings: [CalendarMeeting],
        now: Date,
        dismissed: Set<String>
    ) -> CalendarMeeting? {
        meetings
            .filter { meeting in
                let untilStart = meeting.start.timeIntervalSince(now)
                return !dismissed.contains(meeting.id)
                    && untilStart <= leadTime
                    && -untilStart <= graceAfterStart
                    && meeting.end > now
            }
            .min { $0.start < $1.start }
    }

    public static func message(for meeting: CalendarMeeting, now: Date) -> String {
        let title = meeting.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = title.isEmpty ? "Your meeting" : "“\(title.count > 48 ? String(title.prefix(47)) + "…" : title)”"
        let untilStart = meeting.start.timeIntervalSince(now)
        if untilStart > 60 {
            let minutes = Int((untilStart / 60).rounded(.up))
            return "\(name) starts in \(minutes) min."
        }
        if untilStart > -60 { return "\(name) is starting now." }
        let late = Int((-untilStart / 60).rounded(.down))
        return "\(name) started \(late) min ago."
    }
}

/// Which day a meeting belongs to, and how far ahead the apps look.
public enum CalendarDay {
    /// The server refuses a window longer than 48 h; stay a little inside it so
    /// a 25-hour daylight-saving day cannot tip a request over.
    static let maxLookahead: TimeInterval = 47 * 3_600

    /// From now to the end of tomorrow: enough to say what is next when today
    /// is done, without reading further into anyone's calendar.
    public static func window(now: Date, calendar: Calendar = .current) -> DateInterval {
        let startOfToday = calendar.startOfDay(for: now)
        let endOfTomorrow = calendar.date(byAdding: .day, value: 2, to: startOfToday) ?? now.addingTimeInterval(maxLookahead)
        let end = min(endOfTomorrow, now.addingTimeInterval(maxLookahead))
        return DateInterval(start: now, end: max(end, now.addingTimeInterval(60)))
    }

    /// Today's remaining meetings and tomorrow's. A meeting that began yesterday
    /// and is still running counts as today's.
    public static func partition(
        _ meetings: [CalendarMeeting], now: Date, calendar: Calendar = .current
    ) -> (today: [CalendarMeeting], tomorrow: [CalendarMeeting]) {
        let startOfToday = calendar.startOfDay(for: now)
        guard let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday),
              let startOfDayAfter = calendar.date(byAdding: .day, value: 2, to: startOfToday) else { return (meetings, []) }
        let sorted = meetings.sorted { $0.start < $1.start }
        return (
            sorted.filter { $0.end > now && $0.start < startOfTomorrow },
            sorted.filter { $0.start >= startOfTomorrow && $0.start < startOfDayAfter }
        )
    }
}

/// What the Today strip shows. Decided in one place so the first moments after
/// launch, an empty day and a failed refresh can never be mixed up: before the
/// first load finishes, an empty list means "not known yet", not "nothing on".
public enum TodayContent: Equatable {
    /// The first load is still running.
    case loading
    /// There are meetings left today.
    case meetings
    /// Nothing left today; `next` is tomorrow's first meeting, when there is one.
    case clear(next: CalendarMeeting?)
    /// Nothing could be loaded, and nothing was ever loaded.
    case unavailable

    public static func resolve(
        today: [CalendarMeeting], tomorrow: [CalendarMeeting], hasLoaded: Bool, lastRefreshFailed: Bool
    ) -> TodayContent {
        if !today.isEmpty { return .meetings }
        if !hasLoaded { return lastRefreshFailed ? .unavailable : .loading }
        return .clear(next: tomorrow.first)
    }
}

/// Which calendar features need a paid plan. The list, Start and the 5-minute
/// reminder are free for everyone; reading the meeting for you (its kind, the
/// company, the agenda put on your profile) and the credit warning are smart
/// prep, for paid plans.
public enum CalendarSmartPrep {
    /// Locked until the plan has loaded: before that the plan reads "free" for
    /// everyone, which would flash the free layout at paying users.
    public static func isUnlocked(planId: String, hasLoadedPlan: Bool) -> Bool {
        hasLoadedPlan && planId != "free"
    }
}
