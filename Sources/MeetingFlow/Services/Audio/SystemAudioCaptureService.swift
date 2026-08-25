import AVFoundation
import Combine
import Foundation
import ScreenCaptureKit

// MARK: - SystemAudioCaptureService

/// Captures system audio output (e.g., Zoom/Meet/Teams speaker audio) using ScreenCaptureKit.
/// This lets Meeting Flow "hear" the interviewer's voice through the system speakers/headphones,
/// complementing the microphone capture of the candidate's voice.
///
/// Requires macOS 13+ and the Screen Recording permission.
/// The captured audio is published as `AudioChunk` events via `EventBus` using the
/// `.systemAudioChunkReady` event, keeping it separate from mic audio.
@MainActor
public final class SystemAudioCaptureService: NSObject, ObservableObject {

    // MARK: - Published State

    @Published public private(set) var isCapturing = false
    @Published public private(set) var hasScreenRecordingPermission = false

    // MARK: - Private

    private var stream: SCStream?
    private var streamOutput: SystemAudioStreamOutput?
    private var streamDelegate: SystemAudioStreamDelegate?
    private let outputClock = SystemAudioOutputClock()
    private let audioAccumulator = AudioChunkAccumulator()
    private let onUnexpectedStop: @MainActor @Sendable (Error) -> Void

    /// The time at which ScreenCaptureKit reported a successful start.
    /// Used by the app-level health monitor to distinguish startup grace from
    /// a stream that has gone quiet after working normally.
    public private(set) var captureStartedAt: Date?

    /// Last decoded audio buffer received from ScreenCaptureKit.
    /// A stream can remain `isCapturing == true` while its output queue has
    /// disappeared, so this is the signal the live UI can trust.
    public var lastAudioOutputAt: Date? {
        outputClock.lastOutputAt
    }

    public override convenience init() {
        self.init(onUnexpectedStop: { _ in })
    }

    public init(onUnexpectedStop: @escaping @MainActor @Sendable (Error) -> Void) {
        self.onUnexpectedStop = onUnexpectedStop
        super.init()
    }

    // MARK: - Permission

    /// Check if we have Screen Recording permission (required for system audio capture).
    /// Uses a lightweight check without creating a full SCShareableContent query.
    public func checkPermission() async -> Bool {
        do {
            _ = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            hasScreenRecordingPermission = true
            return true
        } catch {
            AppLogger.audio.warning("Screen Recording permission not granted: \(error.localizedDescription)")
            hasScreenRecordingPermission = false
            return false
        }
    }

    // MARK: - Start Capture

    /// Start capturing system audio output via ScreenCaptureKit.
    public func startCapture() async throws {
        guard !isCapturing else { return }

        captureStartedAt = nil
        outputClock.reset()

        // 1. Check if we can get shareable content (this triggers the prompt if needed)
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            hasScreenRecordingPermission = true
            AppLogger.audio.info("✅ System audio: Screen Recording permission confirmed")
        } catch {
            AppLogger.audio.error("❌ System audio: Screen Recording permission denied or SCK failed: \(error.localizedDescription)")
            hasScreenRecordingPermission = false
            throw AppError.audioPermissionDenied
        }

        // 2. Pick the main display
        guard let display = content.displays.first else {
            AppLogger.audio.error("❌ System audio: No display found")
            throw AppError.audioInputUnavailable
        }
        AppLogger.audio.info("📺 System audio: Using display \(display.displayID)")

        // 3. Configure the stream — audio plus a tiny, discarded screen lane.
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = Int(AppConfig.audioSampleRate) // 16kHz
        config.channelCount = 1
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        AppLogger.audio.info("🔧 System audio config: sampleRate=\(config.sampleRate) channels=\(config.channelCount)")

        // 4. Create stream with delegate to catch errors
        let delegate = SystemAudioStreamDelegate { [weak self] error in
            Task { @MainActor [weak self] in
                self?.handleUnexpectedStop(error)
            }
        }
        self.streamDelegate = delegate

        let stream = SCStream(filter: filter, configuration: config, delegate: delegate)

        // 5. Create output handler — accumulator handles threading
        let accumulator = self.audioAccumulator
        let outputClock = self.outputClock
        let output = SystemAudioStreamOutput(
            onSamples: { samples in
                accumulator.append(samples: samples)
            },
            onOutput: {
                outputClock.markOutput()
            }
        )
        self.streamOutput = output

        let processingQueue = DispatchQueue(
            label: "com.interviewai.systemaudio.processing",
            qos: .userInitiated
        )
        // On macOS 14, this configuration does not expose a capturesVideo
        // switch. Register the same lightweight delegate for the 2×2 screen
        // lane so ScreenCaptureKit has an output target instead of logging a
        // missing remote video queue on every frame. The delegate discards
        // screen samples immediately.
        try stream.addStreamOutput(output, type: SCStreamOutputType.screen, sampleHandlerQueue: processingQueue)
        try stream.addStreamOutput(output, type: SCStreamOutputType.audio, sampleHandlerQueue: processingQueue)

        AppLogger.audio.info("🚀 System audio: Starting SCStream capture...")
        do {
            try await stream.startCapture()
        } catch {
            streamOutput = nil
            streamDelegate = nil
            throw error
        }

        self.stream = stream
        isCapturing = true
        captureStartedAt = Date()
        AppLogger.audio.info("✅ System audio capture STARTED successfully via ScreenCaptureKit")
    }

    // MARK: - Stop Capture

    public func stopCapture() {
        guard isCapturing || stream != nil else { return }

        let streamToStop = stream
        stream = nil
        streamOutput = nil
        streamDelegate = nil
        isCapturing = false
        captureStartedAt = nil
        audioAccumulator.reset()

        Task {
            do {
                try await streamToStop?.stopCapture()
            } catch {
                AppLogger.audio.warning("System audio stop error: \(error.localizedDescription)")
            }
            AppLogger.audio.info("System audio capture stopped")
        }
    }

    private func handleUnexpectedStop(_ error: Error) {
        guard isCapturing else { return }

        stream = nil
        streamOutput = nil
        streamDelegate = nil
        isCapturing = false
        captureStartedAt = nil
        audioAccumulator.reset()
        AppLogger.audio.error("❌ System audio capture stopped unexpectedly: \(error.localizedDescription, privacy: .public)")
        onUnexpectedStop(error)
    }
}

/// Deterministic policy for detecting a ScreenCaptureKit stream whose output
/// queue has stopped delivering decoded audio while the stream still reports
/// itself as capturing.
public enum SystemAudioOutputHealth {
    /// Give ScreenCaptureKit a short window to create its output queue after a
    /// successful `startCapture()` call.
    public static let startupGracePeriod: TimeInterval = 6

    /// Once output has been observed, this is the maximum acceptable silence
    /// from the output queue before the stream should be rebuilt.
    public static let stallTimeout: TimeInterval = 4

    public static func requiresRecovery(
        lastOutputAt: Date?,
        startedAt: Date,
        now: Date
    ) -> Bool {
        if let lastOutputAt {
            return now.timeIntervalSince(lastOutputAt) >= stallTimeout
        }
        return now.timeIntervalSince(startedAt) >= startupGracePeriod
    }
}

/// Thread-safe clock shared by the ScreenCaptureKit callback queue and the
/// main-actor health monitor. It deliberately stores timestamps only; the UI
/// never receives one task per audio buffer.
private final class SystemAudioOutputClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date?

    var lastOutputAt: Date? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func reset() {
        lock.lock()
        value = nil
        lock.unlock()
    }

    func markOutput(at date: Date = Date()) {
        lock.lock()
        value = date
        lock.unlock()
    }
}

enum SystemAudioCaptureRetryPolicy {
    static let maxAttempts = 3

    static func delaySeconds(forAttempt attempt: Int) -> TimeInterval? {
        guard attempt > 0, attempt <= maxAttempts else { return nil }
        return pow(2.0, Double(attempt - 1)) * 0.5
    }
}

// MARK: - AudioChunkAccumulator (thread-safe, non-actor)

/// Thread-safe accumulator that collects samples and publishes AudioChunks
/// via EventBus when enough samples are accumulated.
/// Isolated from @MainActor using its own serial queue.
private final class AudioChunkAccumulator: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.meetingflow.systemaudio.accumulator")
    private let chunkBuffer = FloatSampleChunkBuffer(
        chunkSize: Int(AppConfig.audioSampleRate * AppConfig.audioChunkDuration)
    )
    private var publishedCount: Int = 0

    func append(samples: [Float]) {
        queue.async { [self] in
            guard !samples.isEmpty else { return }
            chunkBuffer.append(samples)

            for chunkSamples in chunkBuffer.drainChunks() {
                publishedCount += 1

                let chunk = AudioChunk(samples: chunkSamples)
                let count = publishedCount // capture for logging

                EventBus.shared.publish(.systemAudioChunkReady(chunk))

                // Log periodically
                if count <= 3 || count % 100 == 0 {
                    AppLogger.audio.info("🔊 System audio chunk #\(count) published (\(chunkSamples.count) samples)")
                }
            }
        }
    }

    func reset() {
        queue.async { [self] in
            chunkBuffer.clear()
        }
    }
}

// MARK: - SCStreamDelegate (error handling)

/// Catches stream errors that would otherwise be silently lost.
private final class SystemAudioStreamDelegate: NSObject, SCStreamDelegate, @unchecked Sendable {
    private let onStopped: @Sendable (Error) -> Void

    init(onStopped: @escaping @Sendable (Error) -> Void) {
        self.onStopped = onStopped
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStopped(error)
    }
}

// MARK: - SystemAudioStreamOutput

/// SCStreamOutput delegate that extracts float samples from CMSampleBuffer.
private final class SystemAudioStreamOutput: NSObject, SCStreamOutput, @unchecked Sendable {

    private let onSamples: @Sendable ([Float]) -> Void
    private let onOutput: @Sendable () -> Void
    private var callbackCount = 0

    init(
        onSamples: @escaping @Sendable ([Float]) -> Void,
        onOutput: @escaping @Sendable () -> Void
    ) {
        self.onSamples = onSamples
        self.onOutput = onOutput
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid else { return }

        callbackCount += 1
        if callbackCount <= 5 {
            AppLogger.audio.info("🔊 SCK audio callback #\(self.callbackCount)")
        }

        guard let format = audioFormat(from: sampleBuffer) else {
            AppLogger.audio.warning("🔊 SCK: Missing format description")
            return
        }

        guard format.formatID == kAudioFormatLinearPCM else {
            AppLogger.audio.warning("🔊 SCK: Non-PCM format: \(format.formatID)")
            return
        }

        if callbackCount == 1 {
            AppLogger.audio.info("🔊 SCK format: \(format.bitsPerChannel)bit \(format.sampleRate)Hz \(format.channelCount)ch")
        }

        guard let samples = decodeMonoSamples(from: sampleBuffer, format: format) else { return }
        onOutput()
        emitNormalized(samples, sourceSampleRate: format.sampleRate)
    }

    private struct PCMFormat {
        let formatID: AudioFormatID
        let formatFlags: AudioFormatFlags
        let sampleRate: Double
        let channelCount: Int
        let bitsPerChannel: Int
    }

    private func audioFormat(from sampleBuffer: CMSampleBuffer) -> PCMFormat? {
        guard let description = sampleBuffer.formatDescription,
              let streamDescription = CMAudioFormatDescriptionGetStreamBasicDescription(description) else {
            return nil
        }

        let value = streamDescription.pointee
        return PCMFormat(
            formatID: value.mFormatID,
            formatFlags: value.mFormatFlags,
            sampleRate: value.mSampleRate,
            channelCount: max(1, Int(value.mChannelsPerFrame)),
            bitsPerChannel: Int(value.mBitsPerChannel)
        )
    }

    /// ScreenCaptureKit audio is not guaranteed to use one contiguous,
    /// interleaved CMBlockBuffer. Copying through AVAudioPCMBuffer preserves both
    /// interleaved and planar channel layouts and keeps the storage alive while it
    /// is decoded.
    private func decodeMonoSamples(from sampleBuffer: CMSampleBuffer, format: PCMFormat) -> [Float]? {
        guard let description = sampleBuffer.formatDescription else { return nil }
        let audioFormat = AVAudioFormat(cmAudioFormatDescription: description)

        let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frameCount > 0,
              let pcmBuffer = AVAudioPCMBuffer(
                pcmFormat: audioFormat,
                frameCapacity: AVAudioFrameCount(frameCount)
              ) else {
            return nil
        }
        // AVAudioPCMBuffer exposes zero writable bytes while frameLength is zero.
        // Size the destination before CoreMedia copies into its AudioBufferList.
        pcmBuffer.frameLength = AVAudioFrameCount(frameCount)

        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(frameCount),
            into: pcmBuffer.mutableAudioBufferList
        )
        guard status == noErr else {
            AppLogger.audio.warning("🔊 SCK: Could not copy PCM data (status=\(status))")
            return nil
        }

        let isInterleaved = format.formatFlags & kAudioFormatFlagIsNonInterleaved == 0
        switch format.bitsPerChannel {
        case 32 where format.formatFlags & kAudioFormatFlagIsFloat != 0:
            return decodeFloat32(
                pcmBuffer,
                frameCount: frameCount,
                channelCount: format.channelCount,
                isInterleaved: isInterleaved
            )
        case 16 where format.formatFlags & kAudioFormatFlagIsFloat == 0:
            return decodeInt16(
                pcmBuffer,
                frameCount: frameCount,
                channelCount: format.channelCount,
                isInterleaved: isInterleaved
            )
        default:
            AppLogger.audio.warning("🔊 SCK: Unsupported PCM format: \(format.bitsPerChannel)bit flags=\(format.formatFlags)")
            return nil
        }
    }

    private func decodeFloat32(
        _ buffer: AVAudioPCMBuffer,
        frameCount: Int,
        channelCount: Int,
        isInterleaved: Bool
    ) -> [Float]? {
        guard let channelData = buffer.floatChannelData else { return nil }
        if isInterleaved {
            let samples = Array(UnsafeBufferPointer(
                start: channelData[0],
                count: frameCount * channelCount
            ))
            return SystemAudioPCMDecoder.downmixInterleaved(samples, channelCount: channelCount)
        }

        let channels = (0..<channelCount).map { channel in
            Array(UnsafeBufferPointer(start: channelData[channel], count: frameCount))
        }
        return SystemAudioPCMDecoder.downmixPlanar(channels)
    }

    private func decodeInt16(
        _ buffer: AVAudioPCMBuffer,
        frameCount: Int,
        channelCount: Int,
        isInterleaved: Bool
    ) -> [Float]? {
        guard let channelData = buffer.int16ChannelData else { return nil }
        if isInterleaved {
            let samples = Array(UnsafeBufferPointer(
                start: channelData[0],
                count: frameCount * channelCount
            ))
            return SystemAudioPCMDecoder.downmixInterleaved(samples, channelCount: channelCount)
        }

        let channels = (0..<channelCount).map { channel in
            Array(UnsafeBufferPointer(start: channelData[channel], count: frameCount))
        }
        return SystemAudioPCMDecoder.downmixPlanar(channels)
    }

    private func emitNormalized(_ monoSamples: [Float], sourceSampleRate: Double) {
        let normalized = SystemAudioSampleConverter.normalizeTo16kMono(
            monoSamples,
            sourceSampleRate: sourceSampleRate
        )
        guard !normalized.isEmpty else { return }
        onSamples(normalized)
    }
}

enum SystemAudioPCMDecoder {
    static func downmixInterleaved(_ samples: [Float], channelCount: Int) -> [Float] {
        guard channelCount > 0, samples.count >= channelCount else { return [] }
        let frameCount = samples.count / channelCount
        return (0..<frameCount).map { frame in
            let start = frame * channelCount
            let sum = samples[start..<(start + channelCount)].reduce(Float(0), +)
            return sum / Float(channelCount)
        }
    }

    static func downmixPlanar(_ channels: [[Float]]) -> [Float] {
        guard let frameCount = channels.map(\.count).min(), frameCount > 0 else { return [] }
        return (0..<frameCount).map { frame in
            channels.reduce(Float(0)) { $0 + $1[frame] } / Float(channels.count)
        }
    }

    static func downmixInterleaved(_ samples: [Int16], channelCount: Int) -> [Float] {
        guard channelCount > 0, samples.count >= channelCount else { return [] }
        let frameCount = samples.count / channelCount
        return (0..<frameCount).map { frame in
            let start = frame * channelCount
            let sum = samples[start..<(start + channelCount)]
                .reduce(Float(0)) { $0 + Float($1) / 32_768.0 }
            return sum / Float(channelCount)
        }
    }

    static func downmixPlanar(_ channels: [[Int16]]) -> [Float] {
        guard let frameCount = channels.map(\.count).min(), frameCount > 0 else { return [] }
        return (0..<frameCount).map { frame in
            channels.reduce(Float(0)) { $0 + Float($1[frame]) / 32_768.0 } / Float(channels.count)
        }
    }
}

enum SystemAudioSampleConverter {
    static func normalizeTo16kMono(_ samples: [Float], sourceSampleRate: Double) -> [Float] {
        guard !samples.isEmpty, sourceSampleRate > 0 else { return [] }

        let targetRate = AppConfig.audioSampleRate
        guard abs(sourceSampleRate - targetRate) > 0.5 else {
            return samples
        }

        return resample(samples, fromRate: sourceSampleRate, toRate: targetRate)
    }

    private static func resample(_ input: [Float], fromRate: Double, toRate: Double) -> [Float] {
        let ratio = toRate / fromRate
        let outputLength = max(1, Int((Double(input.count) * ratio).rounded()))
        var output = [Float](repeating: 0, count: outputLength)

        for i in output.indices {
            let sourceIndex = Double(i) / ratio
            let left = min(Int(sourceIndex), input.count - 1)
            let right = min(left + 1, input.count - 1)
            let fraction = Float(sourceIndex - Double(left))
            output[i] = input[left] * (1 - fraction) + input[right] * fraction
        }

        return output
    }
}
