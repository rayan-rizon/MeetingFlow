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
    private var sampleBuffer: [Float] = []
    private var cancellables = Set<AnyCancellable>()
    private var audioConverter: AVAudioConverter?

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

        // Install tap — fires on AVAudioEngine's private thread.
        // We IMMEDIATELY dispatch to our serial queue to avoid all @MainActor issues.
        input.installTap(onBus: 0, bufferSize: 4096, format: hardwareFormat) { [weak self] buffer, _ in
            guard let self else { return }
            // Take a copy of the buffer data immediately (buffer is reused by engine)
            let samples = self.extractSamplesThreadSafe(buffer,
                                                         hardwareFormat: hardwareFormat,
                                                         targetFormat: targetFormat,
                                                         converter: localConverter)
            self.processingQueue.async {
                Task { @MainActor in
                    self.processOnQueue(samples: samples)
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
        inputNode?.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        inputNode   = nil
        audioConverter = nil
        isCapturing = false
        Task { @MainActor in self.sampleBuffer.removeAll() }
        AppLogger.audio.info("Audio capture stopped")
        EventBus.shared.publish(.speechEnded(duration: 0))
    }

    // MARK: - Buffer Processing (called on processingQueue)

    private func processOnQueue(samples: [Float]) {
        guard !samples.isEmpty else { return }

        // Update level meter (RMS)
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(samples.count))
        let level = min(1.0, rms * 10)
        
        // Zero-Crossing Rate for pitch estimation
        var zeroCrossings = 0
        for i in 1..<samples.count {
            if (samples[i-1] >= 0 && samples[i] < 0) || (samples[i-1] < 0 && samples[i] >= 0) {
                zeroCrossings += 1
            }
        }
        let zcr = Float(zeroCrossings) / Float(samples.count)

        DispatchQueue.main.async { [weak self] in
            self?.inputLevel = level
        }

        // Publish raw metrics for Metronome/Visualizer
        EventBus.shared.publish(.audioLevel(rms: rms))
        EventBus.shared.publish(.audioPitchReady(pitch: zcr))

        sampleBuffer.append(contentsOf: samples)
        let chunkSize = Int(AppConfig.audioSampleRate * AppConfig.audioChunkDuration)

        while sampleBuffer.count >= chunkSize {
            let chunk = AudioChunk(samples: Array(sampleBuffer.prefix(chunkSize)))
            sampleBuffer.removeFirst(chunkSize)
            // Publish directly from processingQueue — EventBus routes each subscriber
            // to its own queue via .receive(on:), so no main-thread wrapping is needed here.
            EventBus.shared.publish(.audioChunkReady(chunk))
        }
    }

    // MARK: - Sample Extraction (safe to call from audio thread — pure memory reads)

    /// Extract float samples from buffer on the calling thread (audio thread).
    /// Does NOT call any Objective-C APIs that could deadlock.
    private func extractSamplesThreadSafe(
        _ buffer: AVAudioPCMBuffer,
        hardwareFormat: AVAudioFormat,
        targetFormat: AVAudioFormat,
        converter: AVAudioConverter?
    ) -> [Float] {
        if hardwareFormat.sampleRate == AppConfig.audioSampleRate && hardwareFormat.channelCount == 1 {
            return extractRawSamples(from: buffer)
        } else {
            guard let resampled = resample(buffer: buffer, from: hardwareFormat, to: targetFormat, converter: converter) else {
                return []
            }
            return extractRawSamples(from: resampled)
        }
    }

    private func extractRawSamples(from buffer: AVAudioPCMBuffer) -> [Float] {
        guard let floatData = buffer.floatChannelData else { return [] }
        let count = Int(buffer.frameLength)
        return Array(UnsafeBufferPointer(start: floatData[0], count: count))
    }

    private func resample(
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
        
        if status != .error && error == nil {
            // CRITICAL FIX: AVAudioConverter does not update frameLength on the output buffer!
            // We must manually set it so extractRawSamples reads the correct amount of data.
            outputBuffer.frameLength = outputBuffer.frameCapacity
            return outputBuffer
        }
        return nil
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

    private var reconfigurationTask: Task<Void, Never>?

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
