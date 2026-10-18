import Foundation

/// One calendar event, reduced to what Meeting Flow uses. Built from EventKit
/// on this Mac; nothing here leaves the device.
public struct CalendarMeeting: Identifiable, Equatable, Sendable {
    public struct Attendee: Equatable, Sendable {
        public var name: String
        public var email: String
        public var isCurrentUser: Bool

        public init(name: String, email: String, isCurrentUser: Bool = false) {
            self.name = name
            self.email = email
            self.isCurrentUser = isCurrentUser
        }
    }

    public enum Conferencing: String, Equatable, Sendable {
        case zoom = "Zoom"
        case googleMeet = "Google Meet"
        case teams = "Microsoft Teams"
        case webex = "Webex"
    }

    /// Where the event came from. The Mac's own calendars are read through
    /// EventKit; Google and Outlook accounts connected in Meeting Flow come
    /// through the server.
    public enum Source: String, Equatable, Sendable {
        case device, google, microsoft

        public var label: String {
            switch self {
            case .device: "This Mac"
            case .google: "Google Calendar"
            case .microsoft: "Outlook"
            }
        }
    }

    public let id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var attendees: [Attendee]
    public var notes: String
    public var location: String
    public var calendarName: String
    public var source: Source

    public init(
        id: String,
        title: String,
        start: Date,
        end: Date,
        attendees: [Attendee] = [],
        notes: String = "",
        location: String = "",
        calendarName: String = "",
        source: Source = .device
    ) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.attendees = attendees
        self.notes = notes
        self.location = location
        self.calendarName = calendarName
        self.source = source
    }

    public var conferencing: Conferencing? {
        CalendarMeetingHeuristics.conferencing(in: [location, notes].joined(separator: " "))
    }

    public var others: [Attendee] { attendees.filter { !$0.isCurrentUser } }
}

/// What Start should apply to the active profile for one event. `nil` fields
/// mean "no confident guess — leave whatever the profile already has".
public struct CalendarMeetingPrefill: Equatable, Sendable {
    public var meetingType: MeetingType?
    public var companyName: String?
    public var agenda: String?
}

/// Pure rules for reading an event. Kept free of EventKit so they can be
/// tested, and so the same rules can move into the shared core when Windows
/// gets its calendar.
public enum CalendarMeetingHeuristics {
    // MARK: Meeting type

    /// Keyword tables, checked in order. Interview wins over everything else:
    /// a "Client interview" is still an interview for the person being asked.
    private static let typeKeywords: [(MeetingType, [String])] = [
        (.interview, ["interview", "phone screen", "recruiter screen", "technical screen",
                      "onsite", "on-site", "hiring manager", "final round", "coding round", "system design round"]),
        (.presentation, ["workshop", "webinar", "presentation", "all-hands", "all hands",
                         "keynote", "training", "town hall", "demo day", "lecture"]),
        (.brainstorming, ["brainstorm", "ideation", "idea jam", "whiteboard"]),
        (.clientCall, ["client", "customer", "sales", "discovery call", "demo", "onboarding call",
                       "support call", "renewal", "kickoff", "kick-off", "proposal"]),
        (.meeting, ["sync", "standup", "stand-up", "1:1", "one-on-one", "planning", "retro",
                    "review", "check-in", "check in", "catch up", "catch-up", "roadmap", "sprint"])
    ]

    /// How sure the rules are. A title keyword is a firm answer; who is invited
    /// is only a hint, and no signal at all says nothing about the kind.
    public enum Confidence: Equatable, Sendable { case title, invitees, none }

    /// A confident guess from the title, else a weak one from who is invited,
    /// else `nil`. A lone event with nobody invited says nothing about its kind.
    public static func meetingType(for meeting: CalendarMeeting) -> MeetingType? {
        guess(for: meeting).type
    }

    public static func guess(for meeting: CalendarMeeting) -> (type: MeetingType?, confidence: Confidence) {
        let title = meeting.title.lowercased()
        for (type, words) in typeKeywords where words.contains(where: { title.contains($0) }) {
            return (type, .title)
        }
        let others = meeting.others
        guard !others.isEmpty else { return (nil, .none) }
        let own = ownDomain(of: meeting)
        let externalDomains = others.compactMap { domain(of: $0.email) }
            .filter { !isFreeMailDomain($0) && $0 != own }
        return (externalDomains.isEmpty ? .meeting : .clientCall, .invitees)
    }

    // MARK: Company

    /// The most common non-free, non-own email domain among the other
    /// attendees, shown as a company name ("acme-corp.com" → "Acme Corp").
    public static func companyName(for meeting: CalendarMeeting) -> String? {
        let own = ownDomain(of: meeting)
        var counts: [String: Int] = [:]
        for attendee in meeting.others {
            guard let domain = domain(of: attendee.email),
                  !isFreeMailDomain(domain), domain != own else { continue }
            counts[domain, default: 0] += 1
        }
        // Ties break alphabetically so the same event always gives one answer.
        guard let best = counts.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key else { return nil }
        return displayName(forDomain: best)
    }

    /// The calendar owner's own company domain, read from their own entry in
    /// the invite, so colleagues are never mistaken for the other side.
    static func ownDomain(of meeting: CalendarMeeting) -> String? {
        meeting.attendees.first(where: \.isCurrentUser).flatMap { domain(of: $0.email) }
    }

    public static func domain(of email: String) -> String? {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let address = trimmed.hasPrefix("mailto:") ? String(trimmed.dropFirst("mailto:".count)) : trimmed
        guard let at = address.lastIndex(of: "@") else { return nil }
        let domain = String(address[address.index(after: at)...])
        return domain.contains(".") ? domain : nil
    }

    static let freeMailDomains: Set<String> = [
        "gmail.com", "googlemail.com", "outlook.com", "hotmail.com", "live.com", "msn.com",
        "yahoo.com", "ymail.com", "icloud.com", "me.com", "mac.com", "aol.com",
        "proton.me", "protonmail.com", "gmx.com", "zoho.com", "mail.com", "fastmail.com"
    ]

    /// Domains that belong to a calendar or conferencing service rather than to
    /// a company: invites often carry these as resources or group addresses.
    private static let serviceDomains: Set<String> = [
        "group.calendar.google.com", "resource.calendar.google.com",
        "zoom.us", "calendar.google.com"
    ]

    static func isFreeMailDomain(_ domain: String) -> Bool {
        freeMailDomains.contains(domain) || serviceDomains.contains(domain)
    }

    /// "mail.acme-corp.co.uk" → "Acme Corp". Takes the label before the public
    /// suffix; the second-level suffixes below cover the common country forms.
    static func displayName(forDomain domain: String) -> String? {
        let labels = domain.split(separator: ".").map(String.init)
        guard labels.count >= 2 else { return nil }
        let secondLevel: Set<String> = ["co", "com", "org", "net", "ac", "gov", "edu"]
        var index = labels.count - 2
        if labels.count >= 3, secondLevel.contains(labels[labels.count - 2]), labels[labels.count - 1].count == 2 {
            index = labels.count - 3
        }
        let words = labels[index]
            .split(whereSeparator: { $0 == "-" || $0 == "_" })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
        let name = words.joined(separator: " ")
        return name.isEmpty ? nil : name
    }

    // MARK: Conferencing link

    public static func conferencing(in text: String) -> CalendarMeeting.Conferencing? {
        let lower = text.lowercased()
        if lower.contains("zoom.us/") || lower.contains("zoomgov.com/") { return .zoom }
        if lower.contains("meet.google.com/") { return .googleMeet }
        if lower.contains("teams.microsoft.com/") || lower.contains("teams.live.com/") { return .teams }
        if lower.contains("webex.com/") { return .webex }
        return nil
    }

    // MARK: Prefill

    /// Everything Start applies. The agenda carries the title and who is
    /// invited, so the answers know what the call is about without the user
    /// typing it; it is only used for non-interview types, where the profile
    /// has a meeting-context block for it.
    public static func prefill(for meeting: CalendarMeeting, type resolvedType: MeetingType? = nil) -> CalendarMeetingPrefill {
        // `resolvedType` lets the optional AI answer replace a weak guess.
        let type = resolvedType ?? meetingType(for: meeting)
        let names = meeting.others.prefix(6).map { $0.name.isEmpty ? $0.email : $0.name }
        var agenda = meeting.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !names.isEmpty {
            agenda += (agenda.isEmpty ? "With " : " — with ") + names.joined(separator: ", ")
        }
        return CalendarMeetingPrefill(
            meetingType: type,
            companyName: companyName(for: meeting),
            agenda: agenda.isEmpty ? nil : agenda
        )
    }
}
