import Foundation
import MeetingFlowCore

/// Separate from résumé/JD so changing a meeting mode never overwrites interview material.
public struct MeetingContext: Codable, Equatable, Hashable, Sendable {
    public var goal = ""
    public var agenda = ""
    public var reference = ""
    public var boundaries = ""

    public init() {}

    /// The line a calendar Start writes into Reference facts. That field is the one place
    /// outside interviews where the user can read and edit a meeting's facts, and the fixed
    /// label lets the next Start find and replace the line without touching their own notes.
    static let otherPartyCompanyLabel = "Other party's company: "
    private static let fieldLimit = 400

    /// The company a calendar event named for this meeting, if Start put one in Reference facts.
    public var otherPartyCompany: String? {
        let line = reference.split(separator: "\n", omittingEmptySubsequences: false)
            .first { $0.hasPrefix(Self.otherPartyCompanyLabel) }
        guard let line else { return nil }
        let name = line.dropFirst(Self.otherPartyCompanyLabel.count).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// Replaces the calendar's company line (nil removes it), first so the prompt's
    /// 400-character cut of the field keeps it, and leaves the user's other lines as they are.
    public mutating func setOtherPartyCompany(_ company: String?) {
        var lines = reference.isEmpty ? [] : reference.split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
            .filter { !$0.hasPrefix(Self.otherPartyCompanyLabel) }
        let name = (company ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty {
            lines.insert(Self.otherPartyCompanyLabel + String(name.prefix(AppConfig.promptCompanyNameMaxCharacters)), at: 0)
        }
        reference = String(lines.joined(separator: "\n").prefix(Self.fieldLimit))
    }

    /// The line "Resume" writes into Reference facts: what the last meeting with this
    /// person or company settled. Labelled like the company line so the next Resume
    /// replaces it and the user's own notes stay.
    static let lastMeetingLabel = "Last meeting: "

    public var lastMeeting: String? {
        let line = reference.split(separator: "\n", omittingEmptySubsequences: false)
            .first { $0.hasPrefix(Self.lastMeetingLabel) }
        guard let line else { return nil }
        let note = line.dropFirst(Self.lastMeetingLabel.count).trimmingCharacters(in: .whitespaces)
        return note.isEmpty ? nil : note
    }

    /// Replaces the last-meeting line (nil removes it). It goes right after the company
    /// line, so the prompt's 400-character cut of the field keeps both before the
    /// user's own lines, and it is capped so it can never push the company out.
    public mutating func setLastMeeting(_ note: String?) {
        var lines = reference.isEmpty ? [] : reference.split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
            .filter { !$0.hasPrefix(Self.lastMeetingLabel) }
        let text = (note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        if !text.isEmpty {
            let at = lines.first?.hasPrefix(Self.otherPartyCompanyLabel) == true ? 1 : 0
            lines.insert(Self.lastMeetingLabel + String(text.prefix(MeetingResume.noteLimit)), at: at)
        }
        reference = String(lines.joined(separator: "\n").prefix(Self.fieldLimit))
    }

    public var promptText: String {
        [("Goal", goal), ("Agenda", agenda), ("Reference facts", reference), ("Constraints", boundaries)]
            .filter { !$0.1.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { "\($0.0): \(String($0.1.prefix(400)))" }
            .joined(separator: "\n")
    }
}

public extension MeetingType {
    var contextTitle: String {
        switch self {
        case .clientCall: "Client context"
        case .presentation: "Presentation context"
        case .brainstorming: "Ideas and constraints"
        default: "Meeting context"
        }
    }

    var goalPlaceholder: String {
        switch self {
        case .clientCall: "e.g. Agree the project scope and next step"
        case .presentation: "e.g. Explain the proposal and answer audience questions"
        case .brainstorming: "e.g. Choose three ideas for the next experiment"
        default: "What should this conversation achieve?"
        }
    }

    var referencePlaceholder: String {
        switch self {
        case .clientCall: "Proposal, agreed pricing, scope and client facts…"
        case .presentation: "Slide notes, audience background and supporting facts…"
        default: "Project status, previous decisions and relevant facts…"
        }
    }
}

public extension UserProfile {
    /// Bound the mode context before crossing the shared-core prompt boundary.
    var effectiveExtraContext: String {
        // Quick facts come first so the 2,000-character instruction cap keeps them.
        MeetingFlowCore.profileAnswerContext(meetingContext: meetingContext?.promptText ?? "",
            extraContext: [quickFacts?.promptText ?? "", extraContext].filter { !$0.isEmpty }.joined(separator: "\n\n"),
            isInterview: meetingType == .interview)
    }
}
