import Foundation
#if canImport(MeetingFlowCore)
import MeetingFlowCore
#endif

// MARK: - StreamingGapRecorder

/// The audio a live lane sent since the provider last committed a turn, so the
/// words are not lost when the socket dies before that turn ends.
///
/// The batch fallback that takes over after a disconnect only hears audio
/// captured from then on. Everything in the open turn — usually the question
/// being asked — existed only on the dead socket. `DeepgramFluxEngine` records
/// what it sends here; `STTService` takes the speech out on disconnect and
/// transcribes it with the batch engine.
///
/// It also measures loud audio sent with nothing at all coming back, which is
/// how an open-but-dead socket looks (see
/// `AppConfig.streamingReplyStallSpeechSeconds`).
///
/// The state lives in the shared core's `StreamingGapLedger`, which locks
/// internally, so this is safe to call from the audio path and the actor.
final class StreamingGapRecorder: @unchecked Sendable {
    #if canImport(MeetingFlowCore)
    private let ledger = StreamingGapLedger(
        sampleRate: UInt32(AppConfig.audioSampleRate),
        maxSeconds: AppConfig.streamingGapRecoverySeconds,
        energyThreshold: AppConfig.vadThreshold
    )
    #endif

    func record(_ samples: [Float]) {
        #if canImport(MeetingFlowCore)
        ledger.record(samples: samples)
        #endif
    }

    /// Any frame from the relay: the socket is alive.
    func markReply() {
        #if canImport(MeetingFlowCore)
        ledger.markReply()
        #endif
    }

    /// The provider started or is drafting a turn it has not ended.
    func markTurnOpen() {
        #if canImport(MeetingFlowCore)
        ledger.markTurnOpen()
        #endif
    }

    /// The lane is being closed because it stopped answering speech.
    func markStalled() {
        #if canImport(MeetingFlowCore)
        ledger.markStalled()
        #endif
    }

    /// The provider ended a turn: what was sent is transcribed.
    func markCommitted() {
        #if canImport(MeetingFlowCore)
        ledger.markCommitted()
        #endif
    }

    var speechSecondsWithoutReply: TimeInterval {
        #if canImport(MeetingFlowCore)
        return ledger.speechSecondsWithoutReply()
        #else
        return 0
        #endif
    }

    /// Speech sent since the last committed turn, trimmed to the speech, and
    /// the recorder emptied. Empty when there was none, or when the provider
    /// had no turn open and was still answering: it heard that audio (echo,
    /// noise) and judged it not to be speech.
    func takeUncommittedSpeech() -> [Float] {
        #if canImport(MeetingFlowCore)
        return ledger.takeUncommittedSpeech()
        #else
        return []
        #endif
    }

    func clear() {
        #if canImport(MeetingFlowCore)
        ledger.clear()
        #endif
    }
}
