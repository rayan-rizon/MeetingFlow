import XCTest
import MeetingFlowCore
@testable import MeetingFlow

/// Text the user has been shown is committed: it may be finished or trimmed, never
/// rewritten or removed, unless it contradicts their profile or is not a usable
/// answer. `response_refinement_tests.rs` is the spec for the decisions; these
/// cover the Swift side: that the lifecycle honours them, that "shown" comes from
/// what the stream really put on screen, and that the whole flow spends the
/// requests it should.
@MainActor
final class ShownAnswerCommitmentTests: XCTestCase {
    private let sound = "We should ship the migration on Friday because the rollback plan is already tested and the on-call team has signed off on the checklist before the release window opens."
    private let turn = RefinementTurn(
        question: "When should we ship the migration?", expectedLanguage: "en", meetingType: .businessMeeting,
        utteranceIntent: .question, questionCategory: .technical, band: .standard, minWords: 20)

    private func quality(substance: Float = 0) -> MeetingFlowCore.ResponseQualityScore {
        MeetingFlowCore.ResponseQualityScore(baseConfidence: 0.85, lengthAdherencePenalty: 0,
            fillerPenalty: 0, placeholderPenalty: 0, questionEchoPenalty: 0, substancePenalty: substance,
            languageMismatchPenalty: 0, coherencePenalty: 0, truncationPenalty: 0)
    }

    private func answer(_ text: String, turn: RefinementTurn? = nil, shown: Bool, deep: Bool = false,
                        conflict: Bool = false, substance: Float = 0) -> RefinementAnswer {
        RefinementAnswer(text: text, quality: quality(substance: substance), needsMoreDepth: deep,
                         hasProfileFactConflict: conflict, shownToUser: shown)
    }

    /// Runs the lifecycle and reports the delivered text and how many retries it asked for.
    private func refine(_ input: RefinementAnswer, turn: RefinementTurn? = nil,
                        retry: String? = nil) async -> (text: String?, retries: Int) {
        let lifecycle = AnswerLifecycle(), id = UUID()
        lifecycle.begin(id)
        var retries = 0
        let result = await lifecycle.refine(id, answer: input, turn: turn ?? self.turn,
            assess: { text in
                // The app measures the facts again on what it was given.
                self.answer(text, shown: input.shownToUser, conflict: text.contains("59%"))
            },
            requestRetry: { _ in retries += 1; return retry })
        return (result?.text, retries)
    }

    // MARK: The lifecycle

    func testAShownAnswerFailingOnlyAStyleGateAsksTheModelForNothingMore() async {
        let vague = RefinementTurn(question: "what about that?", expectedLanguage: "en", meetingType: .businessMeeting,
            utteranceIntent: .question, questionCategory: .technical, band: .standard, minWords: 20)
        let styles: [(String, RefinementAnswer, RefinementTurn?)] = [
            ("shallow", answer(sound, shown: true, deep: true), nil),
            ("off topic", answer("Sure, sounds good", shown: true), nil),
            ("ambiguous follow-up", answer("The Friday release still fits.", shown: true), vague),
        ]
        for (name, shownAnswer, styleTurn) in styles {
            let result = await refine(shownAnswer, turn: styleTurn, retry: "A completely different rewrite of the answer.")
            XCTAssertEqual(result.retries, 0, "\(name): shown text is not rewritten for style")
            XCTAssertEqual(result.text, shownAnswer.text, "\(name): and it is not withheld either")

            var unseen = shownAnswer
            unseen.shownToUser = false
            let before = await refine(unseen, turn: styleTurn, retry: "A completely different rewrite of the answer.")
            XCTAssertEqual(before.retries, 1, "\(name): nothing shown, so the retry runs as it always did")
        }
    }

    func testAShownAnswerThatContradictsTheProfileStillGetsTheRetryAndAFailedOneIsWithheld() async {
        let wrong = "The migration reduced incidents by 59% because we tested the rollback plan and checked every release window with the team before we committed."
        let fixed = "The migration reduced incidents by 35% because we tested the rollback plan and checked every release window with the team before we committed."

        let repaired = await refine(answer(wrong, shown: true, conflict: true), retry: fixed)
        XCTAssertEqual(repaired.retries, 1)
        XCTAssertEqual(repaired.text, fixed)

        let kept = await refine(answer(wrong, shown: true, conflict: true), retry: wrong)
        XCTAssertNil(kept.text, "a figure the profile contradicts is not left on screen as the answer")
    }

    func testAShownAnswerThatIsNotUsableStillGetsTheRetry() async {
        let result = await refine(answer(sound, shown: true, substance: 0.9), retry: sound + " It is settled.")
        XCTAssertEqual(result.retries, 1)
    }

    func testAShownCutOffAnswerIsTrimmedToItsLastSentenceWithoutARequest() async {
        let cut = sound + " Then we should move the"
        let result = await refine(answer(cut, shown: true), retry: "unused")
        XCTAssertEqual(result.retries, 0)
        XCTAssertEqual(result.text, sound)
    }

    func testAShownCutOffAnswerWithNothingCompleteToFallBackOnIsWithheld() async {
        let result = await refine(answer("We should ship the migration on Friday because the", shown: true), retry: nil)
        XCTAssertNil(result.text)
    }

    func testAnUnseenCutOffAnswerIsStillWithheldAsBefore() async {
        let result = await refine(answer(sound + " Then we should move the", shown: false), retry: nil)
        XCTAssertNil(result.text)
    }

    func testAReplacementTheRetryWroteIsJudgedAsUnseen() async {
        // The retry rewrote the wrong figure; the replacement is cut off, which only a
        // shown answer is allowed to be (it would be trimmed): a replacement is not.
        let wrong = "The migration reduced incidents by 59% because we tested the rollback plan and checked every release window with the team before we committed."
        let cutReplacement = "The migration reduced incidents by 35% because we tested the rollback plan and checked every release window with the team before we"
        let result = await refine(answer(wrong, shown: true, conflict: true), retry: cutReplacement)
        XCTAssertNil(result.text)
    }

    /// A correct short reply to small talk reads as shallow to the app's own depth
    /// measure. Shown, that no longer earns a retry; unseen, it still does.
    func testAShortSmallTalkReplyOnlyEarnsTheDepthRetryWhenNothingWasShown() async {
        let talk = ConversationTurn(speaker: .interviewer, text: "So what are you planning to do this coming weekend, anything fun?", confidence: 0.9,
                                    questionCategory: .smallTalk, utteranceIntent: .question)
        let profile = UserProfile()
        let policy = MeetingFlow.AdaptiveResponsePolicy.resolve(for: talk, profile: profile)
        let reply = "Nothing big, just resting. You?"
        XCTAssertEqual(policy.band, .short)
        XCTAssertTrue(ResponseManager.needsMoreResponseDepth(reply, policy: policy),
                      "the measure that used to flag it (band \(policy.band), min \(policy.minWords))")

        for shown in [true, false] {
            let refinement = ResponseRefinement(turn: talk, profile: profile, policy: policy, shownToUser: shown)
            let lifecycle = AnswerLifecycle(), id = UUID()
            lifecycle.begin(id)
            var retries = 0
            let result = await lifecycle.refine(id, answer: refinement.assess(reply), turn: refinement.refinementTurn,
                assess: { refinement.assess($0) }, requestRetry: { _ in retries += 1; return "Pretty good, thanks for asking. How about you today?" })
            XCTAssertEqual(retries, shown ? 0 : 1, shown ? "shown" : "not shown")
            XCTAssertNotNil(result)
        }
    }

    // MARK: What was shown

    private func consume(_ tokens: [String], cleanly: Bool, policy: MeetingFlow.AdaptiveResponsePolicy,
                         question: String) async throws -> (state: ResponseStreamConsumptionState, screen: [String]) {
        var screen: [String] = []
        let turn = ConversationTurn(speaker: .interviewer, text: question, confidence: 0.9,
                                    questionCategory: .smallTalk, utteranceIntent: .question)
        let stream = AsyncThrowingStream<AIStreamEvent, Error> { continuation in
            tokens.forEach { continuation.yield(.token($0)) }
            continuation.yield(.completed(cleanly: cleanly, usage: nil, ttftMs: 10))
            continuation.finish()
        }
        let consumer = ResponseStreamConsumer(
            responseId: UUID(), turn: turn, policy: policy, model: AppConfig.primaryAIModel,
            isGenerating: { true }, currentStreamingText: { screen.last ?? "" },
            setStreamingText: { screen.append($0) })
        let state = try await consumer.consume(stream)
        return (state, screen)
    }

    private func microPolicy() -> MeetingFlow.AdaptiveResponsePolicy {
        let policy = MeetingFlow.AdaptiveResponsePolicy.resolve(
            for: ConversationTurn(speaker: .interviewer, text: "Okay, thanks.", confidence: 0.9,
                                  questionCategory: .unknown, utteranceIntent: .acknowledgement),
            profile: UserProfile())
        XCTAssertEqual(policy.band, .micro)
        return policy
    }

    func testAPreviewThePolicyHidSetsNothingShown() async throws {
        // A Micro reply stays off the screen until it has a terminal ending, and a
        // stream that never finishes cleanly never earns the final flush either.
        let result = try await consume(["Got it and"], cleanly: false, policy: microPolicy(), question: "Okay, thanks.")
        XCTAssertTrue(result.screen.isEmpty, "nothing reached the screen: \(result.screen)")
        XCTAssertFalse(result.state.previewShown)
    }

    func testAPreviewThatReachedTheScreenSetsShown() async throws {
        let result = try await consume(["Got it."], cleanly: true, policy: microPolicy(), question: "Okay, thanks.")
        XCTAssertEqual(result.screen.last, "Got it.")
        XCTAssertTrue(result.state.previewShown)
    }

    func testAStreamedAnswerOnTheScreenIsShownEvenIfItEndsUncleanly() async throws {
        let policy = MeetingFlow.AdaptiveResponsePolicy.resolve(
            for: ConversationTurn(speaker: .interviewer, text: "Tell me about a time you led a migration.",
                                  confidence: 0.9, questionCategory: .behavioral, utteranceIntent: .question),
            profile: UserProfile())
        let result = try await consume(["I led the migration of our billing system last year. ", "It cut our incident count in half and then we"],
                                       cleanly: false, policy: policy, question: "Tell me about a time you led a migration.")
        XCTAssertFalse(result.screen.isEmpty)
        XCTAssertTrue(result.state.previewShown)
    }
}
