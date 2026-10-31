import Foundation

/// A streamed answer when its stream ended.
struct StreamTextState {
    var fullText: String
    var finishedCleanly: Bool
    var streamTimedOut: Bool
    var streamDegenerate: Bool
    /// Metrics reported by this stream's own terminal event.
    var usage: AITokenUsage?
    var ttftMs: Int?
}

enum StreamRecoveryOutcome {
    case ready(StreamTextState)
    /// Nothing usable could be recovered; the failure is shown, not a fragment.
    case needsTemplateFallback
}

/// What becomes of a streamed answer that did not end well.
///
/// Four rungs, in this order: the stream timed out, it went degenerate, it ended
/// without its terminal marker, or it reads as cut off. Each keeps the text,
/// asks for it again once, or gives up. An answer recovered by an earlier rung is
/// whole, so the later rungs pass it through and nothing is paid for twice.
///
/// Asking again is the caller's business: `regenerate` is one ordinary request
/// for the same answer, `qualityRetry` the budgeted retry on the cheaper model.
/// Both are handed in, so the ladder holds no model, no session counters and no
/// generation identity.
@MainActor
struct StreamRecovery {
    let policy: AdaptiveResponsePolicy
    /// One ordinary request for the same answer; `nil` when it returned nothing.
    let regenerate: @MainActor () async throws -> String?
    /// The budgeted quality retry; `nil` when it is spent, superseded or failed.
    let qualityRetry: @MainActor () async -> String?

    func recover(_ initialState: StreamTextState) async throws -> StreamRecoveryOutcome {
        guard let timedOutState = try await recoverTimedOutState(initialState),
              let degenerateState = await recoverDegenerateState(timedOutState),
              let completedState = try await recoverUncleanCompletedState(degenerateState),
              let cutOffState = try await recoverCutOffState(completedState) else {
            return .needsTemplateFallback
        }

        return .ready(cutOffState)
    }

    // MARK: - Rung 1: timed out

    private func recoverTimedOutState(_ initialState: StreamTextState) async throws -> StreamTextState? {
        guard initialState.streamTimedOut else { return initialState }

        var state = initialState
        state.fullText = ResponseTextProcessor.truncateToLastCompleteSentence(ResponseText(state.fullText))

        if isCutOffAfterTimeout(state.fullText) {
            AppLogger.ai.warning("Timed-out stream appears cut off. Attempting non-stream recovery.")
            guard let recovered = try await recoverCutOff() else {
                return nil
            }
            state.fullText = recovered
            state.streamTimedOut = false
        }

        state.finishedCleanly = true
        return state
    }

    private func isCutOffAfterTimeout(_ text: String) -> Bool {
        !ResponseStreamingPreviewPolicy.hasTerminalEnding(ResponsePreviewText(rawValue: text)) ||
            ResponseQualityValidator.isLikelyCutOff(
                text,
                minimumWordsForSignal: ResponseStreamingBudget.cutOffSignalThreshold(for: policy)
            )
    }

    // MARK: - Rung 2: degenerate

    private func recoverDegenerateState(_ initialState: StreamTextState) async -> StreamTextState? {
        guard initialState.streamDegenerate else { return initialState }

        var state = initialState
        state.fullText = ResponseTextProcessor.truncateToLastCompleteSentence(ResponseText(state.fullText))
        let wordCount = SpokenWordCount.count(state.fullText)

        guard wordCount < 40 else {
            state.finishedCleanly = true
            state.streamTimedOut = true
            AppLogger.ai.info("Degenerate stream: delivering partial (\(wordCount) words)")
            return state
        }

        AppLogger.ai.info("Degenerate stream: insufficient content (\(wordCount) words), attempting quality retry")
        guard let retried = await qualityRetry() else {
            return nil
        }

        state.fullText = retried
        state.finishedCleanly = true
        return state
    }

    // MARK: - Rung 3: ended without its marker

    private func recoverUncleanCompletedState(_ initialState: StreamTextState) async throws -> StreamTextState? {
        guard endedWithoutItsMarker(initialState) else { return initialState }

        AppLogger.ai.warning("Answer stream ended without terminal marker. Retrying once with non-streaming generation.")
        guard let recovered = try await regenerate(),
              !recovered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        var state = initialState
        state.fullText = recovered
        return state
    }

    private func endedWithoutItsMarker(_ state: StreamTextState) -> Bool {
        !state.streamTimedOut &&
            !state.streamDegenerate &&
            !ResponseStreamingPreviewPolicy.shouldAcceptCompletedStream(
                ResponseCompletedStream(fullText: state.fullText, finishedCleanly: state.finishedCleanly)
            )
    }

    // MARK: - Rung 4: reads as cut off

    private func recoverCutOffState(_ initialState: StreamTextState) async throws -> StreamTextState? {
        guard ResponseQualityValidator.isLikelyCutOff(
            initialState.fullText,
            minimumWordsForSignal: ResponseStreamingBudget.cutOffSignalThreshold(for: policy)
        ) else { return initialState }

        AppLogger.ai.warning("Response appears cut off after stream processing. Retrying once before fallback.")
        guard let recovered = try await recoverCutOff() else {
            return nil
        }

        var state = initialState
        state.fullText = recovered
        state.streamTimedOut = false
        return state
    }

    /// Ask again, then retry for quality; the first answer that is not itself cut off wins.
    private func recoverCutOff() async throws -> String? {
        if let recovered = try await regenerate(),
           !ResponseQualityValidator.isLikelyCutOff(recovered, minimumWordsForSignal: 8) {
            return recovered
        }

        if let retried = await qualityRetry(),
           !ResponseQualityValidator.isLikelyCutOff(retried, minimumWordsForSignal: 8) {
            return retried
        }

        return nil
    }
}
