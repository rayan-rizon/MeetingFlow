import Foundation

struct ResponseStreamConsumptionState {
    var fullText: String
    var finishedCleanly: Bool
    var streamTimedOut: Bool
    var streamDegenerate: Bool
}

@MainActor
struct ResponseStreamConsumer {
    let responseId: UUID
    let turn: ConversationTurn
    let policy: AdaptiveResponsePolicy
    let model: GeminiModel
    let isGenerating: () -> Bool
    let currentStreamingText: () -> String
    let setStreamingText: (String) -> Void

    func consume(_ stream: AsyncThrowingStream<GeminiStreamEvent, Error>) async throws -> ResponseStreamConsumptionState {
        var state = ResponseStreamConsumptionState(
            fullText: "",
            finishedCleanly: false,
            streamTimedOut: false,
            streamDegenerate: false
        )
        var buffer = StreamBuffer()
        let timeoutPolicy = StreamTimeoutPolicy(model: model)

        let streamMonitor = Task { @MainActor in
            await monitorStreamTimeouts(
                state: &state,
                buffer: buffer,
                timeoutPolicy: timeoutPolicy
            )
        }
        defer { streamMonitor.cancel() }

        for try await event in stream {
            try Task.checkCancellation()
            guard !state.streamTimedOut && !state.streamDegenerate else { break }

            switch event {
            case .token(let token):
                handleToken(StreamToken(text: token), state: &state, buffer: &buffer)
            case .completed(let clean):
                state.finishedCleanly = clean
            }
        }

        flushRemainingBuffer(buffer.tokenBuffer, state: state)
        return state
    }

    private func monitorStreamTimeouts(
        state: inout ResponseStreamConsumptionState,
        buffer: StreamBuffer,
        timeoutPolicy: StreamTimeoutPolicy
    ) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(500))
            guard isGenerating() else { break }

            if let reason = timeoutReason(
                state: state,
                buffer: buffer,
                timeoutPolicy: timeoutPolicy
            ) {
                reason.log()
                state.streamTimedOut = true
                break
            }
        }
    }

    private func timeoutReason(
        state: ResponseStreamConsumptionState,
        buffer: StreamBuffer,
        timeoutPolicy: StreamTimeoutPolicy
    ) -> StreamTimeoutReason? {
        let now = Date()
        let idleElapsed = now.timeIntervalSince(buffer.lastTokenTime)
        let textLength = state.fullText.count
        guard timeoutArmed(state: state) else { return nil }

        if idleElapsed >= timeoutPolicy.idleTimeout {
            return .idle(seconds: idleElapsed, textLength: textLength)
        }
        if now > timeoutPolicy.abortDeadline {
            return .abort(textLength: textLength)
        }
        return nil
    }

    private func timeoutArmed(state: ResponseStreamConsumptionState) -> Bool {
        let previewText = ResponseStreamingPreviewPolicy.normalizedStreamingPreviewText(
            ResponsePreviewText(rawValue: state.fullText)
        )
        return ResponseManager.shouldArmStreamTimeout(
            textLength: state.fullText.count,
            hasRenderedPreview: !currentStreamingText().isEmpty ||
                ResponseStreamingPreviewPolicy.shouldRenderStreamingPreview(ResponsePreviewText(rawValue: previewText)),
            model: model
        )
    }

    private func handleToken(
        _ token: StreamToken,
        state: inout ResponseStreamConsumptionState,
        buffer: inout StreamBuffer
    ) {
        Self.appendToken(token, to: &state.fullText)
        buffer.tokenBuffer += token.text
        buffer.lastTokenTime = Date()

        guard streamHealthAllowsContinuation(state: &state, buffer: &buffer) else { return }

        let now = Date()
        let previewText = ResponseStreamingPreviewPolicy.normalizedStreamingPreviewText(
            ResponsePreviewText(rawValue: state.fullText)
        )
        guard ResponseStreamingPreviewPolicy.shouldDisplayStreamingPreview(ResponseStreamingPreviewRequest(
            text: ResponsePreviewText(rawValue: previewText),
            question: turn.text,
            expectedLanguage: turn.detectedLanguage,
            policy: policy
        )), now.timeIntervalSince(buffer.lastFlushTime) >= 0.016 else {
            return
        }

        setStreamingText(previewText)
        EventBus.shared.publish(.responseToken(token: buffer.tokenBuffer, responseId: responseId))
        buffer.tokenBuffer = ""
        buffer.lastFlushTime = now
    }

    private func streamHealthAllowsContinuation(
        state: inout ResponseStreamConsumptionState,
        buffer: inout StreamBuffer
    ) -> Bool {
        guard state.fullText.count - buffer.lastHealthCheckLength >= AppConfig.streamHealthCheckIntervalChars else {
            return true
        }

        buffer.lastHealthCheckLength = state.fullText.count
        let health = ResponseQualityValidator.streamCheckpoint(
            state.fullText,
            question: turn.text,
            expectedLanguage: turn.detectedLanguage
        )
        guard health != .degenerate else {
            let textLength = state.fullText.count
            AppLogger.ai.warning("Stream health: degenerate output detected at \(textLength) chars. Aborting stream.")
            state.streamDegenerate = true
            return false
        }
        return true
    }

    private func flushRemainingBuffer(_ tokenBuffer: String, state: ResponseStreamConsumptionState) {
        guard !tokenBuffer.isEmpty else { return }

        let previewText = ResponseStreamingPreviewPolicy.normalizedStreamingPreviewText(
            ResponsePreviewText(rawValue: state.fullText)
        )
        let willAccept = !state.streamTimedOut &&
            !state.streamDegenerate &&
            ResponseStreamingPreviewPolicy.shouldAcceptCompletedStream(
                ResponseCompletedStream(fullText: state.fullText, finishedCleanly: state.finishedCleanly)
            )

        if ResponseStreamingPreviewPolicy.shouldDisplayStreamingPreview(ResponseStreamingPreviewRequest(
            text: ResponsePreviewText(rawValue: previewText),
            question: turn.text,
            expectedLanguage: turn.detectedLanguage,
            policy: policy
        )) || willAccept {
            setStreamingText(previewText)
            EventBus.shared.publish(.responseToken(token: tokenBuffer, responseId: responseId))
        }
    }

    /// Append one streamed delta to the accumulated answer, exactly as received.
    ///
    /// This used to insert a space whenever the previous character and the next
    /// one were both letters or digits, and again whenever the previous
    /// character was punctuation followed by a letter. Both tests describe the
    /// *normal* case at a model's token boundary, not a missing space, so the
    /// answer arrived shredded:
    ///
    ///     "I' ve spent th e last 12 years in product managemen t, mostly in
    ///      tech, b uilding everything from B2B Saa S pla tforms"
    ///
    /// Those splits are token boundaries — `th|e`, `managemen|t`, `pla|tforms`,
    /// `I'|ve` — and the deltas already carry their own leading whitespace, so
    /// every inserted space was damage. There is no signal at a single boundary
    /// that distinguishes "the tokenizer split a word here" from "a space
    /// belongs here", because the two are identical: letter, then letter. The
    /// only thing that separates them is provenance, and by this point the text
    /// is a stream of deltas, which means the answer is always "concatenate".
    ///
    /// See `GeminiClient`'s `PartJoinMode` in the shared Rust core for the same
    /// distinction drawn at the other entry point: a completed response's
    /// `parts[]` are whole blocks and may need repair; streamed deltas never do.
    private static func appendToken(_ token: StreamToken, to accumulated: inout String) {
        accumulated.append(token.text)
    }

    /// Test seam for `appendToken`, whose types are private to this file.
    static func appendTokenForTesting(_ text: String, to accumulated: inout String) {
        appendToken(StreamToken(text: text), to: &accumulated)
    }

    private struct StreamBuffer {
        var tokenBuffer = ""
        var lastTokenTime = Date()
        var lastFlushTime = Date.distantPast
        var lastHealthCheckLength = 0
    }

    private struct StreamTimeoutPolicy {
        let idleTimeout: TimeInterval
        let abortDeadline: Date

        init(model: GeminiModel) {
            idleTimeout = ResponseManager.streamIdleTimeout(for: model)
            abortDeadline = Date().addingTimeInterval(ResponseManager.streamAbortTimeout(for: model))
        }
    }

    private struct StreamToken {
        let text: String
    }

    private enum StreamTimeoutReason {
        case idle(seconds: TimeInterval, textLength: Int)
        case abort(textLength: Int)

        func log() {
            switch self {
            case .idle(let seconds, let textLength):
                AppLogger.ai.warning("Stream idle timeout (\(Int(seconds))s). Delivering partial response (\(textLength) chars).")
            case .abort(let textLength):
                AppLogger.ai.warning("Stream abort timeout. Delivering partial response (\(textLength) chars).")
            }
        }
    }
}
