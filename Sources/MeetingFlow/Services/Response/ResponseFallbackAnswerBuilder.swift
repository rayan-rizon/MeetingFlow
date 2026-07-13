import Foundation
import MeetingFlowCore   // Shared Rust core — fallback answer construction

struct ResponseFallbackContext {
    let turn: ConversationTurn
    let profile: UserProfile
    let priorResponse: String?
}

/// Thin façade over the shared core's fallback builder
/// (response_fallback.rs) — identical on Windows.
enum ResponseFallbackAnswerBuilder {
    static func answer(for context: ResponseFallbackContext) -> String {
        MeetingFlowCore.buildFallbackAnswer(
            turn: context.turn.toRust(),
            profile: context.profile.toRust(),
            priorResponse: context.priorResponse
        )
    }
}
