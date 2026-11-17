import XCTest
@testable import MeetingFlow

/// What happens to a streamed answer that did not end cleanly.
///
/// The ladder has four rungs, in this order: a stream that timed out, one that
/// went degenerate, one that ended without its terminal marker, and one that
/// reads as cut off. Each either keeps the text, asks for it again once, or
/// gives up so the failure is shown instead of a fragment. The model and the
/// quality retry are scripted here, so every rung is reached on purpose.
///
/// Text the user has been shown is committed (`previewShown`): where a rung used
/// to ask again, a shown answer cut at its last complete sentence is kept instead
/// when that is still an answer for the band, and only too little shown text, or
/// text nobody saw (`shown: false`), is replaced. `state(...)` defaults to shown,
/// as a live stream is; the `NotShown` tests pin the behaviour that did not change.
@MainActor
final class StreamRecoveryTests: XCTestCase {

    // MARK: Script

    /// What the two ways of asking again return, in order, and how often each was asked.
    private final class Script {
        var regenerations: [String?]
        var qualityRetries: [String?]
        var regenerationError: Error?
        private(set) var regenerationCalls = 0
        private(set) var qualityRetryCalls = 0

        init(regenerations: [String?] = [], qualityRetries: [String?] = []) {
            self.regenerations = regenerations
            self.qualityRetries = qualityRetries
        }

        func regenerate() throws -> String? {
            regenerationCalls += 1
            if let regenerationError { throw regenerationError }
            return regenerations.isEmpty ? nil : regenerations.removeFirst()
        }

        func qualityRetry() -> String? {
            qualityRetryCalls += 1
            return qualityRetries.isEmpty ? nil : qualityRetries.removeFirst()
        }
    }

    private let policy = AdaptiveResponsePolicy.resolve(
        for: ConversationTurn(
            speaker: .interviewer,
            text: "Tell me about a time you led a migration.",
            confidence: 0.9,
            questionCategory: .behavioral,
            utteranceIntent: .question
        ),
        profile: UserProfile()
    )

    private func recovery(_ script: Script) -> StreamRecovery {
        StreamRecovery(
            policy: policy,
            regenerate: { try script.regenerate() },
            qualityRetry: { script.qualityRetry() }
        )
    }

    // MARK: Fixtures

    private let complete = "I led the migration of our billing system last year. It cut our incident count in half."
    private let cutOff = "I led the migration of our billing system last year and then we started to"
    private let longComplete = String(
        repeating: "We shipped the new billing platform and it cut incident volume by half across every team. ",
        count: 4
    ).trimmingCharacters(in: .whitespaces)

    /// The fewest words a shown answer needs to be kept: half the band's minimum.
    private var bar: Int { max(policy.minWords / 2, 1) }
    private var sentence: String { "We shipped the new billing platform and it cut incident volume by half across every team." }
    /// Whole sentences, just over the bar: kept when shown, and under the old 40-word bar.
    private var aboveBar: String {
        let each = SpokenWordCount.count(sentence)
        return String(repeating: sentence + " ", count: (bar + each - 1) / each)
            .trimmingCharacters(in: .whitespaces)
    }

    private func state(
        _ text: String,
        finishedCleanly: Bool = true,
        timedOut: Bool = false,
        degenerate: Bool = false,
        shown: Bool = true
    ) -> StreamTextState {
        StreamTextState(
            fullText: text,
            finishedCleanly: finishedCleanly,
            streamTimedOut: timedOut,
            streamDegenerate: degenerate,
            usage: nil,
            ttftMs: nil,
            previewShown: shown
        )
    }

    private func ready(_ outcome: StreamRecoveryOutcome, file: StaticString = #filePath, line: UInt = #line) -> StreamTextState? {
        guard case .ready(let state) = outcome else {
            XCTFail("expected a recovered answer, got the template fallback", file: file, line: line)
            return nil
        }
        return state
    }

    private func assertGaveUp(_ outcome: StreamRecoveryOutcome, file: StaticString = #filePath, line: UInt = #line) {
        guard case .needsTemplateFallback = outcome else {
            return XCTFail("expected the template fallback, got an answer", file: file, line: line)
        }
    }

    func testAShortUnclosedCodeBlockIsRegeneratedEvenWhenTransportCompleted() async throws {
        let code = "```python\nx = 1\n```"
        let script = Script(regenerations: [code])

        let result = ready(try await recovery(script).recover(state("```python\nx =", shown: false)))

        XCTAssertEqual(result?.fullText, code)
        XCTAssertEqual(script.regenerationCalls, 1)
        XCTAssertEqual(script.qualityRetryCalls, 0)
    }

    func testOutputLimitRecoversRequestedCodeOnceEvenAfterACompleteSentence() async throws {
        let implementationPolicy = AdaptiveResponsePolicy.resolve(
            for: ConversationTurn(
                speaker: .interviewer,
                text: "Write a Python function that returns the square of a number.",
                confidence: 0.9,
                questionCategory: .technical,
                utteranceIntent: .question
            ),
            profile: UserProfile()
        )
        let code = "```python\ndef square(n):\n    return n * n\n```"
        let script = Script(regenerations: [code])
        var partial = state("I would multiply the number by itself.")
        partial.finishReason = "length"
        let recover = StreamRecovery(
            policy: implementationPolicy,
            regenerate: { try script.regenerate() },
            qualityRetry: { script.qualityRetry() }
        )

        let result = ready(try await recover.recover(partial))

        XCTAssertEqual(result?.fullText, code)
        XCTAssertEqual(script.regenerationCalls, 1)
        XCTAssertEqual(script.qualityRetryCalls, 0)
    }

    // MARK: A stream that ended well

    func testAStreamThatEndedCleanlyOnASentenceIsLeftAlone() async throws {
        let script = Script()

        let outcome = try await recovery(script).recover(state(complete))

        let result = try XCTUnwrap(ready(outcome))
        XCTAssertEqual(result.fullText, complete)
        XCTAssertTrue(result.finishedCleanly)
        XCTAssertFalse(result.streamTimedOut)
        XCTAssertEqual(script.regenerationCalls, 0, "nothing to recover, nothing to pay for")
        XCTAssertEqual(script.qualityRetryCalls, 0)
    }

    func testAnUnmarkedEndThatReadsAsCompleteIsAcceptedWithoutARequest() async throws {
        let script = Script()

        let outcome = try await recovery(script).recover(state(longComplete, finishedCleanly: false))

        XCTAssertEqual(try XCTUnwrap(ready(outcome)).fullText, longComplete)
        XCTAssertEqual(script.regenerationCalls, 0)
    }

    // MARK: Rung 1: timed out

    func testATimedOutStreamThatStoppedOnASentenceKeepsThatSentenceWithoutARequest() async throws {
        let script = Script()
        let stalled = complete + " And after that we"

        let outcome = try await recovery(script).recover(state(stalled, finishedCleanly: false, timedOut: true))

        let result = try XCTUnwrap(ready(outcome))
        XCTAssertEqual(result.fullText, complete, "trimmed back to the last whole sentence")
        XCTAssertTrue(result.finishedCleanly)
        XCTAssertTrue(result.streamTimedOut, "still reported as timed out, for the metrics and the confidence")
        XCTAssertEqual(script.regenerationCalls, 0)
        XCTAssertEqual(script.qualityRetryCalls, 0)
    }

    func testATimedOutStreamLeftCutOffIsRegeneratedOnceAndNoLongerCountsAsTimedOut() async throws {
        let script = Script(regenerations: [complete])

        let outcome = try await recovery(script).recover(state(cutOff, finishedCleanly: false, timedOut: true))

        let result = try XCTUnwrap(ready(outcome))
        XCTAssertEqual(result.fullText, complete)
        XCTAssertFalse(result.streamTimedOut, "the replacement is a whole answer")
        XCTAssertTrue(result.finishedCleanly)
        XCTAssertEqual(script.regenerationCalls, 1)
        XCTAssertEqual(script.qualityRetryCalls, 0)
    }

    func testAShownTimedOutStreamWhoseLastSentenceReadsAsCutOffKeepsTheSentencesBeforeIt() async throws {
        let script = Script(regenerations: [complete])
        let unclosed = longComplete + " The rollout (including payments."

        let outcome = try await recovery(script).recover(state(unclosed, finishedCleanly: false, timedOut: true))

        let result = try XCTUnwrap(ready(outcome))
        XCTAssertEqual(result.fullText, longComplete)
        XCTAssertTrue(result.streamTimedOut)
        XCTAssertEqual(script.regenerationCalls, 0)
    }

    // MARK: Rung 2: degenerate

    func testADegenerateStreamThatSaidEnoughIsDeliveredAsAPartial() async throws {
        let script = Script()

        let outcome = try await recovery(script).recover(state(longComplete, degenerate: true))

        let result = try XCTUnwrap(ready(outcome))
        XCTAssertEqual(result.fullText, longComplete)
        XCTAssertTrue(result.streamTimedOut, "marked so it is scored as a partial")
        XCTAssertTrue(result.finishedCleanly)
        XCTAssertEqual(script.regenerationCalls, 0)
        XCTAssertEqual(script.qualityRetryCalls, 0)
    }

    /// CHANGED: the old fixed 40-word bar no longer applies to shown text. Enough
    /// finished words are an answer for this band, and the user is already reading
    /// them, so they are kept instead of paying for a quality retry.
    func testADegenerateShownStreamThatClearedTheBandsBarIsKeptWithoutARetry() async throws {
        XCTAssertLessThan(SpokenWordCount.count(aboveBar), 40, "the old bar would have retried this")
        let script = Script(qualityRetries: [complete])

        let outcome = try await recovery(script).recover(state(aboveBar + " And the", degenerate: true))

        let result = try XCTUnwrap(ready(outcome))
        XCTAssertEqual(result.fullText, aboveBar)
        XCTAssertTrue(result.streamTimedOut, "marked so it is scored as a partial")
        XCTAssertEqual(script.qualityRetryCalls, 0)
    }

    /// The old expectation, for text nobody saw: under 40 words is retried.
    func testADegenerateUnseenStreamUnderFortyWordsGetsOneQualityRetry() async throws {
        let script = Script(qualityRetries: [longComplete])

        let outcome = try await recovery(script).recover(state(aboveBar + " And the", degenerate: true, shown: false))

        XCTAssertEqual(try XCTUnwrap(ready(outcome)).fullText, longComplete)
        XCTAssertEqual(script.qualityRetryCalls, 1)
    }

    func testADegenerateStreamThatSaidLittleGetsOneQualityRetry() async throws {
        let script = Script(qualityRetries: [complete])

        let outcome = try await recovery(script).recover(state("Well I think we.", degenerate: true))

        let result = try XCTUnwrap(ready(outcome))
        XCTAssertEqual(result.fullText, complete)
        XCTAssertTrue(result.finishedCleanly)
        XCTAssertEqual(script.qualityRetryCalls, 1)
        XCTAssertEqual(script.regenerationCalls, 0, "a degenerate stream is not asked for again as a plain request")
    }

    func testADegenerateStreamWhoseRetryFailsShowsTheFailureNotAFragment() async throws {
        let script = Script(qualityRetries: [nil])

        let outcome = try await recovery(script).recover(state("Well I think we.", degenerate: true))

        assertGaveUp(outcome)
        XCTAssertEqual(script.qualityRetryCalls, 1)
    }

    // MARK: Rung 3: ended without its marker

    /// CHANGED (was the same fixture asked for again regardless of what was shown):
    /// a shown answer with a finished sentence after the band's bar is kept.
    func testAShownUnmarkedEndKeepsItsCompleteSentencesWithoutARequest() async throws {
        let script = Script(regenerations: [longComplete])

        let outcome = try await recovery(script).recover(state(aboveBar + " And after that we", finishedCleanly: false))

        let result = try XCTUnwrap(ready(outcome))
        XCTAssertEqual(result.fullText, aboveBar)
        XCTAssertTrue(result.previewShown)
        XCTAssertEqual(script.regenerationCalls, 0)
    }

    func testAnUnseenUnmarkedEndIsAskedForAgainOnce() async throws {
        let script = Script(regenerations: [longComplete])

        let outcome = try await recovery(script).recover(state(aboveBar + " And after that we", finishedCleanly: false, shown: false))

        let result = try XCTUnwrap(ready(outcome))
        XCTAssertEqual(result.fullText, longComplete)
        XCTAssertFalse(result.previewShown)
        XCTAssertEqual(script.regenerationCalls, 1)
    }

    func testAnUnmarkedEndThatReadsAsFinishedIsAskedForAgainOnce() async throws {
        let script = Script(regenerations: [complete])

        let outcome = try await recovery(script).recover(state("Short and unfinished", finishedCleanly: false))

        XCTAssertEqual(try XCTUnwrap(ready(outcome)).fullText, complete)
        XCTAssertEqual(script.regenerationCalls, 1)
        XCTAssertEqual(script.qualityRetryCalls, 0)
    }

    func testAnUnmarkedEndWithNothingBackFromTheRetryGivesUp() async throws {
        let script = Script(regenerations: [nil])

        assertGaveUp(try await recovery(script).recover(state("Short and unfinished", finishedCleanly: false)))
        XCTAssertEqual(script.regenerationCalls, 1)
    }

    func testAnUnmarkedEndWithBlankTextBackFromTheRetryGivesUp() async throws {
        let script = Script(regenerations: ["   \n"])

        assertGaveUp(try await recovery(script).recover(state("Short and unfinished", finishedCleanly: false)))
    }

    // MARK: Rung 4: reads as cut off

    /// CHANGED (was `testACleanStreamThatReadsAsCutOffIsRegeneratedOnce`, which
    /// regenerated any cut-off stream). Regeneration is now only for a stream with
    /// no complete sentence shown (`cutOff` has none); the other cases follow.
    func testACleanStreamThatReadsAsCutOffWithNoCompleteSentenceShownIsRegeneratedOnce() async throws {
        let script = Script(regenerations: [complete])

        let outcome = try await recovery(script).recover(state(cutOff))

        let result = try XCTUnwrap(ready(outcome))
        XCTAssertEqual(result.fullText, complete)
        XCTAssertFalse(result.streamTimedOut)
        XCTAssertFalse(result.previewShown)
        XCTAssertEqual(script.regenerationCalls, 1)
    }

    func testAShownStreamThatReadsAsCutOffKeepsItsLastCompleteSentenceWithoutARequest() async throws {
        let script = Script(regenerations: [longComplete], qualityRetries: [longComplete])

        let outcome = try await recovery(script).recover(state(aboveBar + " And then we started to"))

        let result = try XCTUnwrap(ready(outcome))
        XCTAssertEqual(result.fullText, aboveBar)
        XCTAssertTrue(result.previewShown, "still the text the user is reading")
        XCTAssertEqual(script.regenerationCalls, 0)
        XCTAssertEqual(script.qualityRetryCalls, 0)
    }

    func testAnUnseenStreamThatReadsAsCutOffIsRegeneratedEvenWithASentenceInIt() async throws {
        let script = Script(regenerations: [longComplete])

        let outcome = try await recovery(script).recover(state(aboveBar + " And then we started to", shown: false))

        XCTAssertEqual(try XCTUnwrap(ready(outcome)).fullText, longComplete)
        XCTAssertEqual(script.regenerationCalls, 1)
    }

    /// Half of the band's minimum words is the bar for keeping shown text. A finished
    /// sentence under it is too little to be an answer, so the rung asks again.
    func testAShownStreamWithTooLittleOfItFinishedIsStillRegenerated() async throws {
        XCTAssertGreaterThan(bar, SpokenWordCount.count(complete), "the fixture needs a bar above the shorter answer")
        for shownText in ["I led it. And then we started to", complete + " And then we started to"] {
            let script = Script(regenerations: [longComplete])

            let outcome = try await recovery(script).recover(state(shownText))

            let result = try XCTUnwrap(ready(outcome))
            XCTAssertEqual(result.fullText, longComplete, shownText)
            XCTAssertFalse(result.previewShown, shownText)
            XCTAssertEqual(script.regenerationCalls, 1, shownText)
        }
    }

    /// A Micro-band reply is an answer at one word, so a finished "Got it." is kept.
    func testAShownMicroReplyThatLacksItsMarkerIsKept() async throws {
        let micro = AdaptiveResponsePolicy.resolve(
            for: ConversationTurn(speaker: .interviewer, text: "Okay, thanks.", confidence: 0.9,
                                  questionCategory: .unknown, utteranceIntent: .acknowledgement),
            profile: UserProfile())
        XCTAssertEqual(micro.band, .micro)
        let script = Script(regenerations: [longComplete])
        let recovery = StreamRecovery(policy: micro, regenerate: { try script.regenerate() },
                                      qualityRetry: { script.qualityRetry() })

        let outcome = try await recovery.recover(state("Got it.", finishedCleanly: false))

        XCTAssertEqual(try XCTUnwrap(ready(outcome)).fullText, "Got it.")
        XCTAssertEqual(script.regenerationCalls, 0)
    }


    /// CHANGED (was `testAPartialThatStillReadsAsCutOffIsReplacedAndNoLongerCountsAsAPartial`,
    /// which regenerated the whole answer). A long degenerate stream is kept as a
    /// partial (rung 2) and marked timed out. If its last sentence then reads as cut
    /// off (an unclosed bracket) the user has already read four whole sentences
    /// before it: that sentence goes, the rest stays, and nothing is requested. It
    /// is still a partial for the metrics and the confidence.
    func testAShownPartialWhoseLastSentenceReadsAsCutOffLosesThatSentenceAndNothingElse() async throws {
        let script = Script(regenerations: [complete])
        let unclosed = longComplete + " The rollout (including payments."

        let outcome = try await recovery(script).recover(state(unclosed, degenerate: true))

        let result = try XCTUnwrap(ready(outcome))
        XCTAssertEqual(result.fullText, longComplete)
        XCTAssertTrue(result.streamTimedOut)
        XCTAssertTrue(result.previewShown)
        XCTAssertEqual(script.regenerationCalls, 0)
        XCTAssertEqual(script.qualityRetryCalls, 0)
    }

    /// The old expectation, for text nobody saw: replaced, and no longer a partial.
    func testAnUnseenPartialThatStillReadsAsCutOffIsReplacedAndNoLongerCountsAsAPartial() async throws {
        let script = Script(regenerations: [complete])
        let unclosed = longComplete + " The rollout (including payments."

        let outcome = try await recovery(script).recover(state(unclosed, degenerate: true, shown: false))

        let result = try XCTUnwrap(ready(outcome))
        XCTAssertEqual(result.fullText, complete)
        XCTAssertFalse(result.streamTimedOut)
        XCTAssertFalse(result.previewShown, "the replacement was written by a request, nobody has read it")
        XCTAssertEqual(script.regenerationCalls, 1)
    }

    func testARegenerationThatIsStillCutOffFallsBackToAQualityRetry() async throws {
        let script = Script(regenerations: [cutOff], qualityRetries: [complete])

        let outcome = try await recovery(script).recover(state(cutOff))

        XCTAssertEqual(try XCTUnwrap(ready(outcome)).fullText, complete)
        XCTAssertEqual(script.regenerationCalls, 1)
        XCTAssertEqual(script.qualityRetryCalls, 1)
    }

    func testWhenBothWaysOfAskingAgainStayCutOffTheFailureIsShown() async throws {
        let script = Script(regenerations: [cutOff], qualityRetries: [cutOff])

        assertGaveUp(try await recovery(script).recover(state(cutOff)))
        XCTAssertEqual(script.regenerationCalls, 1)
        XCTAssertEqual(script.qualityRetryCalls, 1)
    }

    func testWhenNothingComesBackFromEitherTheFailureIsShown() async throws {
        let script = Script()

        assertGaveUp(try await recovery(script).recover(state(cutOff)))
        XCTAssertEqual(script.regenerationCalls, 1)
        XCTAssertEqual(script.qualityRetryCalls, 1)
    }

    // MARK: Order and cancellation

    /// A timed-out stream that was regenerated is now a whole answer: the later
    /// rungs must not look at it again and pay for a second request.
    func testARecoveredAnswerIsNotRecoveredAgain() async throws {
        let script = Script(regenerations: [complete, complete])

        _ = try await recovery(script).recover(state(cutOff, finishedCleanly: false, timedOut: true))

        XCTAssertEqual(script.regenerationCalls, 1)
    }

    func testACancelledRegenerationEndsTheRecoveryRatherThanFallingBack() async {
        let script = Script()
        script.regenerationError = CancellationError()

        do {
            _ = try await recovery(script).recover(state(cutOff))
            XCTFail("a cancelled request must not be turned into a fallback answer")
        } catch is CancellationError {
            XCTAssertEqual(script.qualityRetryCalls, 0, "a newer question cancelled this one; nothing more is spent on it")
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }
}
