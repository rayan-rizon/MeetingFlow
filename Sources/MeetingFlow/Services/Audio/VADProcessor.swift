import Foundation
import Accelerate
#if canImport(MeetingFlowCore)
import MeetingFlowCore   // Shared Rust core (UniFFI) — multi-feature VAD state machine
#endif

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

    // MARK: - State

    private enum VADState {
        case silence
        case speech
    }

    /// Guards every mutable field below.
    ///
    /// The type is `@unchecked Sendable`, which is a promise the compiler cannot
    /// verify — and one this state machine could not previously keep: `process`
    /// reads and writes `currentState`, both frame counters and the noise floor
    /// with no synchronization at all. It happens to be called from one queue
    /// per source today, so the hazard is latent rather than active, but a
    /// `@unchecked Sendable` type that is only safe by convention is exactly the
    /// kind that breaks when the caller is later moved off the main actor.
    /// `os_unfair_lock` would be cheaper still; `NSLock` is used because the
    /// contended case here is a rare and short critical section either way.
    private let stateLock = NSLock()

    private var currentState: VADState = .silence
    private var silentFrameCount: Int = 0
    private var speechFrameCount: Int = 0
    private let basesilenceHangoverFrames: Int
    private let speechOnsetFrames: Int
    private let energyThreshold: Float

    /// Tracks total speech frames in the current segment for adaptive hangover.
    private var totalSpeechFramesInSegment: Int = 0

    // P1: Enhanced spectral features for improved accuracy
    /// Exponentially-weighted adaptive noise floor — updates only during confirmed silence.
    private var adaptiveNoiseFloor: Float = 0.0
    private var noiseFloorInitialized: Bool = false
    private let noiseFloorAlpha: Float = 0.05          // Slow adaptation

    /// Previous frame's spectral magnitude for spectral flux calculation.
    private var previousSpectralMagnitude: [Float] = []

    /// Extended hangover frames used when the speaker has been talking for a while.
    /// Computed dynamically: longer speech → longer hangover (up to 2x base).
    private var effectiveHangoverFrames: Int {
        let framesPerSecond = 1.0 / AppConfig.audioChunkDuration
        let threeSecFrames = Int(3.0 * framesPerSecond)
        let sixSecFrames = Int(6.0 * framesPerSecond)

        if totalSpeechFramesInSegment > sixSecFrames {
            return basesilenceHangoverFrames * 2
        } else if totalSpeechFramesInSegment > threeSecFrames {
            return Int(Double(basesilenceHangoverFrames) * 1.5)
        }
        return basesilenceHangoverFrames
    }

    // MARK: - Rust core delegate (shared detection logic)

    #if canImport(MeetingFlowCore)
    /// The shared Rust VAD state machine. Detection logic lives here; the Swift
    /// class is a thin platform façade that maps types and keeps the public API.
    private let rustVad: MeetingFlowCore.VadProcessor
    #endif

    // MARK: - Init

    public init(
        energyThreshold: Float = AppConfig.vadThreshold,
        silenceHangoverMs: Int = AppConfig.vadSilenceHangoverMs,
        speechOnsetMs: Int = AppConfig.vadSpeechOnsetMs
    ) {
        self.energyThreshold = energyThreshold
        let framesPerSecond = 1.0 / AppConfig.audioChunkDuration
        self.basesilenceHangoverFrames = max(1, Int(ceil(Double(silenceHangoverMs) / 1000.0 * framesPerSecond)))
        self.speechOnsetFrames = max(1, Int(ceil(Double(speechOnsetMs) / 1000.0 * framesPerSecond)))
        #if canImport(MeetingFlowCore)
        self.rustVad = MeetingFlowCore.VadProcessor(
            energyThreshold: energyThreshold,
            silenceHangoverMs: Int32(silenceHangoverMs),
            speechOnsetMs: Int32(speechOnsetMs)
        )
        #endif
    }

    // MARK: - Public API

    public func process(_ chunk: AudioChunk) -> VADDecision {
        #if canImport(MeetingFlowCore)
        // The shared Rust `VadProcessor` holds its state behind a `Mutex`, so
        // this path needs no lock of its own.
        let decision = rustVad.process(samples: chunk.samples)
        return VADDecision(isSpeech: decision.isSpeech, event: Self.mapEvent(decision.event))
        #else
        stateLock.lock()
        defer { stateLock.unlock() }
        return processLocked(chunk)
        #endif
    }

    #if !canImport(MeetingFlowCore)
    /// The energy/ZCR/flux state machine. Call only with `stateLock` held.
    private func processLocked(_ chunk: AudioChunk) -> VADDecision {
        let energy = shortTermEnergy(chunk.samples)
        let zcr = zeroCrossingRate(chunk.samples)
        let flux = spectralFlux(chunk.samples)

        // P1: Adaptive noise floor estimation
        updateNoiseFloor(energy: energy)

        // P1: Multi-feature speech decision
        // Primary: energy above adaptive threshold
        // Secondary: ZCR in voiced speech range (not too high = noise, not too low = silence)
        // Tertiary: spectral flux indicates spectral change
        let dynamicThreshold = max(energyThreshold, adaptiveNoiseFloor * 3.5)
        let energyPass = energy > dynamicThreshold
        let zcrSpeechRange = zcr > 0.02 && zcr < 0.45  // Voiced speech ZCR range
        let spectralActivity = flux > 0.01               // Non-trivial spectral change

        // Require energy + at least one supporting feature for speech
        let isSpeechFrame = energyPass && (zcrSpeechRange || spectralActivity)

        switch currentState {
        case .silence:
            if isSpeechFrame {
                speechFrameCount += 1
                silentFrameCount = 0
                if speechFrameCount >= speechOnsetFrames {
                    currentState = .speech
                    speechFrameCount = 0
                    totalSpeechFramesInSegment = 0
                    AppLogger.audio.debug("VAD: speech started (energy=\(energy, privacy: .public) zcr=\(zcr, privacy: .public) flux=\(flux, privacy: .public))")
                    return VADDecision(isSpeech: true, event: .speechStarted)
                }
            } else {
                speechFrameCount = 0
            }
            return VADDecision(isSpeech: false, event: nil)

        case .speech:
            if isSpeechFrame {
                silentFrameCount = 0
                totalSpeechFramesInSegment += 1
                return VADDecision(isSpeech: true, event: nil)
            } else {
                silentFrameCount += 1
                let hangover = effectiveHangoverFrames
                if silentFrameCount >= hangover {
                    currentState = .silence
                    silentFrameCount = 0
                    speechFrameCount = 0
                    let duration = Double(hangover) * AppConfig.audioChunkDuration
                    let totalSpeechSec = Double(totalSpeechFramesInSegment) * AppConfig.audioChunkDuration
                    totalSpeechFramesInSegment = 0
                    AppLogger.audio.debug("VAD: speech ended (hangover=\(hangover) speechDuration=\(String(format: "%.1f", totalSpeechSec))s)")
                    return VADDecision(isSpeech: false, event: .speechEnded(duration: duration))
                }
                return VADDecision(isSpeech: true, event: nil)
            }
        }
    }
    #endif

    #if canImport(MeetingFlowCore)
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
    #endif

    public func reset() {
        #if canImport(MeetingFlowCore)
        rustVad.reset()
        #else
        stateLock.lock()
        defer { stateLock.unlock() }
        currentState = .silence
        silentFrameCount = 0
        speechFrameCount = 0
        totalSpeechFramesInSegment = 0
        previousSpectralMagnitude = []
        // Keep adaptive noise floor — it's useful across resets
        #endif
    }

    // MARK: - Signal Analysis

    /// RMS energy with DC offset removed (standard deviation of the signal).
    private func shortTermEnergy(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var mean: Float = 0
        vDSP_meanv(samples, 1, &mean, vDSP_Length(samples.count))
        var meanSquare: Float = 0
        vDSP_measqv(samples, 1, &meanSquare, vDSP_Length(samples.count))
        let variance = max(0, meanSquare - (mean * mean))
        return sqrt(variance)
    }

    // MARK: - P1: Enhanced Spectral Features

    /// Zero-crossing rate: fraction of adjacent samples that cross zero.
    /// Voiced speech typically has moderate ZCR (0.02-0.3).
    /// Random noise has high ZCR (>0.4), silence has very low ZCR.
    private func zeroCrossingRate(_ samples: [Float]) -> Float {
        guard samples.count > 1 else { return 0 }
        var crossings: Int = 0
        for i in 1..<samples.count {
            if (samples[i] >= 0) != (samples[i-1] >= 0) {
                crossings += 1
            }
        }
        return Float(crossings) / Float(samples.count - 1)
    }

    /// Spectral flux: measures the change in spectral magnitude between consecutive frames.
    /// High flux indicates speech onset/offset; low flux indicates steady state.
    private func spectralFlux(_ samples: [Float]) -> Float {
        guard samples.count >= 16 else { return 0 }

        // Simple spectral magnitude: sum energy in 8 sub-bands
        let bandCount = 8
        let bandSize = samples.count / bandCount
        var magnitude = [Float](repeating: 0, count: bandCount)

        for b in 0..<bandCount {
            let start = b * bandSize
            let end = min(start + bandSize, samples.count)
            var sum: Float = 0
            for i in start..<end {
                sum += samples[i] * samples[i]
            }
            magnitude[b] = sqrt(sum / Float(bandSize))
        }

        defer { previousSpectralMagnitude = magnitude }

        guard previousSpectralMagnitude.count == bandCount else {
            return 0
        }

        if previousSpectralMagnitude.allSatisfy({ $0 == 0 }) {
            return 0
        }

        // L2 distance between current and previous spectral magnitudes
        var flux: Float = 0
        for b in 0..<bandCount {
            let diff = magnitude[b] - previousSpectralMagnitude[b]
            flux += diff * diff
        }
        return sqrt(flux / Float(bandCount))
    }

    /// Update adaptive noise floor from current energy level.
    /// Only adapts during confirmed silence to avoid poisoning with speech energy.
    private func updateNoiseFloor(energy: Float) {
        if !noiseFloorInitialized {
            // Seed ONLY from a quiet frame — a loud opening frame (user already
            // speaking when the mic starts) would poison the floor and suppress
            // detection. Until a quiet frame arrives, the floor stays 0 so the
            // dynamic threshold equals the fixed energy threshold. (Parity with
            // shared Rust core vad.rs.)
            if energy <= energyThreshold {
                adaptiveNoiseFloor = energy
                noiseFloorInitialized = true
            }
            return
        }

        // Only update during silence state (don't adapt during speech)
        if currentState == .silence && speechFrameCount == 0 {
            adaptiveNoiseFloor = noiseFloorAlpha * energy + (1 - noiseFloorAlpha) * adaptiveNoiseFloor
        }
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
