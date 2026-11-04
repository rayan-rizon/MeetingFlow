import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation

// MARK: - SystemAudioTapPermission

/// The "System Audio Recording" grant (`kTCCServiceAudioCapture`) that Core
/// Audio process taps need.
///
/// There is no public preflight for it, so this reads the same TCC entry the
/// system consults. When the private entry points cannot be resolved the answer
/// is `.unknown` and capture simply proceeds — a tap created without the grant
/// is silent, never a crash — so a future OS change cannot lock anyone out.
enum SystemAudioTapPermission {
    enum State: Equatable {
        case granted
        case denied
        /// Never asked. The first tap will raise the system's own prompt.
        case notDetermined
        case unknown
    }

    private static var service: CFString { "kTCCServiceAudioCapture" as CFString }
    private static let tccPath = "/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC"

    private typealias PreflightFunction = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias RequestFunction = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void

    static func current() -> State {
        guard let handle = dlopen(tccPath, RTLD_NOW),
              let symbol = dlsym(handle, "TCCAccessPreflight") else { return .unknown }
        let preflight = unsafeBitCast(symbol, to: PreflightFunction.self)
        switch preflight(service, nil) {
        case 0: return .granted
        case 1: return .denied
        case 2: return .notDetermined
        default: return .unknown
        }
    }

    /// Shows the system prompt if the user was never asked. Resolves with the
    /// state afterwards; a user who already answered is not asked again.
    static func requestIfNeeded() async -> State {
        let state = current()
        guard state == .notDetermined || state == .unknown else { return state }
        guard let handle = dlopen(tccPath, RTLD_NOW),
              let symbol = dlsym(handle, "TCCAccessRequest") else { return state }
        let request = unsafeBitCast(symbol, to: RequestFunction.self)
        let granted: Bool = await withCheckedContinuation { continuation in
            request(service, nil) { continuation.resume(returning: $0) }
        }
        return granted ? .granted : .denied
    }
}

// MARK: - SystemAudioTapSession

/// Captures everything the Mac is playing through a Core Audio process tap.
///
/// ScreenCaptureKit was the previous source. Any use of it outside the system
/// content picker makes macOS interrupt the user with "MeetingFlow is
/// requesting to bypass the system private window picker and directly access
/// your screen and audio" — in the middle of a meeting. A process tap reads the
/// same speaker output with only the one-time System Audio Recording grant, and
/// never goes through `replayd`, so that alert cannot appear.
///
/// The tap is mixed down to mono and the app's own output is excluded, so the
/// answer chime is never fed back into transcription as "the other speaker".
@available(macOS 14.2, *)
final class SystemAudioTapSession: @unchecked Sendable {

    enum TapError: LocalizedError {
        case permissionDenied
        case unusableFormat
        case coreAudio(String, OSStatus)

        var errorDescription: String? {
            switch self {
            case .permissionDenied: return "System audio recording was not allowed."
            case .unusableFormat: return "The system audio format is not supported."
            case .coreAudio(let step, let status): return "\(step) failed (OSStatus \(status))."
            }
        }
    }

    private let onSamples: @Sendable ([Float], Date?) -> Void
    private let onOutput: @Sendable () -> Void
    private let onInterrupted: @Sendable () -> Void
    private let queue = DispatchQueue(label: "com.meetingflow.systemaudio.tap", qos: .userInitiated)

    /// A tap only calls back while something is playing, whereas the speaker
    /// lane (and the stall monitor watching it) expects a continuous stream, as
    /// ScreenCaptureKit gave. This timer fills the gaps with silence.
    private static let heartbeatInterval: TimeInterval = 0.1
    private var heartbeat: DispatchSourceTimer?
    private let lastCallbackLock = NSLock()
    private var _lastCallback = Date.distantPast
    private var lastCallback: Date {
        get { lastCallbackLock.lock(); defer { lastCallbackLock.unlock() }; return _lastCallback }
        set { lastCallbackLock.lock(); defer { lastCallbackLock.unlock() }; _lastCallback = newValue }
    }

    private var outputListener: AudioObjectPropertyListenerBlock?
    /// The output device the tap was built against. A tap is silent once the
    /// default output moves away from it, whatever the heartbeat reports.
    private var boundOutputDevice = AudioObjectID(kAudioObjectUnknown)
    private var reportedRouteChange = false
    private var heartbeatTicks = 0
    private static let outputSelectors: [AudioObjectPropertySelector] = [
        kAudioHardwarePropertyDefaultSystemOutputDevice, kAudioHardwarePropertyDefaultOutputDevice,
    ]

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?

    /// Cleared before teardown starts so a callback already queued cannot
    /// publish audio for a capture the user has ended.
    private let activeLock = NSLock()
    private var _isActive = false
    private var isActive: Bool {
        get { activeLock.lock(); defer { activeLock.unlock() }; return _isActive }
        set { activeLock.lock(); defer { activeLock.unlock() }; _isActive = newValue }
    }

    /// `onInterrupted` fires when the default output changes, so capture is
    /// rebuilt for the new route rather than left silently dead.
    /// `hearsOwnAudio` is for the Settings speaker test, which plays its own
    /// sound and must hear it; a meeting always excludes the app's output.
    private let hearsOwnAudio: Bool
    /// Where the current default output comes from; replaced in tests.
    private let currentOutputDevice: @Sendable () -> AudioObjectID

    init(
        hearsOwnAudio: Bool = false,
        currentOutputDevice: @escaping @Sendable () -> AudioObjectID = SystemAudioTapSession.defaultOutputDevice,
        onSamples: @escaping @Sendable ([Float], Date?) -> Void,
        onOutput: @escaping @Sendable () -> Void,
        onInterrupted: @escaping @Sendable () -> Void
    ) {
        self.hearsOwnAudio = hearsOwnAudio
        self.currentOutputDevice = currentOutputDevice
        self.onSamples = onSamples
        self.onOutput = onOutput
        self.onInterrupted = onInterrupted
    }

    deinit { stop() }

    // MARK: Start / stop

    func start() throws {
        do {
            // Read before building: a change during the build must show up as
            // a difference afterwards, not be absorbed into the new baseline.
            boundOutputDevice = currentOutputDevice()
            reportedRouteChange = false
            heartbeatTicks = 0
            try createTap()
            let sampleRate = try tapSampleRate()
            try createAggregateDevice()
            try startIO(sampleRate: sampleRate)
            isActive = true
            startHeartbeat(sampleRate: sampleRate)
            observeOutputDeviceChange()
            // A headset connecting fires several output changes in a row, and
            // one landing while the previous tap was being rebuilt happened
            // before the listener above existed. It cannot be heard, so look.
            queue.async { [weak self] in self?.reportOutputChangeIfAny() }
        } catch {
            stop()
            throw error
        }
    }

    /// Stops publishing immediately; `stop()` then releases the hardware.
    func deactivate() { isActive = false }

    func stop() {
        isActive = false
        heartbeat?.cancel()
        heartbeat = nil
        stopObservingOutputDeviceChange()
        if let procID, aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        procID = nil
        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    // MARK: Setup

    private let tapUUID = UUID()

    private func createTap() throws {
        // Without our own process excluded the tap would hear the app's chime
        // and spoken-answer playback. The process object exists once the app has
        // touched Core Audio, which the microphone engine guarantees before a
        // meeting starts.
        var excluded: [AudioObjectID] = []
        if hearsOwnAudio {
            // The speaker test listens for its own sound.
        } else if let own = Self.processObject(forPID: ProcessInfo.processInfo.processIdentifier) {
            excluded.append(own)
        } else {
            AppLogger.audio.warning("🔊 Tap: own audio process not found; app output will not be excluded")
        }

        let description = CATapDescription(monoGlobalTapButExcludeProcesses: excluded)
        description.uuid = tapUUID
        description.name = "Meeting Flow speaker audio"
        description.isPrivate = true
        description.muteBehavior = CATapMuteBehavior.unmuted

        var id = AudioObjectID(kAudioObjectUnknown)
        let status = AudioHardwareCreateProcessTap(description, &id)
        guard status == noErr else { throw TapError.coreAudio("Creating the audio tap", status) }
        tapID = id
    }

    private func tapSampleRate() throws -> Double {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &format)
        guard status == noErr else { throw TapError.coreAudio("Reading the tap format", status) }
        guard format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32,
              format.mSampleRate > 0 else { throw TapError.unusableFormat }
        AppLogger.audio.info("🔊 Tap format: \(format.mSampleRate)Hz \(format.mChannelsPerFrame)ch")
        return format.mSampleRate
    }

    private func createAggregateDevice() throws {
        // The aggregate holds the tap alone. Adding the output device as a
        // sub-device also adds its input streams: on a headset (AirPods, USB,
        // a monitor with a mic) the first input buffer was then the user's own
        // microphone, transcribed as the other speaker, and opening it forced
        // Bluetooth headsets into call mode. The tap clocks itself.
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Meeting Flow speaker audio",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: tapUUID.uuidString
            ]]
        ]
        var id = AudioObjectID(kAudioObjectUnknown)
        let status = AudioHardwareCreateAggregateDevice(description as CFDictionary, &id)
        guard status == noErr else { throw TapError.coreAudio("Creating the aggregate device", status) }
        aggregateID = id
    }

    private func startIO(sampleRate: Double) throws {
        let onSamples = self.onSamples
        let onOutput = self.onOutput

        let converter = StreamingSystemAudioConverter()
        var created: AudioDeviceIOProcID?
        let createStatus = AudioDeviceCreateIOProcIDWithBlock(&created, aggregateID, queue) {
            [weak self] _, inputData, inputTime, _, _ in
            guard let self, self.isActive else { return }
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
            // Tap streams follow any sub-device inputs, so the tap is the last
            // buffer even if a device ever joins the aggregate.
            guard let buffer = buffers.last, let data = buffer.mData, buffer.mDataByteSize > 0 else { return }

            // The tap is mixed down to mono, so one float buffer is the stream.
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            let samples = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: count))
            self.lastCallback = Date()
            onOutput()
            let normalized = converter.process(samples, sourceRate: sampleRate)
            let end = AudioChunkTiming.hostEnd(
                startSeconds: AVAudioTime.seconds(forHostTime: inputTime.pointee.mHostTime),
                hostNow: CMClockGetTime(CMClockGetHostTimeClock()).seconds,
                wallNow: Date(), duration: Double(count) / sampleRate)
            if !normalized.isEmpty { onSamples(normalized, end?.addingTimeInterval(-StreamingSystemAudioConverter.filterDelay(sourceRate: sampleRate))) }
        }
        guard createStatus == noErr, let created else {
            throw TapError.coreAudio("Creating the audio callback", createStatus)
        }
        procID = created

        let startStatus = AudioDeviceStart(aggregateID, created)
        guard startStatus == noErr else { throw TapError.coreAudio("Starting audio capture", startStatus) }
    }

    // MARK: Silence and device changes

    private func startHeartbeat(sampleRate: Double) {
        let silence = [Float](repeating: 0, count: Int(AppConfig.audioSampleRate * Self.heartbeatInterval))
        let onSamples = self.onSamples
        let onOutput = self.onOutput
        lastCallback = Date()

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Self.heartbeatInterval, repeating: Self.heartbeatInterval)
        timer.setEventHandler { [weak self] in
            guard let self, self.isActive else { return }
            // The heartbeat marks output as flowing, so the pipeline's stall
            // monitor can never see a tap whose device has gone away. Check
            // the route directly, about once a second.
            self.heartbeatTicks += 1
            if self.heartbeatTicks % 10 == 0 { self.reportOutputChangeIfAny() }
            guard Date().timeIntervalSince(self.lastCallback) >= Self.heartbeatInterval * 1.5 else { return }
            onOutput()
            onSamples(silence, Date())
        }
        heartbeat = timer
        timer.resume()
    }

    private func observeOutputDeviceChange() {
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.reportOutputChangeIfAny()
        }
        outputListener = listener
        for selector in Self.outputSelectors {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener)
        }
    }

    private func stopObservingOutputDeviceChange() {
        guard let listener = outputListener else { return }
        for selector in Self.outputSelectors {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener)
        }
        outputListener = nil
    }

    /// Asks for a rebuild, once, if the default output is no longer the device
    /// this tap was built against.
    private func reportOutputChangeIfAny() {
        guard isActive, !reportedRouteChange else { return }
        let current = currentOutputDevice()
        guard current != boundOutputDevice else { return }
        reportedRouteChange = true
        AppLogger.audio.info("🔊 Tap: default output changed (\(self.boundOutputDevice, privacy: .public) → \(current, privacy: .public)); rebuilding speaker capture")
        onInterrupted()
    }

    static func defaultOutputDevice() -> AudioObjectID {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return id
    }

    // MARK: Core Audio lookups

    private static func processObject(forPID pid: pid_t) -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var pid = pid
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address,
            UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object
        )
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }
}
