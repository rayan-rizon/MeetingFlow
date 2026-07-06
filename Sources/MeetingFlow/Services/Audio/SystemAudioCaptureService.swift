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
        let delegate = SystemAudioStreamDelegate()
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
        try await stream.startCapture()

        self.stream = stream
        isCapturing = true
        AppLogger.audio.info("✅ System audio capture STARTED successfully via ScreenCaptureKit")
    }

    // MARK: - Stop Capture

    public func stopCapture() {
        guard isCapturing else { return }

        Task {
            do {
                try await stream?.stopCapture()
            } catch {
                AppLogger.audio.warning("System audio stop error: \(error.localizedDescription)")
            }
            await MainActor.run {
                self.stream = nil
                self.streamOutput = nil
                self.streamDelegate = nil
                self.isCapturing = false
                self.audioAccumulator.reset()
                AppLogger.audio.info("System audio capture stopped")
            }
        }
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
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        AppLogger.audio.error("❌ SCStream stopped with error: \(error.localizedDescription)")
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
        guard type == .audio else { return }
        guard sampleBuffer.isValid else { return }

        callbackCount += 1
        // Log first few callbacks to confirm SCK is delivering audio
        if callbackCount <= 5 {
            AppLogger.audio.info("🔊 SCK audio callback #\(self.callbackCount)")
        }

        guard let formatDesc = sampleBuffer.formatDescription,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            AppLogger.audio.warning("🔊 SCK: Missing format description")
            return
        }

        guard asbd.pointee.mFormatID == kAudioFormatLinearPCM else {
            AppLogger.audio.warning("🔊 SCK: Non-PCM format: \(asbd.pointee.mFormatID)")
            return
        }

        // Log format on first callback
        if callbackCount == 1 {
            AppLogger.audio.info("🔊 SCK format: \(asbd.pointee.mBitsPerChannel)bit \(asbd.pointee.mSampleRate)Hz \(asbd.pointee.mChannelsPerFrame)ch")
        }

        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }

        var lengthAtOffset: Int = 0
        var totalLength: Int = 0
        var dataPointer: UnsafeMutablePointer<Int8>?

        let status = CMBlockBufferGetDataPointer(blockBuffer, atOffset: 0, lengthAtOffsetOut: &lengthAtOffset, totalLengthOut: &totalLength, dataPointerOut: &dataPointer)
        guard status == noErr, let data = dataPointer, totalLength > 0 else { return }

        let channelCount = Int(asbd.pointee.mChannelsPerFrame)
        let bitsPerChannel = Int(asbd.pointee.mBitsPerChannel)

        if bitsPerChannel == 32 {
            let bytesPerFrame = 4 * max(1, channelCount)
            let sampleCount = totalLength / bytesPerFrame
            guard sampleCount > 0 else { return }

            var floatSamples = [Float](repeating: 0, count: sampleCount)
            data.withMemoryRebound(to: Float.self, capacity: sampleCount * channelCount) { floatPtr in
                if channelCount == 1 {
                    for i in 0..<sampleCount {
                        floatSamples[i] = floatPtr[i]
                    }
                } else {
                    for i in 0..<sampleCount {
                        var sum: Float = 0
                        for ch in 0..<channelCount {
                            sum += floatPtr[i * channelCount + ch]
                        }
                        floatSamples[i] = sum / Float(channelCount)
                    }
                }
            }
            emitNormalized(floatSamples, sourceSampleRate: asbd.pointee.mSampleRate)

        } else if bitsPerChannel == 16 {
            let bytesPerFrame = 2 * max(1, channelCount)
            let sampleCount = totalLength / bytesPerFrame
            guard sampleCount > 0 else { return }

            var floatSamples = [Float](repeating: 0, count: sampleCount)
            data.withMemoryRebound(to: Int16.self, capacity: sampleCount * channelCount) { int16Ptr in
                for i in 0..<sampleCount {
                    if channelCount == 1 {
                        floatSamples[i] = Float(int16Ptr[i]) / 32768.0
                    } else {
                        var sum: Float = 0
                        for ch in 0..<channelCount {
                            sum += Float(int16Ptr[i * channelCount + ch]) / 32768.0
                        }
                        floatSamples[i] = sum / Float(channelCount)
                    }
                }
            }
            emitNormalized(floatSamples, sourceSampleRate: asbd.pointee.mSampleRate)

        } else {
            AppLogger.audio.warning("🔊 SCK: Unsupported bit depth: \(bitsPerChannel)")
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
