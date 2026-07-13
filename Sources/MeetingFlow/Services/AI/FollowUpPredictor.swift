import Foundation
import MeetingFlowCore   // Shared Rust core — prediction rules and question tables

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

/// Predicts contextually relevant follow-up questions **from the candidate's
/// perspective**.
///
/// The full rule engine (context-aware generation, role/category fallbacks,
/// topic tables) lives in the shared Rust core (follow_up_predictor.rs);
/// this class is a thin façade that converts types.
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
