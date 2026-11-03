import Accelerate
@preconcurrency import AVFoundation
import Combine
import CoreMedia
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
    /// Set instead of the engine when a non-default microphone is recorded.
    private var deviceCapture: DeviceMicrophoneCapture?
    /// Test double's teardown, held where the real hardware handles would be.
    private var stubStop: (@Sendable () -> Void)?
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

    /// Where microphone hardware is opened and closed. Serial, so a stop always
    /// finishes before the start queued behind it.
    private let captureQueue = DispatchQueue(
        label: "com.interviewai.audio.capture-lifecycle",
        qos: .userInitiated
    )
    /// Bumped by every `stopCapture`; a start remembers the value it began under.
    private var captureGeneration = 0
    /// The generation of a start currently awaiting hardware, if any.
    private var startingGeneration: Int?
    private let startHardware: @Sendable (_ deliver: @escaping @Sendable (RawFrames) -> Void) throws -> StartedCapture

    /// Debounced restart after an `AVAudioEngineConfigurationChange`. Declared
    /// here rather than beside its handler because `stopCapture` cancels it.
    private var reconfigurationTask: Task<Void, Never>?
    private var restartLimiter = MicrophoneRestartLimiter()
    private let processingState = ProcessingState(
        chunkSize: Int(AppConfig.audioSampleRate * AppConfig.audioChunkDuration)
    )

    // MARK: - Init

    public convenience init() {
        self.init(permissionStatus: AVCaptureDevice.authorizationStatus(for: .audio), startHardware: nil)
    }

    /// `startHardware` replaces the blocking hardware bring-up so tests can
    /// stall it on purpose and watch what the main actor does meanwhile.
    init(
        permissionStatus: AVAuthorizationStatus,
        startHardware: (@Sendable (_ deliver: @escaping @Sendable (RawFrames) -> Void) throws -> StartedCapture)?
    ) {
        self.permissionStatus = permissionStatus
        self.startHardware = startHardware ?? { deliver in
            try Self.bringUpHardware(deliver: deliver, copyFrames: Self.copyFrames(from:))
        }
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

    /// Starts the microphone. Suspends while the hardware comes up.
    ///
    /// `AVAudioEngine.inputNode` and `start()` are synchronous round trips to
    /// the audio server, and the Core Audio device queries behind
    /// `MicrophoneRouting` are too. Run on the main actor they froze the whole
    /// app for as long as `coreaudiod` took to answer — over two seconds when a
    /// Bluetooth headset was switching profiles or another app held the device,
    /// reported as "App Hanging" at `startCapture` and at `inputNode`. The
    /// hardware work now happens on `captureQueue`; only the bookkeeping lands
    /// back here.
    public func startCapture() async throws {
        guard permissionStatus == .authorized else {
            EventBus.shared.publish(.errorOccurred(.audioPermissionDenied))
            throw AppError.audioPermissionDenied
        }
        guard !isCapturing else { return }
        // A start that is still bringing hardware up for the current
        // generation will finish the job; a second one would race it for the
        // device. One left over from before a `stopCapture` is stale — it
        // tears itself down when it lands — so it does not block a new start.
        if startingGeneration == captureGeneration { return }

        let generation = captureGeneration
        startingGeneration = generation
        defer { if startingGeneration == generation { startingGeneration = nil } }

        let targetFormat = self.outputFormat
        // Conversion follows each buffer's own format (see `ConverterCache`).
        let converterCache = ConverterCache()
        let deliver: @Sendable (RawFrames) -> Void = { [weak self] frames in
            self?.process(frames, targetFormat: targetFormat, converters: converterCache)
        }

        let startHardware = self.startHardware
        let started: StartedCapture = try await withCheckedThrowingContinuation { continuation in
            captureQueue.async {
                continuation.resume(with: Result {
                    try startHardware(deliver)
                })
            }
        }

        // `stopCapture` ran while the hardware was starting (or another start
        // won): this result belongs to a capture nobody wants any more.
        guard generation == captureGeneration, !isCapturing else {
            tearDown(started)
            return
        }

        switch started {
        case .device(let capture, let name):
            deviceCapture = capture
            AppLogger.audio.info("Audio capture started — \(name, privacy: .public) via capture session → 16kHz")
        case .engine(let engine, let input, let hardwareRate):
            audioEngine = engine
            inputNode = input
            AppLogger.audio.info("Audio capture started — hardware: \(hardwareRate, privacy: .public)Hz → 16kHz")
        case .stub(let stop):
            stubStop = stop
        }
        isCapturing = true
    }

    /// Hardware a start produced, handed from `captureQueue` back to the main
    /// actor. Not `Sendable` by type; safe because exactly one side holds it at
    /// a time and the queue never touches it again after returning it.
    enum StartedCapture: @unchecked Sendable {
        case device(DeviceMicrophoneCapture, name: String)
        case engine(AVAudioEngine, AVAudioInputNode, hardwareRate: Double)
        /// Stands in for hardware in tests; `stop` runs when it is torn down.
        case stub(stop: @Sendable () -> Void)
    }

    /// Opens the microphone. Blocking — only ever called on `captureQueue`.
    nonisolated private static func bringUpHardware(
        deliver: @escaping @Sendable (RawFrames) -> Void,
        copyFrames: @escaping @Sendable (AVAudioPCMBuffer) -> RawFrames
    ) throws -> StartedCapture {
        // A Bluetooth headset's mic would drop its playback into call mode, so
        // another microphone is recorded instead, through a capture session.
        if let device = MicrophoneRouting.preferredDevice(),
           let capture = DeviceMicrophoneCapture(deviceUID: device.uid, handler: { samples, frames, channels, rate, captureEnd in
               deliver(RawFrames(samples: samples, frameCount: AVAudioFrameCount(frames),
                                 channelCount: channels, sampleRate: rate, captureEndTimestamp: captureEnd))
           }) {
            capture.start()
            return .device(capture, name: device.name)
        }

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let hardwareFormat = input.outputFormat(forBus: 0)

        guard hardwareFormat.sampleRate > 0 else {
            throw AppError.audioInputUnavailable
        }

        // Install tap — fires on AVAudioEngine's private thread.
        // Keep extraction, metering, chunk assembly, and event publication off-main.
        input.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, when in
            // The engine reuses `buffer` as soon as this closure returns, so the
            // data has to be copied here — but *only* copied. Format conversion
            // used to run here too, which meant `AVAudioPCMBuffer` allocation and
            // an `AVAudioConverter` pass on the tap thread on every callback.
            // That thread feeds the capture pipeline; work queued on it is
            // latency charged directly to transcription, and the allocator locks
            // it takes are shared with the rest of the process. Copy here,
            // convert on `processingQueue`.
            var frames = copyFrames(buffer)
            if when.isHostTimeValid {
                frames.captureEndTimestamp = AudioChunkTiming.hostEnd(
                    startSeconds: AVAudioTime.seconds(forHostTime: when.hostTime),
                    hostNow: CMClockGetTime(CMClockGetHostTimeClock()).seconds,
                    wallNow: Date(), duration: Double(buffer.frameLength) / buffer.format.sampleRate)
            }
            deliver(frames)
        }

        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            AppLogger.audio.error("Audio engine start failed: \(error.localizedDescription, privacy: .public)")
            throw AppError.audioInputUnavailable
        }
        return .engine(engine, input, hardwareRate: hardwareFormat.sampleRate)
    }

    /// Stops hardware off the main actor. `AVAudioEngine.stop` and
    /// `AVCaptureSession.stopRunning` block on the audio server just as the
    /// start does, and the shared serial queue keeps a stop ordered before the
    /// start that follows it (a route-change restart is exactly that pair).
    private func tearDown(_ started: StartedCapture) {
        captureQueue.async {
            switch started {
            case .device(let capture, _):
                capture.stop()
            case .engine(let engine, let input, _):
                input.removeTap(onBus: 0)
                engine.stop()
            case .stub(let stop):
                stop()
            }
        }
    }

    /// Converts, meters, chunks and publishes one copied buffer, off the
    /// capture thread. Shared by the engine tap and `DeviceMicrophoneCapture`.
    nonisolated private func process(_ rawFrames: RawFrames, targetFormat: AVAudioFormat, converters: ConverterCache) {
        let processingState = self.processingState
        processingQueue.async { [weak self] in
            guard let self else { return }
            let samples = self.convertFrames(rawFrames, targetFormat: targetFormat, converters: converters)
            let result = processingState.process(samples: samples)
            guard !result.isEmpty else { return }

            if processingState.shouldPublishLevel() {
                Task { @MainActor [weak self] in
                    self?.inputLevel = result.level
                }
            }

            EventBus.shared.publish(.audioLevel(rms: result.rms))
            EventBus.shared.publish(.audioPitchReady(pitch: result.zcr))

            #if DEBUG
            if DebugAudioReplay.isActive { return }
            #endif
            for (index, chunk) in result.chunks.enumerated() {
                let end = rawFrames.captureEndTimestamp.map {
                    AudioChunkTiming.endTime(inputEnd: $0, remainingSamples: processingState.remainingSamples,
                                             laterChunkSamples: (result.chunks.count - index - 1) * chunk.count)
                }
                EventBus.shared.publish(.audioChunkReady(AudioChunk(samples: chunk, captureEndTimestamp: end)))
            }
        }
    }

    public func stopCapture() {
        // Invalidates a start that is still bringing hardware up, even when
        // nothing is capturing yet: it sees the new generation when it lands
        // and tears itself down instead of switching the microphone on after
        // the user asked for it to be off.
        captureGeneration &+= 1
        guard isCapturing else { return }
        // A route-change recovery may be sitting in its 2-second debounce. It
        // ends by calling `startCapture()`, so leaving it pending means the
        // microphone switches itself back on after the user has stopped it.
        // The recovery path clears this handle before it calls `stopCapture`,
        // so cancelling here never cancels the recovery in progress.
        reconfigurationTask?.cancel()
        reconfigurationTask = nil
        if let deviceCapture {
            tearDown(.device(deviceCapture, name: ""))
        } else if let audioEngine, let inputNode {
            tearDown(.engine(audioEngine, inputNode, hardwareRate: 0))
        } else if let stubStop {
            tearDown(.stub(stop: stubStop))
        }
        stubStop = nil
        deviceCapture = nil
        audioEngine = nil
        inputNode   = nil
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
    struct RawFrames {
        var samples: [Float]
        var frameCount: AVAudioFrameCount
        var channelCount: Int
        var sampleRate: Double = 0
        var captureEndTimestamp: Date? = nil
    }

    /// Copy the tap buffer's samples out. Called on the audio thread, so it does
    /// nothing but read memory — no conversion, no Objective-C, no framework
    /// calls that could take a lock the audio thread must not wait on.
    nonisolated private static func copyFrames(from buffer: AVAudioPCMBuffer) -> RawFrames {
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
                    frames,
                    floatData[channel], 1,
                    base.advanced(by: channel), channelCount
                )
            }
        }
        return RawFrames(samples: samples, frameCount: frameCount, channelCount: channelCount,
                         sampleRate: buffer.format.sampleRate)
    }

    /// Convert copied frames to the pipeline's target format. Runs on
    /// `processingQueue`, never on the audio thread.
    nonisolated private func convertFrames(
        _ raw: RawFrames,
        targetFormat: AVAudioFormat,
        converters: ConverterCache
    ) -> [Float] {
        guard raw.frameCount > 0, raw.channelCount > 0, raw.sampleRate > 0 else { return [] }

        // Multi-channel mics (the MacBook's own presents 3 capsules) become one
        // channel here, never inside AVAudioConverter: it turns a discrete
        // 3→1 downmix into pure silence without reporting an error.
        var raw = raw
        if raw.channelCount > 1 {
            let channel = converters.channelSelector.select(raw.samples, channels: raw.channelCount)
            raw = RawFrames(samples: MicrophoneChannelSelector.extract(channel, from: raw.samples, channels: raw.channelCount),
                            frameCount: raw.frameCount, channelCount: 1, sampleRate: raw.sampleRate, captureEndTimestamp: raw.captureEndTimestamp)
        }

        if raw.sampleRate == AppConfig.audioSampleRate {
            return raw.samples
        }

        guard let sourceFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                               sampleRate: raw.sampleRate,
                                               channels: AVAudioChannelCount(raw.channelCount),
                                               interleaved: false),
              let sourceBuffer = makeBuffer(from: raw, format: sourceFormat),
              let resampled = resample(
                  buffer: sourceBuffer,
                  from: sourceFormat,
                  to: targetFormat,
                  converter: converters.converter(from: sourceFormat, to: targetFormat)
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
        // Never write more channels than the buffer has: one extra channel is
        // a write through a pointer past the end of `floatChannelData`.
        let channels = min(raw.channelCount, Int(format.channelCount))
        guard raw.samples.count >= frames * raw.channelCount else { return nil }
        raw.samples.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return }
            for channel in 0..<channels {
                cblas_scopy(
                    frames,
                    base.advanced(by: channel), raw.channelCount,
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
        // A microphone picked in Settings mid-meeting is opened the same way a
        // route change is: stop, settle, reopen on the new choice.
        NotificationCenter.default.publisher(for: MicrophoneRouting.pickedMicrophoneChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.handleEngineReconfiguration() }
            }
            .store(in: &cancellables)
    }

    private func handleEngineReconfiguration() {
        guard isCapturing else { return }
        AppLogger.audio.warning("Audio engine reconfigured — triggered restart with debounce")
        
        // Repeated route changes back off instead of restarting every two
        // seconds: each restart is an audible gap in whatever else is playing.
        let settleSeconds: UInt64 = restartLimiter.allowRestart() ? 2 : 10
        reconfigurationTask?.cancel()
        reconfigurationTask = Task {
            // Wait for system audio route to settle (headphone plug-in can fire multiple times)
            // 2 seconds is safer for slower Bluetooth/Headset switches
            try? await Task.sleep(nanoseconds: settleSeconds * 1_000_000_000)
            guard !Task.isCancelled else { return }
            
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
                try await self.startCapture()
                AppLogger.audio.info("Audio capture successfully recovered after reconfiguration")
            } catch {
                AppLogger.audio.error("Audio capture failed to recover: \(error.localizedDescription, privacy: .public)")
                // Notify user if recovery failed after multiple attempts
                EventBus.shared.publish(.errorOccurred(.audioInputUnavailable))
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

/// The converter for the format buffers are arriving in, rebuilt when that
/// format changes. Used only on the capture service's processing queue.
private final class ConverterCache: @unchecked Sendable {
    private var source: AVAudioFormat?
    private var converter: AVAudioConverter?
    var channelSelector = MicrophoneChannelSelector()

    func converter(from format: AVAudioFormat, to target: AVAudioFormat) -> AVAudioConverter? {
        if let converter, let source, source == format { return converter }
        source = format
        converter = AVAudioConverter(from: format, to: target)
        return converter
    }
}

/// Queue-confined audio processing state for meter updates and fixed-size chunking.
private final class ProcessingState: @unchecked Sendable {
    private let chunkBuffer: FloatSampleChunkBuffer
    private var lastLevelPublicationNanoseconds: UInt64 = 0
    private static let levelPublicationIntervalNanoseconds: UInt64 = 100_000_000

    init(chunkSize: Int) {
        self.chunkBuffer = FloatSampleChunkBuffer(chunkSize: chunkSize)
    }

    var remainingSamples: Int { chunkBuffer.sampleCount }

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
