import Foundation

/// Resuming a saved meeting, or starting again with the same client or company:
/// the saved notes become one "Last meeting:" line in the meeting context, then
/// the usual start check opens. The transcript itself is not carried over, so a
/// long history can never crowd out what is said now.
public enum MeetingResume {
    /// Characters of the note itself, label excluded.
    public static let noteLimit = 220

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d"
        return formatter
    }()

    /// "Nov 6: Scope review. Pricing agreed." Nil when the meeting left nothing to carry.
    public static func note(date: Date, title: String?, summary: [String]) -> String? {
        var parts: [String] = []
        let name = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { parts.append(sentence(name)) }
        for item in summary {
            let clean = item.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { parts.append(sentence(clean)) }
        }
        guard !parts.isEmpty else { return nil }
        let full = "\(dayFormatter.string(from: date)): " + parts.joined(separator: " ")
        guard full.count > noteLimit else { return full }
        var cut = String(full.prefix(noteLimit - 1))
        if let space = cut.lastIndex(of: " ") { cut = String(cut[..<space]) }
        return cut.trimmingCharacters(in: .whitespaces) + "…"
    }

    /// The profile a resumed meeting starts with. An interview has no meeting-context
    /// block (its résumé and job post already carry over), so it is left as it is.
    public static func profile(meetingType: MeetingType, note: String?, applying profile: UserProfile) -> UserProfile {
        var updated = profile
        if updated.meetingType != meetingType { updated.meetingType = meetingType }
        guard updated.meetingType != .interview else { return updated }
        let before = updated.meetingContext ?? MeetingContext()
        var context = before
        context.setLastMeeting(note)
        if context != before { updated.meetingContext = context }
        return updated
    }

    /// The profile for a new meeting with the same client or company: the same kind of meeting,
    /// the same company, and the last meeting's notes as context. The transcript is not carried
    /// over; that is what Resume is for.
    public static func profile(startingAgainWith meetingType: MeetingType, company: String?, note: String?, applying profile: UserProfile) -> UserProfile {
        var updated = profile
        updated.meetingType = meetingType
        let name = (company ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if meetingType == .interview {
            // An interview's company is its Target Company; the résumé and job post stay.
            if !name.isEmpty { updated.companyName = name }
            return updated
        }
        // Outside interviews the company lives in the meeting context. An unknown one clears the
        // last meeting's, so it cannot ride along into a different meeting.
        let before = updated.meetingContext ?? MeetingContext()
        var context = before
        context.setOtherPartyCompany(name.isEmpty ? nil : name)
        context.setLastMeeting(note)
        if context != before { updated.meetingContext = context }
        return updated
    }

    /// "Start Again with Acme", or just "Start Again".
    public static func startAgainTitle(company: String?) -> String {
        let name = (company ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Start Again" : "Start Again with \(name)"
    }

    /// Human turns carried onto the screen and into the AI's context when a meeting is
    /// resumed. The last ones only: the history is summarised past a point, and a very
    /// long one would crowd out what is said now.
    public static let humanTurnLimit = 80

    /// What a resumed meeting brings back: the last human turns, and the earlier answers,
    /// which are kept for the saved copy but are not put back in front of the model.
    public static func carryOver(from turns: [ConversationTurn], humanLimit: Int = humanTurnLimit) -> (human: [ConversationTurn], answers: [ConversationTurn]) {
        let sorted = turns.sorted { $0.timestamp < $1.timestamp }
        let human = sorted.filter { $0.speaker == .candidate || $0.speaker == .interviewer }
        return (Array(human.suffix(humanLimit)), sorted.filter { $0.speaker == .ai })
    }

    private static func sentence(_ text: String) -> String {
        guard let last = text.last else { return text }
        return ".!?…".contains(last) ? text : text + "."
    }
}
