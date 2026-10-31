import XCTest
@testable import MeetingFlow

/// What happens to a streamed answer that did not end cleanly.
///
/// The ladder has four rungs, in this order: a stream that timed out, one that
/// went degenerate, one that ended without its terminal marker, and one that
/// reads as cut off. Each either keeps the text, asks for it again once, or
/// gives up so the failure is shown instead of a fragment. The model and the
/// quality retry are scripted here, so every rung is reached on purpose.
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

    private func state(
        _ text: String,
        finishedCleanly: Bool = true,
        timedOut: Bool = false,
        degenerate: Bool = false
    ) -> StreamTextState {
        StreamTextState(
            fullText: text,
            finishedCleanly: finishedCleanly,
            streamTimedOut: timedOut,
            streamDegenerate: degenerate,
            usage: nil,
            ttftMs: nil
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

    func testACleanStreamThatReadsAsCutOffIsRegeneratedOnce() async throws {
        let script = Script(regenerations: [complete])

        let outcome = try await recovery(script).recover(state(cutOff))

        let result = try XCTUnwrap(ready(outcome))
        XCTAssertEqual(result.fullText, complete)
        XCTAssertFalse(result.streamTimedOut)
        XCTAssertEqual(script.regenerationCalls, 1)
    }

    /// A long degenerate stream is kept as a partial (rung 2) and marked timed
    /// out. If that partial also reads as cut off here (an unclosed bracket), the
    /// answer that replaces it is whole and must stop being scored as a partial.
    func testAPartialThatStillReadsAsCutOffIsReplacedAndNoLongerCountsAsAPartial() async throws {
        let script = Script(regenerations: [complete])
        let unclosed = longComplete + " The rollout (including payments."

        let outcome = try await recovery(script).recover(state(unclosed, degenerate: true))

        let result = try XCTUnwrap(ready(outcome))
        XCTAssertEqual(result.fullText, complete)
        XCTAssertFalse(result.streamTimedOut)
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
