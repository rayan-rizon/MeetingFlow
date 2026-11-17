import XCTest
@testable import MeetingFlow

/// Token usage and TTFT must belong to the request that produced them.
///
/// They used to live in two `private var`s on the `AIProxyClient` singleton
/// and be collected afterwards with `consumeLatestTokenUsage()`. That is one
/// slot shared by every in-flight request, and this app routinely runs several
/// at once — a streamed answer alongside background prefetch, alternatives and
/// vision. Whichever finished last won the slot, so a user's answer could be
/// billed and profiled with a prefetch's numbers.
///
/// Both slots are now gone; the metrics ride on the stream's own terminal event.
/// These tests pin that correlation.
@MainActor
final class StreamMetricsCorrelationTests: XCTestCase {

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

    private func makeConsumer() -> ResponseStreamConsumer {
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
            model: .gpt6Luna,
            isGenerating: { true },
            currentStreamingText: { rendered },
            setStreamingText: { rendered = $0 }
        )
    }

    /// A stream that emits `text`, then completes carrying `usage`/`ttftMs`.
    private func stream(
        text: String,
        usage: AITokenUsage,
        ttftMs: Int
    ) -> AsyncThrowingStream<AIStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.token(text))
            continuation.yield(.completed(cleanly: true, usage: usage, ttftMs: ttftMs))
            continuation.finish()
        }
    }

    func testConsumerReportsItsOwnStreamMetrics() async throws {
        let usage = AITokenUsage(promptTokenCount: 111, candidatesTokenCount: 222, totalTokenCount: 333)
        let result = try await makeConsumer().consume(
            stream(text: "An answer that is long enough to be delivered. ", usage: usage, ttftMs: 42)
        )

        XCTAssertEqual(result.usage, usage)
        XCTAssertEqual(result.ttftMs, 42)
    }

    /// The defect, reproduced in shape: two streams in flight at once, finishing
    /// out of order. Each consumer must report its own numbers.
    func testConcurrentStreamsDoNotCrossMetrics() async throws {
        let answerUsage = AITokenUsage(promptTokenCount: 1_000, candidatesTokenCount: 500, totalTokenCount: 1_500)
        let prefetchUsage = AITokenUsage(promptTokenCount: 7, candidatesTokenCount: 9, totalTokenCount: 16)

        // The prefetch finishes *after* the answer — under the old shared-slot
        // design this is exactly the interleaving that overwrote the answer's
        // usage before it was collected.
        let answerConsumer = makeConsumer()
        let answerStream = stream(
            text: "The user's actual answer, long enough to deliver. ",
            usage: answerUsage,
            ttftMs: 120
        )
        let prefetchConsumer = makeConsumer()
        let prefetchStream = stream(
            text: "A background prefetch result, also long enough. ",
            usage: prefetchUsage,
            ttftMs: 8
        )

        async let answer = answerConsumer.consume(answerStream)
        async let prefetch = prefetchConsumer.consume(prefetchStream)

        let (answerResult, prefetchResult) = try await (answer, prefetch)

        XCTAssertEqual(answerResult.usage, answerUsage, "The answer must be billed with its own token usage.")
        XCTAssertEqual(answerResult.ttftMs, 120)
        XCTAssertEqual(prefetchResult.usage, prefetchUsage)
        XCTAssertEqual(prefetchResult.ttftMs, 8)
    }

    func testMissingMetricsStayNil() async throws {
        let result = try await makeConsumer().consume(
            AsyncThrowingStream { continuation in
                continuation.yield(.token("An answer with no usage reported at all. "))
                continuation.yield(.completed(cleanly: true, usage: nil, ttftMs: nil))
                continuation.finish()
            }
        )

        // Callers fall back to estimation; they must not see another request's numbers.
        XCTAssertNil(result.usage)
        XCTAssertNil(result.ttftMs)
    }

    func testMetadataOnlyTerminalChunkRetainsProviderFinishReason() async {
        let chunk = await AIProxyClient.shared.parseSSEChunk(
            #"{"candidates":[],"finishReason":"length"}"#
        )
        XCTAssertEqual(chunk?.finishReason, "length")
        XCTAssertEqual(chunk?.text, "")
    }
}
