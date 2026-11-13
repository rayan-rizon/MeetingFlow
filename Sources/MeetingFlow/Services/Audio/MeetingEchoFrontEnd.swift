import Foundation
import MeetingFlowCore

typealias EchoCancellationPreference = MeetingFlowCore.EchoCancellationOverride
typealias EchoCancellationDecision = MeetingFlowCore.EchoCancellationDecision

/// Neural echo cancellation on the microphone, before any recognizer hears it.
///
/// Automatic by default: it runs for a cloud streaming mic lane while the
/// meeting's playback is captured, and stands aside only when the OS reports
/// the default output as headphones, and on the on-device Whisper path, which
/// trims echo from its own segments. The room-echo judge's level guess never
/// switches it off. The decision is the shared core's `echoCancellationDecision`. Never performs a
/// network request; any capture it cannot process in time passes through as is.
final class MeetingEchoFrontEnd: @unchecked Sendable {
    static let shared = MeetingEchoFrontEnd(observesOutputRoute: true)
    /// Absent: automatic. `true` / `false`: forced on / off (debug and support).
    static let preferenceKey = "acousticEchoCancellationEnabled"

    static func storedPreference(in defaults: UserDefaults = .standard) -> EchoCancellationPreference {
        switch defaults.object(forKey: preferenceKey) as? Bool {
        case true?: .forcedOn
        case false?: .forcedOff
        case nil: .automatic
        }
    }

    /// Captures by outcome since the meeting began, and the worker's DSP time.
    struct Report: Equatable {
        var processed = 0
        var disabled = 0
        var headphones = 0
        var notAdmitted = 0
        var silentReference = 0
        var missingReference = 0
        var deadlineMissed = 0
        var failed = 0
        var processingCount = 0
        var totalProcessingMillis = 0.0
        var maxProcessingMillis = 0.0
        var maxCaptureMillis = 0.0

        var bypassed: Int {
            disabled + headphones + notAdmitted + silentReference + missingReference + deadlineMissed + failed
        }
    }

    private let lock = NSLock()
    private var preference: EchoCancellationPreference = .automatic
    private var capturesSystemAudio = false
    private var micStreamsToCloud = false
    private var roomEchoes: Bool?
    private var output = AudioOutputRoute.Reading(kind: .unknown, detail: "unread")
    private var coreEnabled = false
    private var counts = Report()
    private let core = AcousticEchoProcessor(enabled: false)
    private var routeObserver: AudioOutputRouteObserver?

    /// `observesOutputRoute`: follow the OS default output device (the app's
    /// shared instance); tests set the route with `setOutputRoute`.
    init(observesOutputRoute: Bool = false) {
        // AEC3 is retired: the neural backend is the only one the app selects.
        // Selecting it now prepares the model on the worker, before speech.
        core.setNeuralEnabled(enabled: true)
        guard observesOutputRoute else { return }
        let observer = AudioOutputRouteObserver { [weak self] reading in self?.setOutputRoute(reading) }
        routeObserver = observer
        observer.start()
    }

    /// A new meeting: forget the last one's room verdict and counts.
    func beginMeeting() {
        lock.withLock {
            roomEchoes = nil
            counts = Report()
        }
        core.reset()
    }

    /// Pause or stop: drop the worker's reference and state, keep the counts.
    func reset() { core.reset() }

    /// What this meeting captures, and how the user or a debug override set it.
    /// Safe to call again when lanes reconnect: the worker is only reset when
    /// cancellation becomes possible or impossible.
    func configure(preference: EchoCancellationPreference, capturesSystemAudio: Bool, micStreamsToCloud: Bool) {
        let enable = lock.withLock {
            self.preference = preference
            self.capturesSystemAudio = capturesSystemAudio
            self.micStreamsToCloud = micStreamsToCloud
            // Behind headphones the worker keeps its reference, so unplugging
            // them resumes cancellation without waiting for new playback.
            let possible = decisionLocked(output: .speakers) == .cancel
            defer { coreEnabled = possible }
            return possible == coreEnabled ? nil : possible
        }
        if let enable { core.setEnabled(enabled: enable) }
    }

    func setPreference(_ preference: EchoCancellationPreference) {
        let current = lock.withLock { (capturesSystemAudio, micStreamsToCloud) }
        configure(preference: preference, capturesSystemAudio: current.0, micStreamsToCloud: current.1)
    }

    /// The room-echo judge's verdict from raw mic levels (`nil` while
    /// undecided). Diagnostics only: it does not switch cancellation off.
    func setRoomEchoes(_ echoes: Bool?) {
        lock.withLock { roomEchoes = echoes }
    }

    /// The OS default output device, read again on every route change.
    func setOutputRoute(_ reading: AudioOutputRoute.Reading) {
        let changed = lock.withLock {
            defer { output = reading }
            return output.kind != reading.kind
        }
        if changed {
            AppLogger.audio.notice("🔊 AEC output route: \(Self.name(reading.kind), privacy: .public) (\(reading.detail, privacy: .public))")
        }
    }

    var decision: EchoCancellationDecision {
        lock.withLock { decisionLocked(output: output.kind) }
    }

    var report: Report { lock.withLock { counts } }

    var diagnostics: String {
        lock.withLock {
            let c = counts
            let mean = c.processingCount > 0 ? c.totalProcessingMillis / Double(c.processingCount) : 0
            return "mode=\(Self.name(preference)) decision=\(Self.name(decisionLocked(output: output.kind))) "
                + "output=\(Self.name(output.kind))(\(output.detail)) "
                + "backend=neural roomEchoes=\(roomEchoes.map(String.init) ?? "nil") "
                + "processed=\(c.processed) bypass=\(c.bypassed) "
                + "[disabled=\(c.disabled) headphones=\(c.headphones) notAdmitted=\(c.notAdmitted) "
                + "silentReference=\(c.silentReference) missingReference=\(c.missingReference) "
                + "deadline=\(c.deadlineMissed) failed=\(c.failed)] "
                + String(format: "dsp n=%d mean=%.2fms max=%.2fms capture max=%.2fms",
                         c.processingCount, mean, c.maxProcessingMillis, c.maxCaptureMillis)
        }
    }

    func render(_ chunk: AudioChunk) {
        guard lock.withLock({ coreEnabled }), chunk.sampleRate == 16_000,
              let stamp = chunk.captureEndTimestamp, let endMs = Self.milliseconds(stamp) else { return }
        core.pushRender(samples: chunk.samples, endMs: endMs)
    }

    func capture(_ chunk: AudioChunk) -> AudioChunk {
        let decision = self.decision
        guard decision == .cancel else {
            lock.withLock {
                if decision == .headphones { counts.headphones += 1 } else { counts.disabled += 1 }
            }
            return chunk
        }
        guard chunk.sampleRate == 16_000, let stamp = chunk.captureEndTimestamp,
              let endMs = Self.milliseconds(stamp) else {
            lock.withLock { counts.notAdmitted += 1 }
            return chunk
        }
        let started = DispatchTime.now().uptimeNanoseconds
        let result = core.processCapture(samples: chunk.samples, endMs: endMs)
        let captureMillis = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
        lock.withLock { record(result, captureMillis: captureMillis) }
        guard result.processed else { return chunk }
        return AudioChunk(samples: result.samples, sampleRate: chunk.sampleRate, timestamp: chunk.timestamp,
                          captureEndTimestamp: stamp, echoProcessed: true)
    }

    private func decisionLocked(output: AudioOutputKind) -> EchoCancellationDecision {
        echoCancellationDecision(preference: preference, capturesSystemAudio: capturesSystemAudio,
                                 micStreamsToCloud: micStreamsToCloud, output: output)
    }

    private func record(_ result: EchoResult, captureMillis: Double) {
        counts.maxCaptureMillis = max(counts.maxCaptureMillis, captureMillis)
        switch result.bypass {
        case .processed:
            counts.processed += 1
            let millis = Double(result.processingMicros) / 1_000
            counts.processingCount += 1
            counts.totalProcessingMillis += millis
            counts.maxProcessingMillis = max(counts.maxProcessingMillis, millis)
        case .disabled: counts.disabled += 1
        case .notAdmitted: counts.notAdmitted += 1
        case .silentReference: counts.silentReference += 1
        case .missingReference: counts.missingReference += 1
        case .deadlineMissed: counts.deadlineMissed += 1
        case .processingFailed: counts.failed += 1
        }
    }

    private static func name(_ preference: EchoCancellationPreference) -> String {
        switch preference {
        case .automatic: "automatic"
        case .forcedOn: "forcedOn"
        case .forcedOff: "forcedOff"
        }
    }

    private static func name(_ decision: EchoCancellationDecision) -> String {
        switch decision {
        case .cancel: "cancel"
        case .forcedOff: "forcedOff"
        case .noSystemAudio: "noSystemAudio"
        case .onDeviceMic: "onDeviceMic"
        case .headphones: "headphones"
        }
    }

    private static func name(_ kind: AudioOutputKind) -> String {
        switch kind {
        case .unknown: "unknown"
        case .speakers: "speakers"
        case .headphones: "headphones"
        }
    }

    private static func milliseconds(_ date: Date) -> UInt64? {
        let value = date.timeIntervalSince1970 * 1000
        guard value.isFinite, value >= 0, value < Double(UInt64.max) else { return nil }
        return UInt64(value)
    }
}
