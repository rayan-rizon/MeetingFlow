import Foundation
import MeetingFlowCore

/// One shared worker before either local or cloud transcription. Off until
/// real double-talk quality gates pass; never performs a network request.
final class MeetingEchoFrontEnd: @unchecked Sendable {
    static let shared = MeetingEchoFrontEnd()
    static let preferenceKey = "acousticEchoCancellationEnabled"
    static let neuralPreferenceKey = "neuralEchoPreviewEnabled"
    private let lock = NSLock()
    private var enabled = false
    private var neuralEnabled = false
    private var processedChunks = 0
    private var bypassedChunks = 0
    private let core = AcousticEchoProcessor(enabled: false)

    init() {
        // Prepare a selected preview while the app is idle, before first speech.
        setNeuralEnabled(UserDefaults.standard.bool(forKey: Self.neuralPreferenceKey))
    }

    func setNeuralEnabled(_ enabled: Bool) {
        lock.withLock { neuralEnabled = enabled }
        core.setNeuralEnabled(enabled: enabled)
    }
    func setEnabled(_ enabled: Bool) {
        setNeuralEnabled(UserDefaults.standard.bool(forKey: Self.neuralPreferenceKey))
        lock.withLock { self.enabled = enabled }
        core.setEnabled(enabled: enabled)
    }
    func reset() {
        lock.withLock { processedChunks = 0; bypassedChunks = 0 }
        core.reset()
    }
    var diagnostics: String {
        lock.withLock { "enabled=\(enabled) neural=\(neuralEnabled) processed=\(processedChunks) bypass=\(bypassedChunks)" }
    }

    func render(_ chunk: AudioChunk) {
        guard lock.withLock({ enabled }), chunk.sampleRate == 16_000,
              let stamp = chunk.captureEndTimestamp, let endMs = Self.milliseconds(stamp) else { return }
        core.pushRender(samples: chunk.samples, endMs: endMs)
    }

    func capture(_ chunk: AudioChunk) -> AudioChunk {
        guard lock.withLock({ enabled }), chunk.sampleRate == 16_000,
              let stamp = chunk.captureEndTimestamp, let endMs = Self.milliseconds(stamp) else { return chunk }
        let result = core.processCapture(samples: chunk.samples, endMs: endMs)
        lock.withLock {
            if result.processed { processedChunks += 1 } else { bypassedChunks += 1 }
        }
        guard result.processed else { return chunk }
        return AudioChunk(samples: result.samples, sampleRate: chunk.sampleRate, timestamp: chunk.timestamp,
                          captureEndTimestamp: stamp, echoProcessed: true)
    }

    private static func milliseconds(_ date: Date) -> UInt64? {
        let value = date.timeIntervalSince1970 * 1000
        guard value.isFinite, value >= 0, value < Double(UInt64.max) else { return nil }
        return UInt64(value)
    }
}
