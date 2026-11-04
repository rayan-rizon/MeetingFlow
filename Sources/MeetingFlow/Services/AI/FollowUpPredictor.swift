import Foundation
import MeetingFlowCore   // Shared Rust core — compatibility API and wire types

// MARK: - FollowUpPredictor

public struct SilenceSuggestion: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable {
        case question
        case reply
        case clarification
    }

    public let text: String
    public let kind: Kind

    public init(text: String, kind: Kind) {
        self.text = text
        self.kind = kind
    }
}

/// Compatibility facade for callers of the former local predictor.
/// The shared core abstains: live suggestions come from AI generation in
/// `PrefetchManager`, with a second model on failure and no canned fallback.
public final class FollowUpPredictor: Sendable {

    // MARK: - Singleton

    public static let shared = FollowUpPredictor()
    private init() {}

    // MARK: - Public API

    /// Predict the top follow-up questions a candidate might ask.
    public func predict(
        category: QuestionCategory,
        history: [ConversationTurn] = [],
        role: String = "Software Engineer",
        meetingType: MeetingType = .interview,
        maxResults: Int = AppConfig.prefetchMaxConcurrent
    ) -> [String] {
        let snapshot = FollowUpContextAnalyzer.snapshot(from: history)
        return predict(
            snapshot: snapshot,
            categoryHint: category,
            role: role,
            meetingType: meetingType,
            maxResults: maxResults
        )
    }

    public func predict(
        snapshot: FollowUpContextSnapshot,
        categoryHint: QuestionCategory? = nil,
        role: String = "Software Engineer",
        meetingType: MeetingType = .interview,
        maxResults: Int = AppConfig.prefetchMaxConcurrent
    ) -> [String] {
        MeetingFlowCore.predictFollowUps(
            snapshot: snapshot.toRust(),
            categoryHint: categoryHint?.toRust(),
            role: role,
            meetingType: meetingType.toRust(),
            maxResults: UInt32(max(maxResults, 0))
        )
    }

    public func predictSilenceSuggestions(
        snapshot: FollowUpContextSnapshot,
        role: String = "Software Engineer",
        meetingType: MeetingType = .interview,
        maxResults: Int = AppConfig.prefetchMaxConcurrent
    ) -> [SilenceSuggestion] {
        MeetingFlowCore.predictSilenceSuggestions(
            snapshot: snapshot.toRust(),
            role: role,
            meetingType: meetingType.toRust(),
            maxResults: UInt32(max(maxResults, 0))
        ).map { $0.toSwift() }
    }
}
