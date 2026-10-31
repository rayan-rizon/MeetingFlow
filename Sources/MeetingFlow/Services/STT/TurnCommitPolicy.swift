import Foundation

/// What is known when the speech-end timer fires for one lane.
///
/// `STTService` reads these from its pipelines and passes the elapsed time in, so the
/// decision never looks at a clock or at a lane.
struct TurnCommitFacts: Sendable {
    /// Speech is still being said, or an echo has not closed the segment yet.
    var isSpeechActive: Bool
    /// Finals still being transcribed, recovered speech included.
    var pendingFinalCount: Int
    var hasConfirmedText: Bool
}

enum TurnCommit {
    enum Decision: Equatable, Sendable {
        /// Finals are chained, so what is running or being said comes after this
        /// turn and belongs to the next. Commit again when they land.
        case waitForSpeechToSettle
        /// The recognizer heard nothing worth a turn (a cough, a chair).
        case discardEmptySegment
        /// A mic line that overlapped the speaker waits for their words, then asks again.
        case holdForSpeakerWords
        /// File the turn. `asSpeaker` re-files a mic line whose wait ended with
        /// the other side's audio as the likelier source.
        case commit(asSpeaker: Bool)
    }
}

/// The order in which the commit timer rules on an accumulated transcript.
enum TurnCommitPolicy {
    /// `attribution` is asked for only once the turn is known to be committable, and returns
    /// `nil` for a lane that never waits on the other side. Gathering it stamps the start of
    /// the wait, so it must not run for a turn that is about to be postponed or dropped.
    static func decide(
        _ facts: TurnCommitFacts,
        attribution: () -> STTService.CandidateAttributionDeferralContext? = { nil }
    ) -> TurnCommit.Decision {
        let pending = STTService.TurnCommitContext(
            isSpeechActive: facts.isSpeechActive,
            pendingFinalCount: facts.pendingFinalCount,
            hasConfirmedText: facts.hasConfirmedText,
            isDeferred: false
        )
        if STTService.shouldDeferTurnCommit(pending) { return .waitForSpeechToSettle }
        // A segment the recognizer heard as nothing must not stay open: the candidate's next
        // real sentence inherited its start time and was filed above the question it answered.
        guard facts.hasConfirmedText else { return .discardEmptySegment }

        guard let context = attribution() else { return .commit(asSpeaker: false) }
        if STTService.shouldDeferCandidateAttribution(context) { return .holdForSpeakerWords }
        return .commit(asSpeaker: STTService.shouldResolveCandidateAsInterviewerAfterDeferral(context))
    }
}
