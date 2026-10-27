import Accelerate
import AVFoundation
import Combine
import Foundation
import ScreenCaptureKit

// MARK: - SystemAudioCaptureService

/// Captures system audio output (e.g., Zoom/Meet/Teams speaker audio).
/// This lets Meeting Flow "hear" the interviewer's voice through the system speakers/headphones,
/// complementing the microphone capture of the candidate's voice.
///
/// On macOS 14.2+ this reads a Core Audio process tap (`SystemAudioTapSession`),
/// which needs only the one-time System Audio Recording grant. ScreenCaptureKit
/// is kept as the fallback for older systems and for a tap that cannot start:
/// every ScreenCaptureKit stream makes macOS raise "requesting to bypass the
/// system private window picker" over the meeting, so it is the last resort.
/// The captured audio is published as `AudioChunk` events via `EventBus` using the
/// `.systemAudioChunkReady` event, keeping it separate from mic audio.
@MainActor
public final class SystemAudioCaptureService: NSObject, ObservableObject {

    // MARK: - Published State

    @Published public private(set) var isCapturing = false
    @Published public private(set) var hasScreenRecordingPermission = false

    // MARK: - Private

    private var stream: SCStream?
    /// A `SystemAudioTapSession` (macOS 14.2+), held type-erased so this class
    /// keeps its macOS 14.0 deployment target.
    private var tapSession: AnyObject?
    /// Each start captures this value. Stop and retry invalidate in-flight
    /// ScreenCaptureKit work before it can install an orphaned stream.
    private var captureGeneration = 0
    private var startingGeneration: Int?

    /// The in-flight `stopCapture` for the previous stream, if any. Awaited
    /// before a new stream is created — see `stopCapture()`.
    private var teardownTask: Task<Void, Never>?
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
        guard !isCapturing, startingGeneration == nil else { return }
        let generation = captureGeneration
        startingGeneration = generation
        defer {
            if startingGeneration == generation {
                startingGeneration = nil
            }
        }

        // Let the previous stream finish releasing ScreenCaptureKit's resources
        // before asking for new ones. Without this a stop immediately followed
        // by a start — toggling system audio off and on — reliably fails the new
        // stream with -3801.
        await teardownTask?.value
        teardownTask = nil
        guard generation == captureGeneration, !Task.isCancelled else { return }

        captureStartedAt = nil
        outputClock.reset()

        if #available(macOS 14.2, *) {
            if try await startTapCapture(generation: generation) { return }
        }

        // 1. Check if we can get shareable content (this triggers the prompt if needed)
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard generation == captureGeneration, !Task.isCancelled else { return }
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

        guard generation == captureGeneration, !Task.isCancelled else {
            try? await stream.stopCapture()
            return
        }
        self.stream = stream
        isCapturing = true
        captureStartedAt = Date()
        AppLogger.audio.info("✅ System audio capture STARTED successfully via ScreenCaptureKit")
    }

    /// Starts the process tap. Returns `false` only when the tap could not be
    /// built, so the caller falls back to ScreenCaptureKit; a refused permission
    /// throws instead, because the fallback would not help and would raise the
    /// picker-bypass alert.
    @available(macOS 14.2, *)
    private func startTapCapture(generation: Int) async throws -> Bool {
        let permission = await SystemAudioTapPermission.requestIfNeeded()
        guard generation == captureGeneration, !Task.isCancelled else { return true }
        if permission == .denied {
            AppLogger.audio.error("❌ System audio: System Audio Recording permission denied")
            hasScreenRecordingPermission = false
            throw AppError.audioPermissionDenied
        }

        let accumulator = audioAccumulator
        let outputClock = outputClock
        let session = SystemAudioTapSession(
            onSamples: { samples in accumulator.append(samples: samples) },
            onOutput: { outputClock.markOutput() },
            onInterrupted: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handleUnexpectedStop(AppError.audioInputUnavailable)
                }
            }
        )
        do {
            try session.start()
        } catch {
            AppLogger.audio.warning("⚠️ System audio tap unavailable (\(error.localizedDescription, privacy: .public)); falling back to ScreenCaptureKit")
            return false
        }

        guard generation == captureGeneration, !Task.isCancelled else {
            session.stop()
            return true
        }
        tapSession = session
        hasScreenRecordingPermission = true
        isCapturing = true
        captureStartedAt = Date()
        AppLogger.audio.info("✅ System audio capture STARTED via Core Audio tap")
        return true
    }

    // MARK: - Stop Capture

    public func stopCapture() {
        guard isCapturing || stream != nil || tapSession != nil || startingGeneration != nil else { return }
        captureGeneration &+= 1
        // Let an immediate user-requested restart begin while the invalidated
        // startup unwinds; its generation guard prevents the old task winning.
        startingGeneration = nil

        let streamToStop = stream
        let tapToStop = tapSession
        // Silence the handler *first*: dropping our reference does not stop
        // ScreenCaptureKit from delivering frames it has already queued.
        streamOutput?.isActive = false
        if #available(macOS 14.2, *) { (tapToStop as? SystemAudioTapSession)?.deactivate() }
        stream = nil
        tapSession = nil
        streamOutput = nil
        streamDelegate = nil
        isCapturing = false
        captureStartedAt = nil
        audioAccumulator.reset()

        // Retained so `startCapture` can wait for the previous stream to finish
        // tearing down. `SCStream.stopCapture` is asynchronous, and starting a
        // new stream while the old one is still releasing its ScreenCaptureKit
        // resources fails with -3801 — which is what a quick stop/start, the
        // usual shape of toggling capture off and back on, produces.
        teardownTask = Task {
            if #available(macOS 14.2, *) { (tapToStop as? SystemAudioTapSession)?.stop() }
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

        if #available(macOS 14.2, *) {
            (tapSession as? SystemAudioTapSession)?.stop()
        }
        tapSession = nil
        streamOutput?.isActive = false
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

                #if DEBUG
                if DebugAudioReplay.isActive { continue }
                #endif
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

    /// Cleared by `stopCapture` before it begins the asynchronous teardown.
    ///
    /// `SCStream.stopCapture` is async, and ScreenCaptureKit keeps delivering
    /// already-queued audio frames to this handler until it completes. Those
    /// frames were still being decoded and published to `EventBus` after
    /// `stopCapture()` had returned and the service considered itself stopped,
    /// so the STT pipeline received speaker audio for a capture the user had
    /// already ended.
    ///
    /// Read and written from the ScreenCaptureKit delivery queue and the main
    /// actor, hence the lock; the critical section is a single Bool.
    private let activeLock = NSLock()
    private var _isActive = true

    var isActive: Bool {
        get { activeLock.lock(); defer { activeLock.unlock() }; return _isActive }
        set { activeLock.lock(); defer { activeLock.unlock() }; _isActive = newValue }
    }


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
        guard isActive else { return }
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

/// Channel downmixing for captured system audio.
///
/// These run on every buffer ScreenCaptureKit delivers — on the order of a
/// hundred times a second during a meeting. The previous `map`/`reduce` forms
/// allocated an intermediate `ArraySlice` and a fresh accumulator per *frame*,
/// so a stereo 48 kHz stream churned tens of thousands of short-lived
/// allocations a second for arithmetic that is two vDSP calls. The results are
/// bit-comparable; only the allocation traffic changes.
enum SystemAudioPCMDecoder {
    /// Scale that converts `Int16` PCM to the ±1.0 float range.
    private static let int16Scale: Float = 1.0 / 32_768.0

    static func downmixInterleaved(_ samples: [Float], channelCount: Int) -> [Float] {
        guard channelCount > 0, samples.count >= channelCount else { return [] }
        let frameCount = samples.count / channelCount
        return meanOfStrides(samples, frameCount: frameCount, channelCount: channelCount)
    }

    static func downmixPlanar(_ channels: [[Float]]) -> [Float] {
        guard let frameCount = channels.map(\.count).min(), frameCount > 0 else { return [] }
        return meanOfChannels(channels, frameCount: frameCount)
    }

    static func downmixInterleaved(_ samples: [Int16], channelCount: Int) -> [Float] {
        guard channelCount > 0, samples.count >= channelCount else { return [] }
        let frameCount = samples.count / channelCount
        return meanOfStrides(floats(from: samples), frameCount: frameCount, channelCount: channelCount)
    }

    static func downmixPlanar(_ channels: [[Int16]]) -> [Float] {
        guard let frameCount = channels.map(\.count).min(), frameCount > 0 else { return [] }
        return meanOfChannels(channels.map(floats(from:)), frameCount: frameCount)
    }

    // MARK: - Helpers

    /// Convert `Int16` PCM to normalized floats in one pass.
    private static func floats(from samples: [Int16]) -> [Float] {
        var output = [Float](repeating: 0, count: samples.count)
        vDSP_vflt16(samples, 1, &output, 1, vDSP_Length(samples.count))
        var scale = int16Scale
        vDSP_vsmul(output, 1, &scale, &output, 1, vDSP_Length(samples.count))
        return output
    }

    /// Average `channelCount` channels stored interleaved, reading each channel
    /// as a strided view rather than slicing per frame.
    private static func meanOfStrides(_ samples: [Float], frameCount: Int, channelCount: Int) -> [Float] {
        var accumulator = [Float](repeating: 0, count: frameCount)
        for channel in 0..<channelCount {
            samples.withUnsafeBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return }
                vDSP_vadd(
                    accumulator, 1,
                    base.advanced(by: channel), channelCount,
                    &accumulator, 1,
                    vDSP_Length(frameCount)
                )
            }
        }
        var scale = 1.0 / Float(channelCount)
        vDSP_vsmul(accumulator, 1, &scale, &accumulator, 1, vDSP_Length(frameCount))
        return accumulator
    }

    /// Average channels held as separate contiguous buffers.
    private static func meanOfChannels(_ channels: [[Float]], frameCount: Int) -> [Float] {
        var accumulator = [Float](repeating: 0, count: frameCount)
        for channel in channels {
            vDSP_vadd(accumulator, 1, channel, 1, &accumulator, 1, vDSP_Length(frameCount))
        }
        var scale = 1.0 / Float(channels.count)
        vDSP_vsmul(accumulator, 1, &scale, &accumulator, 1, vDSP_Length(frameCount))
        return accumulator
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

    /// Rate-convert to `toRate`, low-passing first whenever the rate drops.
    ///
    /// This used to be linear interpolation alone. Interpolation resamples; it
    /// does not band-limit, and decimation without band-limiting is the textbook
    /// way to alias: every component above the new Nyquist folds back down into
    /// the band below it. Going 48 kHz → 16 kHz that is everything from 8 kHz to
    /// 24 kHz landing on top of 0–8 kHz — precisely the speech band, and
    /// precisely the range where sibilance and system-audio artefacts live. The
    /// result is not audible hiss so much as a corrupted spectrum, which is why
    /// the speaker lane transcribed worse than the microphone lane on identical
    /// speech.
    ///
    /// Order matters: filter at the *source* rate, then decimate.
    private static func resample(_ input: [Float], fromRate: Double, toRate: Double) -> [Float] {
        let bandLimited = toRate < fromRate
            ? lowPassed(input, cutoffHz: toRate * 0.45, sampleRate: fromRate)
            : input

        let ratio = toRate / fromRate
        let outputLength = max(1, Int((Double(bandLimited.count) * ratio).rounded()))
        var output = [Float](repeating: 0, count: outputLength)
        let lastIndex = bandLimited.count - 1

        for i in output.indices {
            let sourceIndex = Double(i) / ratio
            let left = min(Int(sourceIndex), lastIndex)
            let right = min(left + 1, lastIndex)
            let fraction = Float(sourceIndex - Double(left))
            output[i] = bandLimited[left] * (1 - fraction) + bandLimited[right] * fraction
        }

        return output
    }

    /// Windowed-sinc FIR low-pass, applied with `vDSP_conv`.
    ///
    /// The cutoff is set at 0.45 of the target rate rather than the full Nyquist
    /// so the filter's transition band finishes below the fold-over point
    /// instead of straddling it. 63 taps with a Hann window puts the stopband
    /// far enough down that what does survive is below the noise floor of the
    /// capture, and is cheap enough to run on every buffer.
    static func lowPassed(_ input: [Float], cutoffHz: Double, sampleRate: Double) -> [Float] {
        let kernel = cachedKernel(cutoffHz: cutoffHz, sampleRate: sampleRate)
        guard kernel.count > 1, input.count >= kernel.count else { return input }

        // vDSP_conv consumes `count + filterLength - 1` inputs, so pad by half
        // the kernel at each end to keep the output aligned and the same length.
        let half = kernel.count / 2
        var padded = [Float](repeating: 0, count: input.count + 2 * half)
        padded.replaceSubrange(half..<(half + input.count), with: input)

        var output = [Float](repeating: 0, count: input.count)
        kernel.withUnsafeBufferPointer { kernelBuffer in
            guard let kernelBase = kernelBuffer.baseAddress else { return }
            vDSP_conv(
                padded, 1,
                // vDSP_conv correlates when the filter is read forwards; a symmetric
                // kernel makes the two identical, but read it in reverse anyway so
                // this stays a convolution if the kernel is ever made asymmetric.
                kernelBase.advanced(by: kernel.count - 1), -1,
                &output, 1,
                vDSP_Length(input.count), vDSP_Length(kernel.count)
            )
        }
        return output
    }

    /// Memoized kernels, keyed by the rate pair that produced them.
    ///
    /// The kernel depends only on `cutoffHz / sampleRate`, and in practice there
    /// is exactly one pair for a whole meeting (48k→16k). Recomputing it per
    /// buffer meant 63 sines, 63 cosines and 63 divisions on every callback —
    /// ~100 times a second on the capture path — to rebuild an identical array.
    ///
    /// Guarded by a lock rather than left bare: `lowPassed` is reached from the
    /// ScreenCaptureKit output queue, and a dictionary is not safe to mutate
    /// from two threads. The critical section is a dictionary lookup that hits
    /// after the first buffer.
    private static let kernelCacheLock = NSLock()
    nonisolated(unsafe) private static var kernelCache: [KernelKey: [Float]] = [:]

    private struct KernelKey: Hashable {
        let cutoffHz: Double
        let sampleRate: Double
    }

    private static func cachedKernel(cutoffHz: Double, sampleRate: Double) -> [Float] {
        let key = KernelKey(cutoffHz: cutoffHz, sampleRate: sampleRate)

        kernelCacheLock.lock()
        if let cached = kernelCache[key] {
            kernelCacheLock.unlock()
            return cached
        }
        kernelCacheLock.unlock()

        // Built outside the lock: it is pure, so a rare duplicate build during a
        // rate change is cheaper than holding the lock across the computation.
        let kernel = sincKernel(cutoffHz: cutoffHz, sampleRate: sampleRate)

        kernelCacheLock.lock()
        // Bounded: a handful of hardware rates exist, but never let a pathological
        // stream of distinct rates grow this without limit.
        if kernelCache.count >= 8 { kernelCache.removeAll(keepingCapacity: true) }
        kernelCache[key] = kernel
        kernelCacheLock.unlock()

        return kernel
    }

    private static func sincKernel(cutoffHz: Double, sampleRate: Double) -> [Float] {
        let tapCount = 63
        let normalizedCutoff = min(max(cutoffHz / sampleRate, 0.0), 0.5)
        guard normalizedCutoff > 0 else { return [1] }

        let middle = Double(tapCount - 1) / 2.0
        var kernel = [Float](repeating: 0, count: tapCount)
        var sum = 0.0

        for i in 0..<tapCount {
            let offset = Double(i) - middle
            let sinc: Double = offset == 0
                ? 2 * normalizedCutoff
                : sin(2 * .pi * normalizedCutoff * offset) / (.pi * offset)
            // Hann window.
            let window = 0.5 - 0.5 * cos(2 * .pi * Double(i) / Double(tapCount - 1))
            let tap = sinc * window
            kernel[i] = Float(tap)
            sum += tap
        }

        // Normalize to unit DC gain so filtering does not change the level the
        // VAD and the noise floor are calibrated against.
        if sum != 0 {
            var scale = Float(1.0 / sum)
            vDSP_vsmul(kernel, 1, &scale, &kernel, 1, vDSP_Length(tapCount))
        }
        return kernel
    }
}
