import Foundation

public extension MeetingType {
    /// The short name history uses for a kind of meeting.
    var historyLabel: String {
        switch self {
        case .interview: "Interview"
        case .meeting: "Team meeting"
        case .clientCall: "Client call"
        case .presentation: "Presentation"
        case .casual: "Conversation"
        case .brainstorming: "Brainstorm"
        case .unknown: "Meeting"
        }
    }
}

/// How a saved meeting is named: what it was about when there are notes, else what kind
/// of meeting it was and who it was with.
public enum MeetingTitle {
    /// "Client call · Acme", or just "Client call". A nil type is a session saved before the
    /// type was recorded, which was an interview.
    public static func context(type: MeetingType?, company: String?) -> String {
        let kind = (type ?? .interview).historyLabel
        let name = (company ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? kind : "\(kind) · \(name)"
    }

    /// The company a meeting was with: an interview's target company, else the other party
    /// the calendar named. Nil when neither is known.
    public static func company(for profile: UserProfile) -> String? {
        let raw = profile.meetingType == .interview ? profile.companyName : (profile.meetingContext?.otherPartyCompany ?? "")
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
}
