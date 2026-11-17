import Foundation

struct ResponseStreamConsumptionState {
    var fullText: String
    var finishedCleanly: Bool
    var streamTimedOut: Bool
    var streamDegenerate: Bool
    /// Token accounting for *this* stream, taken from its own terminal event
    /// rather than read back off the shared client afterwards.
    var usage: AITokenUsage?
    /// Time to first token for this stream, in milliseconds.
    var ttftMs: Int?
    var finishReason: String?
    /// True once any preview of `fullText` was handed to the screen. The preview
    /// policy hides some (a Micro reply until it has a terminal ending), and text
    /// that was never displayed is not committed to the user.
    var previewShown = false
}

@MainActor
struct ResponseStreamConsumer {
    let responseId: UUID
    let turn: ConversationTurn
    let policy: AdaptiveResponsePolicy
    let model: AIModel
    let isGenerating: () -> Bool
    let currentStreamingText: () -> String
    let setStreamingText: (String) -> Void

    func consume(_ stream: AsyncThrowingStream<AIStreamEvent, Error>) async throws -> ResponseStreamConsumptionState {
        let progress = StreamProgress()
        let timeoutPolicy = StreamTimeoutPolicy(model: model)

        let streamMonitor = Task { @MainActor in
            await monitorStreamTimeouts(progress: progress, timeoutPolicy: timeoutPolicy)
        }
        defer { streamMonitor.cancel() }

        for try await event in stream {
            try Task.checkCancellation()
            guard !progress.state.streamTimedOut && !progress.state.streamDegenerate else { break }

            switch event {
            case .token(let token):
                handleToken(StreamToken(text: token), progress: progress)
            case .completed(let clean, let usage, let ttftMs, let finishReason):
                progress.state.finishedCleanly = clean
                progress.state.usage = usage
                progress.state.ttftMs = ttftMs
                progress.state.finishReason = finishReason
            }
        }

        if flushRemainingBuffer(progress.buffer.tokenBuffer, state: progress.state) {
            progress.state.previewShown = true
        }
        return progress.state
    }

    private func monitorStreamTimeouts(
        progress: StreamProgress,
        timeoutPolicy: StreamTimeoutPolicy
    ) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(500))
            guard isGenerating() else { break }

            if let reason = timeoutReason(progress: progress, timeoutPolicy: timeoutPolicy) {
                reason.log()
                progress.state.streamTimedOut = true
                break
            }
        }
    }

    private func timeoutReason(
        progress: StreamProgress,
        timeoutPolicy: StreamTimeoutPolicy
    ) -> StreamTimeoutReason? {
        let now = Date()
        // Read through the shared reference, not a copy taken when the monitor
        // started: a frozen `lastTokenTime` makes `idleElapsed` measure the age
        // of the whole stream, so every answer that took longer than
        // `idleTimeout` to finish was cut off mid-sentence and reported idle.
        let idleElapsed = now.timeIntervalSince(progress.buffer.lastTokenTime)
        let textLength = progress.state.fullText.count
        guard timeoutArmed(state: progress.state) else { return nil }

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
            ResponsePreviewText(rawValue: state.fullText), preserveFormatting: policy.requiresCode
        )
        return ResponseManager.shouldArmStreamTimeout(
            textLength: state.fullText.count,
            hasRenderedPreview: !currentStreamingText().isEmpty ||
                ResponseStreamingPreviewPolicy.shouldRenderStreamingPreview(ResponsePreviewText(rawValue: previewText)),
            model: model
        )
    }

    private func handleToken(_ token: StreamToken, progress: StreamProgress) {
        Self.appendToken(token, to: &progress.state.fullText)
        progress.buffer.tokenBuffer += token.text
        progress.buffer.lastTokenTime = Date()

        guard streamHealthAllowsContinuation(progress: progress) else { return }

        // The 16ms throttle is checked *first* because it is a single `Date`
        // comparison, where `shouldDisplayStreamingPreview` normalizes and word-
        // splits the entire accumulated answer. Evaluating the policy first made
        // the per-token cost grow with the length of the response — a few hundred
        // full-text scans on the main actor for one answer — and then discarded
        // the result on the throttle anyway for all but ~60 of them.
        let now = Date()
        guard now.timeIntervalSince(progress.buffer.lastFlushTime) >= 0.016 else { return }

        let previewText = ResponseStreamingPreviewPolicy.normalizedStreamingPreviewText(
            ResponsePreviewText(rawValue: progress.state.fullText), preserveFormatting: policy.requiresCode
        )
        guard ResponseStreamingPreviewPolicy.shouldDisplayStreamingPreview(ResponseStreamingPreviewRequest(
            text: ResponsePreviewText(rawValue: previewText),
            question: turn.text,
            expectedLanguage: turn.expectedAnswerLanguage,
            policy: policy
        )) else {
            return
        }

        setStreamingText(previewText)
        progress.state.previewShown = true
        EventBus.shared.publish(.responseToken(token: progress.buffer.tokenBuffer, responseId: responseId))
        progress.buffer.tokenBuffer = ""
        progress.buffer.lastFlushTime = now
    }

    private func streamHealthAllowsContinuation(progress: StreamProgress) -> Bool {
        guard progress.state.fullText.count - progress.buffer.lastHealthCheckLength >= AppConfig.streamHealthCheckIntervalChars else {
            return true
        }

        progress.buffer.lastHealthCheckLength = progress.state.fullText.count
        let health = ResponseQualityValidator.streamCheckpoint(
            progress.state.fullText,
            question: turn.text,
            expectedLanguage: turn.expectedAnswerLanguage
        )
        guard health != .degenerate else {
            let textLength = progress.state.fullText.count
            AppLogger.ai.warning("Stream health: degenerate output detected at \(textLength) chars. Aborting stream.")
            progress.state.streamDegenerate = true
            return false
        }
        return true
    }

    /// Returns true when it put text on the screen.
    private func flushRemainingBuffer(_ tokenBuffer: String, state: ResponseStreamConsumptionState) -> Bool {
        guard !tokenBuffer.isEmpty else { return false }

        let previewText = ResponseStreamingPreviewPolicy.normalizedStreamingPreviewText(
            ResponsePreviewText(rawValue: state.fullText), preserveFormatting: policy.requiresCode
        )
        let willAccept = !state.streamTimedOut &&
            !state.streamDegenerate &&
            ResponseStreamingPreviewPolicy.shouldAcceptCompletedStream(
                ResponseCompletedStream(fullText: state.fullText, finishedCleanly: state.finishedCleanly)
            )

        if ResponseStreamingPreviewPolicy.shouldDisplayStreamingPreview(ResponseStreamingPreviewRequest(
            text: ResponsePreviewText(rawValue: previewText),
            question: turn.text,
            expectedLanguage: turn.expectedAnswerLanguage,
            policy: policy
        )) || willAccept {
            setStreamingText(previewText)
            EventBus.shared.publish(.responseToken(token: tokenBuffer, responseId: responseId))
            return !previewText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return false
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

    /// The stream's live state, held by reference so the consuming loop and the
    /// timeout monitor observe the *same* values.
    ///
    /// Both used to take `inout` parameters over two local `var`s. `state` was
    /// captured by the monitor's closure and so did propagate, but `buffer` was
    /// passed by value into `monitorStreamTimeouts`, which then held that copy
    /// for the life of the loop — `lastTokenTime` never advanced, so the idle
    /// timeout fired on any answer that streamed for longer than the timeout.
    /// The `inout` form was also unsound on its own terms: the monitor held an
    /// exclusive access to `state` across every `await`, overlapping the loop's
    /// own access on each token.
    ///
    /// `@MainActor` on the enclosing type confines both accessors to the main
    /// actor, so a plain class needs no further synchronization.
    private final class StreamProgress {
        var state = ResponseStreamConsumptionState(
            fullText: "",
            finishedCleanly: false,
            streamTimedOut: false,
            streamDegenerate: false,
            usage: nil,
            ttftMs: nil
        )
        var buffer = StreamBuffer()
    }

    private struct StreamTimeoutPolicy {
        let idleTimeout: TimeInterval
        let abortDeadline: Date

        init(model: AIModel) {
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
