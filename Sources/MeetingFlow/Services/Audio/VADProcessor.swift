import Foundation
import MeetingFlowCore   // Shared Rust core (UniFFI) — multi-feature VAD state machine

// MARK: - VADProcessor

/// Energy-based Voice Activity Detector with adaptive silence hangover.
/// Uses a high fixed threshold with DC-offset removal to cleanly separate
/// speech from background noise (fans, AC, room hum).
///
/// **Adaptive hangover**: After detecting speech, the silence hangover dynamically
/// extends based on how long the speaker has been talking. This prevents cutting
/// mid-sentence during natural pauses (breathing, thinking) while still ending
/// quickly for genuinely finished utterances.
public final class VADProcessor: @unchecked Sendable {

    /// The shared Rust VAD state machine. Detection logic lives here; the Swift
    /// class is a thin platform façade that maps types and keeps the public API.
    private let rustVad: MeetingFlowCore.VadProcessor

    // MARK: - Init

    public init(
        energyThreshold: Float = AppConfig.vadThreshold,
        silenceHangoverMs: Int = AppConfig.vadSilenceHangoverMs,
        speechOnsetMs: Int = AppConfig.vadSpeechOnsetMs
    ) {
        self.rustVad = MeetingFlowCore.VadProcessor(
            energyThreshold: energyThreshold,
            silenceHangoverMs: Int32(silenceHangoverMs),
            speechOnsetMs: Int32(speechOnsetMs)
        )
    }

    // MARK: - Public API

    public func process(_ chunk: AudioChunk) -> VADDecision {
        // The shared Rust `VadProcessor` holds its state behind a `Mutex`, so
        // this path needs no lock of its own.
        let decision = rustVad.process(samples: chunk.samples)
        return VADDecision(isSpeech: decision.isSpeech, event: Self.mapEvent(decision.event))
    }

    /// Map the shared Rust VAD event to the app's `AppEvent`.
    private static func mapEvent(_ event: MeetingFlowCore.VadEvent?) -> AppEvent? {
        guard let event else { return nil }
        switch event {
        case .speechStarted:
            return .speechStarted
        case .speechEnded(let durationSeconds):
            return .speechEnded(duration: durationSeconds)
        }
    }

    public func reset() {
        rustVad.reset()
    }
}

// MARK: - VAD Decision

/// The result of a VAD frame analysis.
public struct VADDecision: Sendable {
    /// Whether the current frame contains speech.
    public let isSpeech: Bool
    /// If a state transition occurred, the corresponding `AppEvent`.
    public let event: AppEvent?
}
