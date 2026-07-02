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

    private static func appendToken(_ token: StreamToken, to accumulated: inout String) {
        guard !token.text.isEmpty else { return }

        if let lastChar = accumulated.last,
           let firstChar = token.text.first,
           shouldInsertBoundarySpace(TokenBoundary(previous: lastChar, next: firstChar)) {
            accumulated.append(" ")
        }

        accumulated.append(token.text)
    }

    private static func shouldInsertBoundarySpace(_ boundary: TokenBoundary) -> Bool {
        guard !boundary.previous.isWhitespace, !boundary.next.isWhitespace else { return false }
        return isWordBoundary(boundary) || isPunctuationWordBoundary(boundary)
    }

    private static func isWordBoundary(_ boundary: TokenBoundary) -> Bool {
        (boundary.previous.isLetter || boundary.previous.isNumber) &&
            (boundary.next.isLetter || boundary.next.isNumber)
    }

    private static func isPunctuationWordBoundary(_ boundary: TokenBoundary) -> Bool {
        guard let scalar = boundary.previous.unicodeScalars.first else { return false }
        let isPunctuation = CharacterSet.punctuationCharacters.contains(scalar)
        let isClosingBrace = [")", "]", "}", "\""].contains(boundary.previous)
        return isPunctuation && !isClosingBrace && (boundary.next.isLetter || boundary.next.isNumber)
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

    private struct TokenBoundary {
        let previous: Character
        let next: Character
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
