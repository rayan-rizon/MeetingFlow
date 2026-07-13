import Foundation
import MeetingFlowCore   // Shared Rust core — snapshot analysis pipeline

public struct FollowUpContextSnapshot: Sendable, Hashable {
    public enum Direction: String, Sendable {
        case interviewerLed
        case candidateLed
        case mixed
        case unknown
    }

    public enum Intent: String, Sendable, Hashable {
        case timeline
        case status
        case response
        case planning
        case priority
        case team
        case technical
        case growth
        case general
    }

    public let recentTurns: [ConversationTurn]
    public let focusTurn: ConversationTurn?
    public let previousTurn: ConversationTurn?
    public let direction: Direction
    public let anchorTerms: [String]
    public let intents: Set<Intent>
    public let fingerprint: String

    public var categoryHint: QuestionCategory {
        focusTurn?.questionCategory ?? previousTurn?.questionCategory ?? .unknown
    }

    public var hasCandidateParticipation: Bool {
        recentTurns.contains { $0.speaker == .candidate && $0.isUsable }
    }

    public var isThin: Bool {
        recentTurns.count < 2 && anchorTerms.isEmpty
    }
}

public enum FollowUpContextAnalyzer {
    /// The analysis pipeline (turn filtering, anchors, intents, fingerprint)
    /// lives in the shared Rust core (follow_up_context.rs); this wrapper only
    /// converts types.
    public static func snapshot(
        from history: [ConversationTurn],
        maxTurns: Int = AppConfig.followUpContextTurns
    ) -> FollowUpContextSnapshot {
        MeetingFlowCore.buildFollowUpSnapshot(
            history: history.map { $0.toRust() },
            maxTurns: UInt32(max(maxTurns, 0))
        ).toSwift()
    }
}
