import Foundation
import MeetingFlowCore

// MARK: - StreamingGapRecorder

/// The audio a live lane sent since the provider last committed a turn, so the
/// words are not lost when the socket dies before that turn ends.
///
/// The batch fallback that takes over after a disconnect only hears audio
/// captured from then on. Everything in the open turn — usually the question
/// being asked — existed only on the dead socket. `StreamingLaneEngine` records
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
    private let ledger = StreamingGapLedger(
        sampleRate: UInt32(AppConfig.audioSampleRate),
        maxSeconds: AppConfig.streamingGapRecoverySeconds,
        energyThreshold: AppConfig.vadThreshold
    )

    func record(_ samples: [Float]) {
        ledger.record(samples: samples)
    }

    /// Any frame from the relay: the socket is alive.
    func markReply() {
        ledger.markReply()
    }

    /// The provider started or is drafting a turn it has not ended.
    func markTurnOpen() {
        ledger.markTurnOpen()
    }

    /// The lane is being closed because it stopped answering speech.
    func markStalled() {
        ledger.markStalled()
    }

    /// The provider ended a turn: what was sent is transcribed.
    func markCommitted() {
        ledger.markCommitted()
    }

    var speechSecondsWithoutReply: TimeInterval {
        return ledger.speechSecondsWithoutReply()
    }

    /// Speech sent since the last committed turn, trimmed to the speech, and
    /// the recorder emptied. Empty when there was none, or when the provider
    /// had no turn open and was still answering: it heard that audio (echo,
    /// noise) and judged it not to be speech.
    func takeUncommittedSpeech() -> [Float] {
        return ledger.takeUncommittedSpeech()
    }

    func clear() {
        ledger.clear()
    }
}
