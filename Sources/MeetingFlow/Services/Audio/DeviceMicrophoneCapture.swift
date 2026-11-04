import AVFoundation
import CoreMedia

/// Records one specific microphone through `AVCaptureSession`.
///
/// Used when `MicrophoneRouting` picks a microphone other than the system
/// default (the Mac's own while a Bluetooth headset is the default).
/// AVAudioEngine cannot do that reliably on macOS: after its input unit is
/// pointed at another device the node keeps reporting the old device's format
/// and the engine fails to start (-10868), or starts and mislabels every buffer.
/// A capture session opens exactly the device it is given and labels each
/// buffer with its real format.
final class DeviceMicrophoneCapture: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    /// Interleaved samples, frames, channels, sample rate — called on the capture queue.
    typealias Handler = @Sendable (_ samples: [Float], _ frames: Int, _ channels: Int, _ sampleRate: Double, _ captureEnd: Date?) -> Void

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.interviewai.audio.device-capture", qos: .userInitiated)
    private let handler: Handler
    /// Buffers seen so far, for one diagnostic line once audio is flowing.
    private var buffersSeen = 0
    private var peakSeen: Float = 0

    /// Called when the microphone is unplugged or the session dies underneath
    /// us. Nothing else tells a capture session that its device is gone: it
    /// simply stops delivering buffers.
    var onFailure: (@Sendable () -> Void)? {
        get { failureLock.withLock { _onFailure } }
        set { failureLock.withLock { _onFailure = newValue } }
    }
    private let failureLock = NSLock()
    private var _onFailure: (@Sendable () -> Void)?
    private var observers: [NSObjectProtocol] = []

    init?(deviceUID: String, handler: @escaping Handler) {
        guard let device = AVCaptureDevice(uniqueID: deviceUID),
              let input = try? AVCaptureDeviceInput(device: device) else { return nil }
        self.handler = handler
        super.init()
        let output = AVCaptureAudioDataOutput()
        // 32-bit float, one buffer per channel, at the device's own rate and
        // channel count: channel choice and resampling stay in our pipeline.
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: true,
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        session.beginConfiguration()
        guard session.canAddInput(input), session.canAddOutput(output) else {
            session.commitConfiguration()
            return nil
        }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()
        observeFailures(of: device)
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    private func observeFailures(of device: AVCaptureDevice) {
        let center = NotificationCenter.default
        let failed: @Sendable (Notification) -> Void = { [weak self] note in
            AppLogger.audio.warning("Microphone capture lost: \(note.name.rawValue, privacy: .public)")
            self?.onFailure?()
        }
        observers = [
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil, using: failed),
            center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: device, queue: nil, using: failed),
        ]
    }

    func start() { session.startRunning() }
    func stop() {
        onFailure = nil
        session.stopRunning()
    }
    var isRunning: Bool { session.isRunning }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let description = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
              asbd.mFormatID == kAudioFormatLinearPCM,
              asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              asbd.mBitsPerChannel == 32 else { return }
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        let channels = Int(asbd.mChannelsPerFrame)
        guard frames > 0, channels > 0 else { return }

        var blockBuffer: CMBlockBuffer?
        var sizeNeeded = 0
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: &sizeNeeded, bufferListOut: nil, bufferListSize: 0,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil)
        guard sizeNeeded > 0 else { return }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: sizeNeeded, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        let listPointer = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: nil, bufferListOut: listPointer, bufferListSize: sizeNeeded,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &blockBuffer) == noErr else { return }

        let buffers = UnsafeMutableAudioBufferListPointer(listPointer)
        var samples = [Float](repeating: 0, count: frames * channels)
        let nonInterleaved = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        if nonInterleaved {
            // One buffer per channel; copy only what each buffer really holds.
            for (channel, buffer) in buffers.enumerated() where channel < channels {
                guard let data = buffer.mData else { continue }
                let available = min(frames, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
                let source = data.assumingMemoryBound(to: Float.self)
                for frame in 0..<available { samples[frame * channels + channel] = source[frame] }
            }
        } else if let buffer = buffers.first, let data = buffer.mData {
            let available = min(frames * channels, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
            let source = data.assumingMemoryBound(to: Float.self)
            for index in 0..<available { samples[index] = source[index] }
        }
        logFirstSecond(samples, channels: channels, sampleRate: asbd.mSampleRate)
        let end = AudioChunkTiming.hostEnd(
            startSeconds: sampleBuffer.presentationTimeStamp.seconds,
            hostNow: CMClockGetTime(CMClockGetHostTimeClock()).seconds,
            wallNow: Date(), duration: Double(frames) / asbd.mSampleRate)
        handler(samples, frames, channels, asbd.mSampleRate, end)
    }

    /// One line after ~1 s: the real format and the loudest sample. A peak of
    /// exactly zero means a silent path, the failure that hid for weeks before.
    private func logFirstSecond(_ samples: [Float], channels: Int, sampleRate: Double) {
        guard buffersSeen < 100 else { return }
        buffersSeen += 1
        peakSeen = max(peakSeen, samples.lazy.map(abs).max() ?? 0)
        let seconds = Double(buffersSeen * samples.count / max(channels, 1)) / max(sampleRate, 1)
        guard seconds >= 1 || buffersSeen == 100 else { return }
        buffersSeen = 100
        if peakSeen == 0 {
            AppLogger.audio.error("Microphone delivers digital silence: \(channels, privacy: .public) ch at \(Int(sampleRate), privacy: .public) Hz")
        } else {
            AppLogger.audio.info("Microphone audio flowing: \(channels, privacy: .public) ch at \(Int(sampleRate), privacy: .public) Hz, peak \(self.peakSeen, privacy: .public)")
        }
    }
}
