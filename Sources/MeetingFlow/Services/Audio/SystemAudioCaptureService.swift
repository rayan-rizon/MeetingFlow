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
    private let audioAccumulator = AudioChunkAccumulator()
    private let onUnexpectedStop: @MainActor @Sendable (Error) -> Void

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

        // 3. Configure the stream — audio only, minimal video
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = Int(AppConfig.audioSampleRate) // 16kHz
        config.channelCount = 1

        // Minimal video to save resources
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
        let output = SystemAudioStreamOutput { samples in
            accumulator.append(samples: samples)
        }
        self.streamOutput = output

        let processingQueue = DispatchQueue(
            label: "com.interviewai.systemaudio.processing",
            qos: .userInitiated
        )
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
        audioAccumulator.reset()
        AppLogger.audio.error("❌ System audio capture stopped unexpectedly: \(error.localizedDescription, privacy: .public)")
        onUnexpectedStop(error)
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
    private var callbackCount = 0

    init(onSamples: @escaping @Sendable ([Float]) -> Void) {
        self.onSamples = onSamples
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

        guard let rawData = rawAudioData(from: sampleBuffer) else { return }
        guard let samples = decodeMonoSamples(rawData, format: format) else { return }
        emitNormalized(samples, sourceSampleRate: format.sampleRate)
    }

    private struct PCMFormat {
        let formatID: AudioFormatID
        let formatFlags: AudioFormatFlags
        let sampleRate: Double
        let channelCount: Int
        let bitsPerChannel: Int
    }

    private struct RawAudioData {
        let pointer: UnsafeMutablePointer<Int8>
        let byteCount: Int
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

    private func rawAudioData(from sampleBuffer: CMSampleBuffer) -> RawAudioData? {
        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return nil }

        var lengthAtOffset = 0
        var totalLength = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        let status = CMBlockBufferGetDataPointer(
            blockBuffer,
            atOffset: 0,
            lengthAtOffsetOut: &lengthAtOffset,
            totalLengthOut: &totalLength,
            dataPointerOut: &dataPointer
        )
        guard status == noErr, let dataPointer, totalLength > 0 else { return nil }
        return RawAudioData(pointer: dataPointer, byteCount: totalLength)
    }

    private func decodeMonoSamples(_ data: RawAudioData, format: PCMFormat) -> [Float]? {
        switch format.bitsPerChannel {
        case 32 where format.formatFlags & kAudioFormatFlagIsFloat != 0:
            return decodeFloat32(data, channelCount: format.channelCount)
        case 16:
            return decodeInt16(data, channelCount: format.channelCount)
        default:
            AppLogger.audio.warning("🔊 SCK: Unsupported PCM format: \(format.bitsPerChannel)bit flags=\(format.formatFlags)")
            return nil
        }
    }

    private func decodeFloat32(_ data: RawAudioData, channelCount: Int) -> [Float] {
        let frameCount = data.byteCount / (MemoryLayout<Float>.size * channelCount)
        guard frameCount > 0 else { return [] }

        return data.pointer.withMemoryRebound(to: Float.self, capacity: frameCount * channelCount) { pointer in
            downmix(frameCount: frameCount, channelCount: channelCount) { pointer[$0] }
        }
    }

    private func decodeInt16(_ data: RawAudioData, channelCount: Int) -> [Float] {
        let frameCount = data.byteCount / (MemoryLayout<Int16>.size * channelCount)
        guard frameCount > 0 else { return [] }

        return data.pointer.withMemoryRebound(to: Int16.self, capacity: frameCount * channelCount) { pointer in
            downmix(frameCount: frameCount, channelCount: channelCount) {
                Float(pointer[$0]) / Float(Int16.max)
            }
        }
    }

    private func downmix(
        frameCount: Int,
        channelCount: Int,
        sampleAt: (Int) -> Float
    ) -> [Float] {
        (0..<frameCount).map { frame in
            let start = frame * channelCount
            let sum = (0..<channelCount).reduce(Float(0)) { partial, channel in
                partial + sampleAt(start + channel)
            }
            return sum / Float(channelCount)
        }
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
