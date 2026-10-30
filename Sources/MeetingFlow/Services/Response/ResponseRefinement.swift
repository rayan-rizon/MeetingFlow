import Foundation
import MeetingFlowCore   // Shared Rust core — refinement plan

/// Carries one answer through the shared core's refinement plan.
///
/// The core decides which gate gets the turn's retry and whether the result can
/// be shown (`response_refinement`). This type measures the facts only the app
/// can (the word tokenizer and the profile check) and runs the retry it asks for.
@MainActor
struct ResponseRefinement {
    let turn: ConversationTurn
    let profile: UserProfile
    let policy: AdaptiveResponsePolicy

    /// Spends the retry on the first gate that fails. Returns the text to carry
    /// forward, or nil when the answer must be withheld.
    func retryFailingGate(
        _ text: String,
        quality: ResponseQualityScore,
        canRetry: Bool,
        retry: @MainActor (QualityRetryFlags) async -> String?
    ) async -> String? {
        let plan = MeetingFlowCore.planRefinement(
            answer: answer(text, quality: quality),
            turn: refinementTurn,
            canRetry: canRetry
        )

        switch plan {
        case .proceed:
            return text
        case .withhold:
            AppLogger.ai.warning("Response quality too low and no retry left; withholding.")
            return nil
        case .retry(let gate, let flags):
            AppLogger.ai.warning("Response failed the \(String(describing: gate), privacy: .public) gate. Attempting quality retry.")
            let retried = await retry(flags).map {
                RefinementRetry(text: $0, hasProfileFactConflict: hasProfileFactConflict($0))
            }
            switch MeetingFlowCore.resolveRefinementRetry(
                gate: gate,
                original: text,
                retried: retried,
                turn: refinementTurn
            ) {
            case .keepOriginal:
                return text
            case .useRetried(let retriedText):
                return retriedText
            case .withhold:
                return nil
            }
        }
    }

    /// The trimmed text if it can be shown. A retry has already had its chance,
    /// so an answer that fails here is withheld.
    func deliverableText(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let quality = ResponseQualityValidator.validate(
            trimmed,
            question: turn.text,
            policy: policy,
            expectedLanguage: turn.expectedAnswerLanguage
        )

        switch MeetingFlowCore.refinementVerdict(answer: answer(trimmed, quality: quality), turn: refinementTurn) {
        case .deliver:
            return trimmed
        case .withhold(let reason):
            AppLogger.ai.warning("Final AI text withheld: \(String(describing: reason), privacy: .public).")
            return nil
        }
    }

    private var refinementTurn: RefinementTurn {
        RefinementTurn(
            question: turn.text,
            expectedLanguage: turn.expectedAnswerLanguage,
            meetingType: profile.meetingType.toRust(),
            utteranceIntent: turn.utteranceIntent.toRust(),
            questionCategory: turn.questionCategory.toRust(),
            band: policy.band.toRust(),
            minWords: UInt32(policy.minWords)
        )
    }

    private func answer(_ text: String, quality: ResponseQualityScore) -> RefinementAnswer {
        RefinementAnswer(
            text: text,
            quality: quality.toRust(),
            needsMoreDepth: ResponseManager.needsMoreResponseDepth(text, policy: policy),
            hasProfileFactConflict: hasProfileFactConflict(text)
        )
    }

    private func hasProfileFactConflict(_ text: String) -> Bool {
        ResponseQualityValidator.hasProfileFactConflict(
            responseText: text,
            question: turn.text,
            profile: profile,
            meetingText: ConversationContextManager.shared.humanGroundingContext
        )
    }
}
