import Foundation
import MeetingFlowCore   // Shared Rust core — trim_shown_answer

/// A streamed answer when its stream ended.
struct StreamTextState {
    var fullText: String
    var finishedCleanly: Bool
    var streamTimedOut: Bool
    var streamDegenerate: Bool
    /// Metrics reported by this stream's own terminal event.
    var usage: AITokenUsage?
    var ttftMs: Int?
    var finishReason: String?
    /// True when words of `fullText` really reached the screen as a preview (a
    /// preview the policy hid does not count). Shown text is committed: recovery
    /// may trim it but replaces it only when too little of it is usable. A
    /// replacement written by a request was never shown, so it clears this.
    var previewShown = false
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
/// Text the user has been shown is committed. Where a rung would ask again, a
/// shown answer cut at its last complete sentence is kept instead when that is
/// still an answer for the band (`keptShownText`), and nothing is requested. Only
/// when little or nothing usable was shown does the rung replace it.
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
        if policy.requiresCode, codeWasInterrupted(initialState) {
            return try await recoverCode(initialState)
        }
        guard let timedOutState = try await recoverTimedOutState(initialState),
              let degenerateState = await recoverDegenerateState(timedOutState),
              let completedState = try await recoverUncleanCompletedState(degenerateState),
              let cutOffState = try await recoverCutOffState(completedState) else {
            return .needsTemplateFallback
        }

        return .ready(cutOffState)
    }

    private func codeWasInterrupted(_ state: StreamTextState) -> Bool {
        MeetingFlowCore.needsCodeStreamRecovery(
            text: state.fullText,
            interrupted: state.streamTimedOut || state.streamDegenerate || !state.finishedCleanly,
            finishReason: state.finishReason
        )
    }

    private func recoverCode(_ initialState: StreamTextState) async throws -> StreamRecoveryOutcome {
        AppLogger.ai.info("Incomplete implementation; attempting one bounded recovery (finish=\(initialState.finishReason ?? "unknown", privacy: .public)).")
        guard let text = try await regenerate(),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !ResponseQualityValidator.isLikelyCutOff(text, minimumWordsForSignal: 8)
        else { return .needsTemplateFallback }

        var state = initialState
        state.fullText = text
        state.finishedCleanly = true
        state.streamTimedOut = false
        state.streamDegenerate = false
        state.finishReason = nil
        state.previewShown = false
        return .ready(state)
    }

    // MARK: - Rung 1: timed out

    private func recoverTimedOutState(_ initialState: StreamTextState) async throws -> StreamTextState? {
        guard initialState.streamTimedOut else { return initialState }

        var state = initialState
        state.fullText = ResponseTextProcessor.truncateToLastCompleteSentence(ResponseText(state.fullText))

        if isCutOffAfterTimeout(state.fullText) {
            if let kept = keptShownText(initialState) {
                AppLogger.ai.info("Timed-out stream: keeping the shown text up to its last complete sentence.")
                state.fullText = kept
            } else {
                AppLogger.ai.warning("Timed-out stream appears cut off. Attempting non-stream recovery.")
                guard let recovered = try await recoverCutOff() else {
                    return nil
                }
                state.fullText = recovered
                state.streamTimedOut = false
                state.previewShown = false
            }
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

        // Shown text is judged by what the band needs of an answer. Text nobody
        // saw keeps the fixed 40-word bar it has always had.
        let kept = keptShownText(initialState)
        if let kept {
            state.fullText = kept
        }
        guard kept != nil || (!initialState.previewShown && wordCount >= 40) else {
            AppLogger.ai.info("Degenerate stream: insufficient content (\(wordCount) words), attempting quality retry")
            guard let retried = await qualityRetry() else {
                return nil
            }

            state.fullText = retried
            state.finishedCleanly = true
            state.previewShown = false
            return state
        }

        state.finishedCleanly = true
        state.streamTimedOut = true
        AppLogger.ai.info("Degenerate stream: delivering partial (\(SpokenWordCount.count(state.fullText)) words)")
        return state
    }

    // MARK: - Rung 3: ended without its marker

    private func recoverUncleanCompletedState(_ initialState: StreamTextState) async throws -> StreamTextState? {
        guard endedWithoutItsMarker(initialState) else { return initialState }

        var state = initialState
        if let kept = keptShownText(initialState) {
            AppLogger.ai.info("Answer stream ended without terminal marker. Keeping the shown text up to its last complete sentence.")
            state.fullText = kept
            return state
        }

        AppLogger.ai.warning("Answer stream ended without terminal marker. Retrying once with non-streaming generation.")
        guard let recovered = try await regenerate(),
              !recovered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        state.fullText = recovered
        state.previewShown = false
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

        var state = initialState
        if let kept = keptShownText(initialState) {
            AppLogger.ai.info("Response reads as cut off. Keeping the shown text up to its last complete sentence.")
            state.fullText = kept
            return state
        }

        AppLogger.ai.warning("Response appears cut off after stream processing. Retrying once before fallback.")
        guard let recovered = try await recoverCutOff() else {
            return nil
        }

        state.fullText = recovered
        state.streamTimedOut = false
        state.previewShown = false
        return state
    }

    // MARK: - Shown text

    /// What of a shown answer stays, cut at its last complete sentence: `nil` when
    /// nothing was shown, or when that is not an answer for the band.
    ///
    /// "An answer for the band" is the core's measure (`trimShownAnswer`): at least
    /// half the band's minimum words (the ratio `needsMoreResponseDepth` already
    /// uses, without its six-word floor so a finished "Got it." still counts), a
    /// finished sentence, and no cut-off signal at this band's
    /// `cutOffSignalThreshold`. Below that, too little was shown to be worth
    /// keeping and the rung asks again, as it does for text nobody saw.
    private func keptShownText(_ state: StreamTextState) -> String? {
        guard state.previewShown else { return nil }
        return MeetingFlowCore.trimShownAnswer(
            text: state.fullText,
            minWords: UInt32(max(policy.minWords, 0)),
            cutOffSignalWords: UInt32(max(ResponseStreamingBudget.cutOffSignalThreshold(for: policy), 0))
        )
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
