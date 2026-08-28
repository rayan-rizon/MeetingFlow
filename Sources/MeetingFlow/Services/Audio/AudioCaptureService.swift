import Accelerate
@preconcurrency import AVFoundation
import Combine
import Foundation

// MARK: - AudioCaptureService

/// Real-time microphone capture using AVAudioEngine.
/// Produces 16kHz mono PCM float32 chunks.
///
/// Thread safety: AVAudioEngine tap fires on a private audio thread.
/// We use a dedicated serial DispatchQueue for all buffer processing
/// to avoid data races and @MainActor conflicts.
@MainActor
public final class AudioCaptureService: ObservableObject {

    // MARK: - Published State

    @Published public private(set) var isCapturing = false
    @Published public private(set) var permissionStatus: AVAuthorizationStatus = .notDetermined
    @Published public private(set) var inputLevel: Float = 0.0

    // MARK: - Private

    private var audioEngine: AVAudioEngine?
    private var inputNode: AVAudioInputNode?
    private let outputFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: AppConfig.audioSampleRate,
        channels: 1,
        interleaved: false
    )!

    // Dedicated serial queue for all audio buffer work (NOT the audio thread, NOT main)
    private let processingQueue = DispatchQueue(
        label: "com.interviewai.audio.processing",
        qos: .userInitiated
    )
    private var cancellables = Set<AnyCancellable>()
    private var audioConverter: AVAudioConverter?

    /// Debounced restart after an `AVAudioEngineConfigurationChange`. Declared
    /// here rather than beside its handler because `stopCapture` cancels it.
    private var reconfigurationTask: Task<Void, Never>?
    private let processingState = ProcessingState(
        chunkSize: Int(AppConfig.audioSampleRate * AppConfig.audioChunkDuration)
    )

    // MARK: - Init

    public init() {
        permissionStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        setupNotifications()
    }

    // MARK: - Permission

    public func requestMicrophonePermission() async -> Bool {
        let currentStatus = AVCaptureDevice.authorizationStatus(for: .audio)

        switch currentStatus {
        case .authorized:
            // Already granted — no system dialog needed
            permissionStatus = .authorized
            return true

        case .denied, .restricted:
            // User previously denied or device policy restricts — don't trigger dialog
            permissionStatus = currentStatus
            AppLogger.audio.warning("Microphone permission is \(currentStatus == .denied ? "denied" : "restricted") — user must change in System Settings")
            return false

        case .notDetermined:
            // First time — this is the ONLY case where we should show the system dialog
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    Task { @MainActor in
                        self.permissionStatus = AVCaptureDevice.authorizationStatus(for: .audio)
                    }
                    continuation.resume(returning: granted)
                }
            }

        @unknown default:
            permissionStatus = currentStatus
            return false
        }
    }

    // MARK: - Capture Lifecycle

    public func startCapture() throws {
        guard permissionStatus == .authorized else {
            EventBus.shared.publish(.errorOccurred(.audioPermissionDenied))
            throw AppError.audioPermissionDenied
        }
        guard !isCapturing else { return }

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let hardwareFormat = input.outputFormat(forBus: 0)

        guard hardwareFormat.sampleRate > 0 else {
            throw AppError.audioInputUnavailable
        }

        let targetFormat = self.outputFormat
        
        if hardwareFormat.sampleRate != AppConfig.audioSampleRate || hardwareFormat.channelCount != 1 {
            self.audioConverter = AVAudioConverter(from: hardwareFormat, to: targetFormat)
        } else {
            self.audioConverter = nil
        }
        
        let localConverter = self.audioConverter
        let processingQueue = self.processingQueue
        let processingState = self.processingState

        // Install tap — fires on AVAudioEngine's private thread.
        // Keep extraction, metering, chunk assembly, and event publication off-main.
        input.installTap(onBus: 0, bufferSize: 4096, format: hardwareFormat) { [weak self] buffer, _ in
            guard let self else { return }
            // The engine reuses `buffer` as soon as this closure returns, so the
            // data has to be copied here — but *only* copied. Format conversion
            // used to run here too, which meant `AVAudioPCMBuffer` allocation and
            // an `AVAudioConverter` pass on the tap thread on every callback.
            // That thread feeds the capture pipeline; work queued on it is
            // latency charged directly to transcription, and the allocator locks
            // it takes are shared with the rest of the process. Copy here,
            // convert on `processingQueue`.
            let rawFrames = self.copyFrames(from: buffer)
            processingQueue.async { [weak self] in
                guard let self else { return }
                let samples = self.convertFrames(rawFrames,
                                                 hardwareFormat: hardwareFormat,
                                                 targetFormat: targetFormat,
                                                 converter: localConverter)
                let result = processingState.process(samples: samples)
                guard !result.isEmpty else { return }

                if processingState.shouldPublishLevel() {
                    Task { @MainActor [weak self] in
                        self?.inputLevel = result.level
                    }
                }

                EventBus.shared.publish(.audioLevel(rms: result.rms))
                EventBus.shared.publish(.audioPitchReady(pitch: result.zcr))

                for chunk in result.chunks {
                    EventBus.shared.publish(.audioChunkReady(AudioChunk(samples: chunk)))
                }
            }
        }

        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            AppLogger.audio.error("Audio engine start failed: \(error.localizedDescription, privacy: .public)")
            throw AppError.audioInputUnavailable
        }

        audioEngine = engine
        inputNode  = input
        isCapturing = true
        AppLogger.audio.info("Audio capture started — hardware: \(hardwareFormat.sampleRate, privacy: .public)Hz → 16kHz")
    }

    public func stopCapture() {
        guard isCapturing else { return }
        // A route-change recovery may be sitting in its 2-second debounce. It
        // ends by calling `startCapture()`, so leaving it pending means the
        // microphone switches itself back on after the user has stopped it.
        // The recovery path clears this handle before it calls `stopCapture`,
        // so cancelling here never cancels the recovery in progress.
        reconfigurationTask?.cancel()
        reconfigurationTask = nil
        inputNode?.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        inputNode   = nil
        audioConverter = nil
        isCapturing = false
        let processingQueue = self.processingQueue
        let processingState = self.processingState
        processingQueue.async {
            processingState.reset()
        }
        AppLogger.audio.info("Audio capture stopped")
        EventBus.shared.publish(.speechEnded(duration: 0))
    }

    // MARK: - Sample Extraction

    /// One channel-interleaved copy of a tap buffer, plus the frame count needed
    /// to rebuild it off the audio thread.
    private struct RawFrames {
        var samples: [Float]
        var frameCount: AVAudioFrameCount
        var channelCount: Int
    }

    /// Copy the tap buffer's samples out. Called on the audio thread, so it does
    /// nothing but read memory — no conversion, no Objective-C, no framework
    /// calls that could take a lock the audio thread must not wait on.
    nonisolated private func copyFrames(from buffer: AVAudioPCMBuffer) -> RawFrames {
        let frameCount = buffer.frameLength
        let channelCount = Int(buffer.format.channelCount)
        guard let floatData = buffer.floatChannelData, frameCount > 0, channelCount > 0 else {
            return RawFrames(samples: [], frameCount: 0, channelCount: 0)
        }

        let frames = Int(frameCount)
        var samples = [Float](repeating: 0, count: frames * channelCount)
        // `floatChannelData` is always planar; interleave so one flat array can
        // carry every channel across the queue hop.
        samples.withUnsafeMutableBufferPointer { destination in
            guard let base = destination.baseAddress else { return }
            for channel in 0..<channelCount {
                cblas_scopy(
                    Int32(frames),
                    floatData[channel], 1,
                    base.advanced(by: channel), Int32(channelCount)
                )
            }
        }
        return RawFrames(samples: samples, frameCount: frameCount, channelCount: channelCount)
    }

    /// Convert copied frames to the pipeline's target format. Runs on
    /// `processingQueue`, never on the audio thread.
    nonisolated private func convertFrames(
        _ raw: RawFrames,
        hardwareFormat: AVAudioFormat,
        targetFormat: AVAudioFormat,
        converter: AVAudioConverter?
    ) -> [Float] {
        guard raw.frameCount > 0, raw.channelCount > 0 else { return [] }

        if hardwareFormat.sampleRate == AppConfig.audioSampleRate && hardwareFormat.channelCount == 1 {
            return raw.samples
        }

        guard let sourceBuffer = makeBuffer(from: raw, format: hardwareFormat),
              let resampled = resample(
                  buffer: sourceBuffer,
                  from: hardwareFormat,
                  to: targetFormat,
                  converter: converter
              ) else {
            return []
        }
        return extractRawSamples(from: resampled)
    }

    /// Rebuild an `AVAudioPCMBuffer` from copied frames so `AVAudioConverter`
    /// has something to read. Allocation happens here, off the audio thread.
    nonisolated private func makeBuffer(from raw: RawFrames, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: raw.frameCount),
              let destination = buffer.floatChannelData else {
            return nil
        }
        buffer.frameLength = raw.frameCount

        let frames = Int(raw.frameCount)
        raw.samples.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return }
            for channel in 0..<raw.channelCount {
                cblas_scopy(
                    Int32(frames),
                    base.advanced(by: channel), Int32(raw.channelCount),
                    destination[channel], 1
                )
            }
        }
        return buffer
    }

    nonisolated private func extractRawSamples(from buffer: AVAudioPCMBuffer) -> [Float] {
        guard let floatData = buffer.floatChannelData else { return [] }
        let count = Int(buffer.frameLength)
        return Array(UnsafeBufferPointer(start: floatData[0], count: count))
    }

    nonisolated private func resample(
        buffer: AVAudioPCMBuffer,
        from sourceFormat: AVAudioFormat,
        to targetFormat: AVAudioFormat,
        converter: AVAudioConverter?
    ) -> AVAudioPCMBuffer? {
        guard let converter = converter else { return nil }
        let ratio = targetFormat.sampleRate / sourceFormat.sampleRate
        let outputFrameCount = AVAudioFrameCount(Double(buffer.frameLength) * ratio)
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat,
                                                  frameCapacity: max(outputFrameCount, 1)) else { return nil }
        var error: NSError?
        var inputConsumed = false
        let status = converter.convert(to: outputBuffer, error: &error) { _, outStatus in
            if inputConsumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            outStatus.pointee = .haveData
            inputConsumed = true
            return buffer
        }
        
        // `AVAudioConverter` *does* set `frameLength` on the output buffer, and
        // when resampling it is always short of `frameCapacity`: the capacity is
        // computed by rounding the rate ratio up, and the converter's own FIR
        // has a priming delay. Measured on this exact call shape:
        //
        //     48000 -> 16000, 4096 in : capacity 1365, produced 1360
        //     44100 -> 16000, 4096 in : capacity 1486, produced 1480
        //     96000 -> 16000, 4096 in : capacity  682, produced  680
        //
        // Overwriting `frameLength` with `frameCapacity` therefore appended two
        // to six frames of uninitialized heap to *every* buffer, forever — a
        // periodic discontinuity fed straight into Whisper and Deepgram. Take
        // the converter's count.
        //
        // `.inputRanDry` is the expected status here, not an error: the input
        // block reports `.noDataNow` after the single buffer is consumed.
        guard status == .haveData || status == .inputRanDry, error == nil else {
            return nil
        }
        // A zero-length result is a buffer that produced nothing, not a buffer
        // whose length is unknown. Dropping it is correct; padding it to
        // capacity is what produced the noise above.
        guard outputBuffer.frameLength > 0 else { return nil }
        return outputBuffer
    }

    // MARK: - System Notifications

    private func setupNotifications() {
        NotificationCenter.default.publisher(for: .AVAudioEngineConfigurationChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.handleEngineReconfiguration() }
            }
            .store(in: &cancellables)
    }

    private func handleEngineReconfiguration() {
        guard isCapturing else { return }
        AppLogger.audio.warning("Audio engine reconfigured — triggered restart with debounce")
        
        reconfigurationTask?.cancel()
        reconfigurationTask = Task {
            // Wait for system audio route to settle (headphone plug-in can fire multiple times)
            // 2 seconds is safer for slower Bluetooth/Headset switches
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            
            await MainActor.run {
                // Hand off ownership before stopping: `stopCapture` cancels
                // `reconfigurationTask`, which is this task. Clearing it first
                // makes that a no-op instead of a self-cancellation.
                self.reconfigurationTask = nil

                // Re-check rather than trusting the entry guard from two seconds
                // ago — capture may have been stopped while this was debouncing,
                // and recovery must not resurrect it.
                guard self.isCapturing else {
                    AppLogger.audio.info("Audio reconfiguration recovery abandoned — capture was stopped while debouncing.")
                    return
                }

                self.stopCapture()
                do {
                    // Re-request permission check just in case
                    try self.startCapture()
                    AppLogger.audio.info("Audio capture successfully recovered after reconfiguration")
                } catch {
                    AppLogger.audio.error("Audio capture failed to recover: \(error.localizedDescription, privacy: .public)")
                    // Notify user if recovery failed after multiple attempts
                    EventBus.shared.publish(.errorOccurred(.audioInputUnavailable))
                }
            }
        }
    }
}

private struct AudioProcessingResult {
    let level: Float
    let rms: Float
    let zcr: Float
    let chunks: [[Float]]

    var isEmpty: Bool { chunks.isEmpty && rms == 0 && zcr == 0 && level == 0 }
}

/// Queue-confined audio processing state for meter updates and fixed-size chunking.
private final class ProcessingState: @unchecked Sendable {
    private let chunkBuffer: FloatSampleChunkBuffer
    private var lastLevelPublicationNanoseconds: UInt64 = 0
    private static let levelPublicationIntervalNanoseconds: UInt64 = 100_000_000

    init(chunkSize: Int) {
        self.chunkBuffer = FloatSampleChunkBuffer(chunkSize: chunkSize)
    }

    func process(samples: [Float]) -> AudioProcessingResult {
        guard !samples.isEmpty else {
            return AudioProcessingResult(level: 0, rms: 0, zcr: 0, chunks: [])
        }

        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(samples.count))
        let level = min(1.0, rms * 10)

        var zeroCrossings = 0
        for i in 1..<samples.count {
            if (samples[i - 1] >= 0 && samples[i] < 0) || (samples[i - 1] < 0 && samples[i] >= 0) {
                zeroCrossings += 1
            }
        }
        let zcr = Float(zeroCrossings) / Float(samples.count)

        chunkBuffer.append(samples)

        return AudioProcessingResult(
            level: level,
            rms: rms,
            zcr: zcr,
            chunks: chunkBuffer.drainChunks()
        )
    }

    func shouldPublishLevel(nowNanoseconds: UInt64 = DispatchTime.now().uptimeNanoseconds) -> Bool {
        guard lastLevelPublicationNanoseconds == 0
                || nowNanoseconds - lastLevelPublicationNanoseconds >= Self.levelPublicationIntervalNanoseconds
        else { return false }
        lastLevelPublicationNanoseconds = nowNanoseconds
        return true
    }

    func reset() {
        chunkBuffer.clear()
        lastLevelPublicationNanoseconds = 0
    }
}
