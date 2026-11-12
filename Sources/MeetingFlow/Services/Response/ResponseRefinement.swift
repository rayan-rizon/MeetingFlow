import Foundation
import MeetingFlowCore   // Shared Rust core — refinement plan

/// Carries one answer through the shared core's refinement plan.
///
/// The core decides which gate gets the turn's retry and whether the result can
/// be shown (`response_refinement`). This type measures the facts only the app
/// can (the word tokenizer and the profile check). AnswerLifecycle runs its plan.
@MainActor
struct ResponseRefinement {
    let turn: ConversationTurn
    let profile: UserProfile
    let policy: AdaptiveResponsePolicy
    let meetingText: String
    /// Words of this answer have reached the screen. Shown text is committed: the
    /// core only lets a profile-fact conflict or an unusable answer rewrite or
    /// remove it, and finishes it locally otherwise.
    let shownToUser: Bool

    init(turn: ConversationTurn, profile: UserProfile, policy: AdaptiveResponsePolicy,
         meetingText: String = "", shownToUser: Bool = false) {
        self.turn = turn
        self.profile = profile
        self.policy = policy
        self.meetingText = meetingText
        self.shownToUser = shownToUser
    }

    /// The trimmed text if it can be shown. A retry has already had its chance,
    /// so an answer that fails here is withheld.
    func deliverableText(_ text: String) -> String? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if shownToUser {
            trimmed = MeetingFlowCore.finishShownAnswer(text: trimmed, turn: refinementTurn)
        }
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
            #if DEBUG
            // Lets the live battery read what a quality gate held back.
            AppLogger.ai.info("DEBUG withheld for [\(turn.text, privacy: .public)] => \(trimmed, privacy: .public)")
            #endif
            return nil
        }
    }

    var refinementTurn: RefinementTurn {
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

    func answer(_ text: String, quality: ResponseQualityScore) -> RefinementAnswer {
        RefinementAnswer(
            text: text,
            quality: quality.toRust(),
            needsMoreDepth: ResponseManager.needsMoreResponseDepth(text, policy: policy),
            hasProfileFactConflict: hasProfileFactConflict(text),
            shownToUser: shownToUser
        )
    }

    func assess(_ text: String) -> RefinementAnswer {
        answer(text, quality: ResponseQualityValidator.validate(text, question: turn.text,
            policy: policy, expectedLanguage: turn.expectedAnswerLanguage))
    }

    func initialAnswer(_ text: String, timedOut: Bool, groundingContext: String, recentResponses: [String]) -> RefinementAnswer {
        var assessed = answer(text, quality: ResponseQualityValidator.validate(text, question: turn.text,
            policy: policy, expectedLanguage: turn.expectedAnswerLanguage, baseConfidence: timedOut ? 0.70 : 0.85))
        let coherence = ResponseQualityValidator.checkSessionCoherence(newResponse: text, previousResponses: recentResponses)
        if coherence > 0 { assessed.quality.coherencePenalty = coherence }
        assessed.quality.substancePenalty += MeetingFlowCore.groundingPenalty(responseText: text, contextText: groundingContext)
        return assessed
    }

    private func hasProfileFactConflict(_ text: String) -> Bool {
        ResponseQualityValidator.hasProfileFactConflict(
            responseText: text,
            question: turn.text,
            profile: profile,
            meetingText: meetingText
        )
    }
}
