import Foundation

/// Separate from résumé/JD so changing a meeting mode never overwrites interview material.
public struct MeetingContext: Codable, Equatable, Hashable, Sendable {
    public var goal = ""
    public var agenda = ""
    public var reference = ""
    public var boundaries = ""

    public init() {}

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
        guard meetingType != .interview else { return extraContext }
        return [meetingContext?.promptText ?? "", String(extraContext.prefix(300))]
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}
