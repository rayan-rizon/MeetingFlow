import XCTest
@testable import MeetingFlow

/// The stream timeout monitor and the consuming loop have to agree on when the
/// last token arrived.
///
/// They used to disagree: `StreamBuffer` was a struct, and the monitor was
/// handed a copy of it taken once, when the monitor task started. `lastTokenTime`
/// in that copy never advanced, so `idleElapsed` measured the age of the whole
/// stream rather than the gap since the last token — and every answer that took
/// longer to stream than the idle timeout was cut off mid-sentence and reported
/// as having stalled.
@MainActor
final class StreamTimeoutRegressionTests: XCTestCase {

    private func makePolicy() -> AdaptiveResponsePolicy {
        AdaptiveResponsePolicy(
            utteranceIntent: .question,
            band: .standard,
            minSentences: 1,
            maxSentences: 8,
            minWords: 4,
            maxWords: 400,
            maxOutputTokens: 1024,
            prefersBullets: false,
            allowsMultipleParagraphs: true,
            shouldLeadWithDirectAnswer: true,
            speakabilityHint: ""
        )
    }

    private func makeConsumer(
        model: GeminiModel,
        streamingText: @escaping (String) -> Void
    ) -> ResponseStreamConsumer {
        let turn = ConversationTurn(
            speaker: .interviewer,
            text: "Tell me about a project you are proud of.",
            confidence: 1.0
        )
        var rendered = ""
        return ResponseStreamConsumer(
            responseId: UUID(),
            turn: turn,
            policy: makePolicy(),
            model: model,
            isGenerating: { true },
            currentStreamingText: { rendered },
            setStreamingText: { text in
                rendered = text
                streamingText(text)
            }
        )
    }

    /// Emit `count` tokens `gap` apart. Each individual gap stays under the idle
    /// timeout while the total duration comfortably exceeds it.
    private func pacedStream(
        tokens: [String],
        gap: Duration
    ) -> AsyncThrowingStream<GeminiStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                for token in tokens {
                    try? await Task.sleep(for: gap)
                    continuation.yield(.token(token))
                }
                continuation.yield(.completed(cleanly: true, usage: nil, ttftMs: nil))
                continuation.finish()
            }
        }
    }

    func testSteadilyStreamingAnswerIsNotKilledByTheIdleTimeout() async throws {
        let model = GeminiModel.gemini25Flash
        let idleTimeout = ResponseManager.streamIdleTimeout(for: model)

        // Sentences, not fragments: the timeout only arms once enough text has
        // accumulated to be worth showing, so the stream has to look like a real
        // answer for this to exercise the monitor at all.
        let tokens = [
            "I led the migration of our billing service off a monolith. ",
            "The hard part was not the code but the cutover, ",
            "because refunds had to stay correct across both systems. ",
            "We ran them in parallel for two weeks and reconciled nightly. ",
            "It shipped with no customer-visible incidents. ",
            "The approach became the template for three later migrations. ",
        ]
        let gap = Duration.milliseconds(600)
        let totalDuration = Double(tokens.count) * 0.6

        XCTAssertGreaterThan(
            totalDuration, idleTimeout,
            "The stream must outlast the idle timeout, or this test proves nothing."
        )
        XCTAssertLessThan(0.6, idleTimeout, "No single gap may reach the idle timeout.")

        let consumer = makeConsumer(model: model, streamingText: { _ in })
        let result = try await consumer.consume(pacedStream(tokens: tokens, gap: gap))

        XCTAssertFalse(
            result.streamTimedOut,
            "A stream that kept producing tokens was reported idle — the monitor is reading a stale timestamp."
        )
        XCTAssertTrue(result.finishedCleanly)
        XCTAssertEqual(result.fullText, tokens.joined())
    }

    /// The complement: a stream that genuinely goes quiet must still be caught,
    /// so the fix above cannot be "never time out".
    func testGenuinelyStalledStreamStillTimesOut() async throws {
        let model = GeminiModel.gemini25Flash
        let idleTimeout = ResponseManager.streamIdleTimeout(for: model)

        let stream = AsyncThrowingStream<GeminiStreamEvent, Error> { continuation in
            Task {
                continuation.yield(.token(
                    "I led the migration of our billing service off a monolith, "
                    + "and the hard part was the cutover rather than the code itself. "
                ))
                // Then nothing, for longer than the idle timeout allows.
                try? await Task.sleep(for: .seconds(idleTimeout + 1.5))
                continuation.yield(.completed(cleanly: true, usage: nil, ttftMs: nil))
                continuation.finish()
            }
        }

        let consumer = makeConsumer(model: model, streamingText: { _ in })
        let result = try await consumer.consume(stream)

        XCTAssertTrue(
            result.streamTimedOut,
            "A stream that stopped producing tokens must still be abandoned."
        )
    }
}
