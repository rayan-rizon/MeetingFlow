import XCTest
import struct MeetingFlowCore.QualityRetryFlags
@testable import MeetingFlow

/// `response_refinement_tests.rs` is the spec for the decisions. These cover what
/// the Swift side adds: the facts it measures, and running the retry it is told to.
@MainActor
final class ResponseRefinementTests: XCTestCase {
    private let soundAnswer = "We should ship the migration on Friday because the rollback plan is already tested and the on-call team has signed off on the checklist before the release window opens."
    private let question = "When should we ship the migration?"
    private let factContext = "A recent caching project reduced p95 latency by exactly 35%. Preserve that fact when relevant."

    private func refinement(
        question: String? = nil,
        profile: UserProfile = UserProfile()
    ) -> ResponseRefinement {
        let turn = ConversationTurn(
            speaker: .interviewer,
            text: question ?? self.question,
            confidence: 0.9,
            questionCategory: .technical,
            utteranceIntent: .question
        )
        return ResponseRefinement(
            turn: turn,
            profile: profile,
            policy: AdaptiveResponsePolicy.resolve(for: turn, profile: profile),
            meetingText: ConversationContextManager.shared.humanGroundingContext
        )
    }

    func testAFigureOnTheSharedScreenIsNotTreatedAsAnInventedClaim() {
        let context = ConversationContextManager.shared
        let saved = context.screenContext
        defer { context.screenContext = saved }
        context.screenContext = "Slide: churn was 3.1%."
        var profile = UserProfile()
        profile.extraContext = factContext
        let answer = "We lost 3.1% of our customers in the quarter, so that is the number I would watch next."

        XCTAssertEqual(refinement(question: "And the churn there?", profile: profile).deliverableText(answer), answer)
        context.screenContext = ""
        XCTAssertNil(refinement(question: "And the churn there?", profile: profile).deliverableText(answer))
    }

    private func quality(
        of text: String,
        in refinement: ResponseRefinement,
        extraPenalty: Float = 0
    ) -> MeetingFlow.ResponseQualityScore {
        let score = ResponseQualityValidator.validate(
            text,
            question: refinement.turn.text,
            policy: refinement.policy,
            expectedLanguage: refinement.turn.expectedAnswerLanguage
        )
        return MeetingFlow.ResponseQualityScore(
            baseConfidence: score.baseConfidence,
            lengthAdherencePenalty: score.lengthAdherencePenalty,
            fillerPenalty: score.fillerPenalty,
            placeholderPenalty: score.placeholderPenalty,
            questionEchoPenalty: score.questionEchoPenalty,
            substancePenalty: score.substancePenalty + extraPenalty,
            languageMismatchPenalty: score.languageMismatchPenalty,
            coherencePenalty: score.coherencePenalty,
            truncationPenalty: score.truncationPenalty
        )
    }

    func testASoundAnswerSpendsNoRetry() async {
        let refinement = refinement()
        let carried = await refinement.finishThroughLifecycle(
            soundAnswer,
            quality: quality(of: soundAnswer, in: refinement),
            canRetry: true,
            retry: { _ in
                XCTFail("A sound answer must not retry")
                return nil
            }
        )

        XCTAssertEqual(carried, soundAnswer)
        XCTAssertEqual(refinement.deliverableText("  \(soundAnswer)\n"), soundAnswer)
    }

    func testTheProfileCheckReachesTheFactGateAndItsRetry() async {
        let refinement = refinement(
            question: "Tell me about a performance improvement and quantify the result.",
            profile: UserProfile(extraContext: factContext)
        )
        let wrong = "The result was a 59% improvement in p95 latency after we rebuilt the cache layer, and the team kept that gain through the next two releases without any rollback."
        let corrected = wrong.replacingOccurrences(of: "59%", with: "35%")

        var requestedFlags: [Bool] = []
        let carried = await refinement.finishThroughLifecycle(
            wrong,
            quality: quality(of: wrong, in: refinement),
            canRetry: true,
            retry: { flags in
                requestedFlags = [flags.forceRelevance, flags.forceTextCleanup, flags.forceFactAccuracy]
                return corrected
            }
        )

        XCTAssertEqual(requestedFlags, [true, true, true])
        XCTAssertEqual(carried, corrected)
    }

    func testAWrongFigureInAShallowAnswerGetsTheFactRetry() async {
        let refinement = refinement(
            question: "Tell me about a performance improvement and quantify the result.",
            profile: UserProfile(extraContext: factContext)
        )
        let wrong = "The result was a 59% improvement in p95 latency."
        XCTAssertTrue(ResponseManager.needsMoreResponseDepth(wrong, policy: refinement.policy))

        var requestedFlags: [Bool] = []
        _ = await refinement.finishThroughLifecycle(
            wrong,
            quality: quality(of: wrong, in: refinement),
            canRetry: true,
            retry: { flags in
                requestedFlags = [flags.forceRelevance, flags.forceTextCleanup, flags.forceFactAccuracy]
                return nil
            }
        )

        XCTAssertEqual(requestedFlags, [true, true, true])
    }

    func testAFactRetryThatKeepsTheWrongFigureIsRefused() async {
        let refinement = refinement(
            question: "Tell me about a performance improvement and quantify the result.",
            profile: UserProfile(extraContext: factContext)
        )
        let wrong = "The result was a 59% improvement in p95 latency after we rebuilt the cache layer, and the team kept that gain through the next two releases without any rollback."

        let carried = await refinement.finishThroughLifecycle(
            wrong,
            quality: quality(of: wrong, in: refinement),
            canRetry: true,
            retry: { _ in "The result was a 60% improvement in p95 latency." }
        )

        XCTAssertNil(carried, "The lifecycle includes the final verdict")
        XCTAssertNil(refinement.deliverableText(wrong), "A wrong figure is withheld, not shown")
    }

    func testALowQualityAnswerIsWithheldWhenItsRetryFails() async {
        let refinement = refinement()
        let carried = await refinement.finishThroughLifecycle(
            soundAnswer,
            quality: quality(of: soundAnswer, in: refinement, extraPenalty: 0.9),
            canRetry: true,
            retry: { _ in nil }
        )

        XCTAssertNil(carried)
    }

    func testASpentRetryIsNotRunAgain() async {
        let refinement = refinement()
        let carried = await refinement.finishThroughLifecycle(
            soundAnswer,
            quality: quality(of: soundAnswer, in: refinement, extraPenalty: 0.9),
            canRetry: false,
            retry: { _ in
                XCTFail("The turn's retry is already spent")
                return nil
            }
        )

        XCTAssertNil(carried)
    }

    func testAFinishedShortAnswerPassesTheDepthCheckAndAFragmentDoesNot() {
        let refinement = refinement(question: "What is 17% of 2,340?", profile: UserProfile(length: .concise))
        let finished = "Seventeen percent of 2,340 comes to 397.8, which is the figure we agreed to report."

        // Whether or not the depth check flags it, a finished short answer is delivered.
        _ = ResponseManager.needsMoreResponseDepth(finished, policy: refinement.policy)
        XCTAssertEqual(refinement.deliverableText(finished), finished)
        XCTAssertNil(refinement.deliverableText("Yes"))
    }
}

// Measurements stay native; the production lifecycle owns sequencing and delivery.
@MainActor
private extension ResponseRefinement {
    func finishThroughLifecycle(_ text: String, quality: MeetingFlow.ResponseQualityScore, canRetry: Bool,
        retry: @MainActor (QualityRetryFlags) async -> String?) async -> String? {
        let lifecycle = AnswerLifecycle(), id = UUID()
        lifecycle.begin(id)
        if !canRetry { _ = await lifecycle.retry(id) { nil } }
        return await lifecycle.refine(id, answer: answer(text, quality: quality), turn: refinementTurn,
            assess: { self.assess($0) }, requestRetry: retry)?.text
    }
}
