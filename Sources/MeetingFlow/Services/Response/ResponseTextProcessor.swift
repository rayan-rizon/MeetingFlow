import Foundation
import MeetingFlowCore   // Shared Rust core — response post-processing

/// Encapsulates context to avoid string-heavy function signatures (Primitive Obsession).
struct ResponsePostProcessContext {
    let generatedText: String
    let turn: ConversationTurn
    let profile: UserProfile
    let priorResponse: String?
}

extension ResponseText {
    var trimmed: String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var loweredTrimmed: String {
        trimmed.lowercased()
    }

    var wordCount: Int {
        value.split(whereSeparator: { $0.isWhitespace }).count
    }
}

struct ResponseMinimumDepthRequest {
    let text: String
    let question: String
    let minWords: Int
}

struct ResponsePolicyFitRequest {
    let text: String
    let context: ResponsePostProcessContext
    let policy: AdaptiveResponsePolicy
}

struct ResponseFollowUpGroundingRequest {
    let text: String
    let priorResponse: String?
}

struct ClientCallPlainLanguageRequest {
    let text: String
    let question: String
}

/// Thin façade over the shared Rust core's response post-processing
/// (response_text_processor.rs) — identical on Windows.
struct ResponseTextProcessor {

    static func finalizeText(context: ResponsePostProcessContext) -> String {
        MeetingFlowCore.finalizeResponseText(
            generatedText: context.generatedText,
            turn: context.turn.toRust(),
            profile: context.profile.toRust(),
            priorResponse: context.priorResponse
        )
    }

    static func fitToPolicy(_ request: ResponsePolicyFitRequest) -> String {
        MeetingFlowCore.fitResponseToPolicy(
            text: request.text,
            turn: request.context.turn.toRust(),
            profile: request.context.profile.toRust(),
            policy: request.policy.toRust()
        )
    }

    static func truncateToLastCompleteSentence(_ text: ResponseText) -> String {
        MeetingFlowCore.truncateToLastCompleteSentence(text: text.value)
    }

    static func fallbackTextForInvalidOutput(turn: ConversationTurn) -> String {
        fallbackTextForInvalidOutput(turn: turn, profile: UserProfile(), priorResponse: nil)
    }

    static func fallbackTextForInvalidOutput(
        turn: ConversationTurn,
        profile: UserProfile,
        priorResponse: String?
    ) -> String {
        MeetingFlowCore.fallbackTextForInvalidOutput(
            turn: turn.toRust(),
            profile: profile.toRust(),
            priorResponse: priorResponse
        )
    }

    static func isInvalidGeneratedOutput(_ text: ResponseText) -> Bool {
        MeetingFlowCore.isInvalidGeneratedOutput(text: text.value)
    }

    static func isAmbiguousFollowUpQuestion(_ text: ResponseText) -> Bool {
        MeetingFlowCore.isAmbiguousFollowUpQuestion(text: text.value)
    }

    static func isClosingQuestion(_ text: ResponseText) -> Bool {
        MeetingFlowCore.isClosingQuestion(text: text.value)
    }

    static func ensureInterviewMinimumDepth(_ request: ResponseMinimumDepthRequest) -> String {
        MeetingFlowCore.ensureInterviewMinimumDepthText(
            text: request.text,
            question: request.question,
            minWords: UInt32(max(request.minWords, 0))
        )
    }

    static func ensureAmbiguousFollowUpGrounded(_ request: ResponseFollowUpGroundingRequest) -> String {
        MeetingFlowCore.ensureAmbiguousFollowUpGroundedText(
            text: request.text,
            priorResponse: request.priorResponse
        )
    }

    static func ensureClientCallClientFirst(_ text: ResponseText) -> String {
        MeetingFlowCore.ensureClientCallClientFirstText(text: text.value)
    }

    static func ensureClientCallPlainLanguage(_ request: ClientCallPlainLanguageRequest) -> String {
        MeetingFlowCore.ensureClientCallPlainLanguageText(
            text: request.text,
            question: request.question
        )
    }

    static func reframeClientCallOpening(_ text: ResponseText) -> String {
        MeetingFlowCore.reframeClientCallOpeningText(text: text.value)
    }
}
