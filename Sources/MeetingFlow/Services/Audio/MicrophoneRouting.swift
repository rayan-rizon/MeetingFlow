import AVFoundation
import CoreAudio
import Foundation
import MeetingFlowCore

/// Which microphone the meeting records from: the one picked in Settings
/// while it is connected, otherwise the system default (rules shared with
/// Windows in `input_device_choice.rs`).
///
/// Opening a Bluetooth headset's microphone switches the headset from music
/// quality (A2DP) into call mode (HFP). Playback cuts out while it switches and
/// comes back mono and muffled, so a YouTube video or song playing alongside a
/// meeting dropped out every time the microphone started or restarted. When
/// the default input is Bluetooth, the Mac's own microphone is used instead,
/// which leaves the headset playing normally.
enum MicrophoneRouting {
    static let avoidBluetoothKey = "avoidBluetoothMicrophone"
    /// Device UID of the microphone picked in Settings; absent = system default.
    static let pickedMicrophoneKey = "pickedMicrophoneUID"

    /// Posted when the picked microphone changes, so a live meeting reopens it.
    static let pickedMicrophoneChanged = Notification.Name("MeetingFlowPickedMicrophoneChanged")

    static var pickedUID: String? {
        get { UserDefaults.standard.string(forKey: pickedMicrophoneKey) }
        set {
            guard newValue != pickedUID else { return }
            if let newValue, !newValue.isEmpty {
                UserDefaults.standard.set(newValue, forKey: pickedMicrophoneKey)
            } else {
                UserDefaults.standard.removeObject(forKey: pickedMicrophoneKey)
            }
            NotificationCenter.default.post(name: pickedMicrophoneChanged, object: nil)
        }
    }

    /// On unless the user turned it off in Settings.
    static var avoidsBluetooth: Bool {
        UserDefaults.standard.object(forKey: avoidBluetoothKey) as? Bool ?? true
    }

    struct Device: Equatable {
        let id: AudioDeviceID
        let name: String
        let transport: UInt32
        /// Core Audio's device UID, which is also `AVCaptureDevice.uniqueID`.
        var uid: String = ""
        var isBluetooth: Bool { MicrophoneRouting.isBluetooth(transport: transport) }
        var isBuiltIn: Bool { transport == kAudioDeviceTransportTypeBuiltIn }
    }

    static func isBluetooth(transport: UInt32) -> Bool {
        transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    /// The device to record from, or nil to keep the system default.
    /// A pure choice so it can be tested without audio hardware.
    static func preferredInput(default current: Device?, available: [Device], avoidBluetooth: Bool) -> Device? {
        guard avoidBluetooth, let current, current.isBluetooth else { return nil }
        return available.first(where: \.isBuiltIn)
    }

    /// The microphone to record from instead of the system default, or nil
    /// to use the default. AVAudioEngine cannot switch devices reliably, so a
    /// non-nil result is recorded through `DeviceMicrophoneCapture`.
    static func preferredDevice() -> Device? {
        let current = defaultInputDevice()
        guard let choice = captureDevice(default: current, chosen: chosenDevice(default: current, available: inputDevices())) else { return nil }
        if choice == current {
            AppLogger.audio.info("Recording from the Bluetooth \(choice.name, privacy: .public) through a capture session")
        } else {
            AppLogger.audio.info("Recording from \(choice.name, privacy: .public) instead of the default \(current?.name ?? "input", privacy: .public)")
        }
        return choice
    }

    /// The device to open through a capture session: the chosen one, else a
    /// Bluetooth default with no other microphone to swap to. `AVAudioEngine` on
    /// a headset is stopped by the system each time the headset changes
    /// profile, and reopening it triggers the next change, so the microphone
    /// was closed for a second or two out of every few for the whole meeting.
    /// Pure, so it is tested without hardware.
    static func captureDevice(default current: Device?, chosen: Device?) -> Device? {
        if let chosen, !chosen.uid.isEmpty { return chosen }
        if let current, current.isBluetooth, !current.uid.isEmpty { return current }
        return nil
    }

    /// The picked microphone, or the Bluetooth swap, or nil for the default.
    static func chosenDevice(default current: Device?, available: [Device]) -> Device? {
        let infos = available.map {
            InputDeviceInfo(uid: $0.uid, name: $0.name, isBluetooth: $0.isBluetooth, isBuiltIn: $0.isBuiltIn)
        }
        guard let uid = chooseInputDevice(devices: infos, defaultUid: current?.uid, pickedUid: pickedUID,
                                          avoidBluetooth: avoidsBluetooth) else { return nil }
        return available.first { $0.uid == uid }
    }

    /// What a running capture is recording from.
    enum ActiveInput: Equatable {
        /// `AVAudioEngine`, which follows whatever the system default input is.
        case followingDefault(uid: String)
        /// A capture session opened on one specific microphone.
        case pinned(uid: String)
    }

    /// Whether a capture that is already running should be reopened, given
    /// what the system would choose right now. Pure, so every plug / unplug
    /// case can be tested without hardware.
    ///
    /// Comparing against the live choice rather than reacting to every route
    /// event is what keeps a headset that connects, disconnects and reconnects
    /// from restarting the microphone each time: each restart is a gap in the
    /// transcript, and most events leave the right microphone already open.
    static func shouldReopen(_ active: ActiveInput, default current: Device?, chosen: Device?) -> Bool {
        if let chosen { return active != .pinned(uid: chosen.uid) }
        // No default input at all (mid-switch): nothing better to open yet.
        guard let current else { return false }
        // Pinned to the microphone that has become the default: already right.
        // Reopening to "follow the default" would only be a gap in the transcript.
        if active == .pinned(uid: current.uid) { return false }
        return active != .followingDefault(uid: current.uid)
    }

    /// `shouldReopen` against the live Core Audio state. Blocking; call it off
    /// the main actor.
    static func isStale(_ active: ActiveInput) -> Bool {
        let current = defaultInputDevice()
        let chosen = chosenDevice(default: current, available: inputDevices()).flatMap { $0.uid.isEmpty ? nil : $0 }
        return shouldReopen(active, default: current, chosen: chosen)
    }

    /// What Settings says about the microphone: the device the user sees as
    /// selected, and, when the meeting records another one on purpose, which.
    ///
    /// Showing only the recording device read as a bug: with AirBuds connected
    /// and "System default (AirBuds)" ticked in the menu, the label said
    /// "MacBook Pro Microphone". The headset is the selection; the Mac mic is
    /// what the Bluetooth swap records so the headset keeps playing in high quality.
    struct InputSummary: Equatable {
        let selected: String
        /// Set only when the meeting records a different microphone than `selected`.
        let recordingInstead: String?
    }

    static func summary(default current: Device?, available: [Device], chosen: Device?, pickedUID: String?) -> InputSummary? {
        let picked = pickedUID.flatMap { uid in available.first { $0.uid == uid } }
        guard let selected = (picked ?? current)?.name else {
            return chosen.map { InputSummary(selected: $0.name, recordingInstead: nil) }
        }
        guard let chosen, chosen.name != selected else { return InputSummary(selected: selected, recordingInstead: nil) }
        return InputSummary(selected: selected, recordingInstead: chosen.name)
    }

    static func liveSummary() -> InputSummary? {
        let current = defaultInputDevice()
        let available = inputDevices()
        return summary(default: current, available: available,
                       chosen: chosenDevice(default: current, available: available), pickedUID: pickedUID)
    }

    /// What Settings shows as the microphone in use.
    static var effectiveInputName: String? {
        let current = defaultInputDevice()
        return chosenDevice(default: current, available: inputDevices())?.name ?? current?.name
    }

    // MARK: Core Audio

    static func defaultInputDevice() -> Device? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return nil }
        return device(id)
    }

    /// Live devices with at least one input channel.
    static func inputDevices() -> [Device] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { hasInput($0) && isAlive($0) }.compactMap(device)
    }

    private static func device(_ id: AudioDeviceID) -> Device? {
        Device(id: id, name: name(of: id) ?? "Microphone", transport: transport(of: id),
               uid: string(kAudioDevicePropertyDeviceUID, of: id) ?? "")
    }

    private static func transport(of id: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : 0
    }

    private static func name(of id: AudioDeviceID) -> String? {
        string(kAudioObjectPropertyName, of: id)
    }

    private static func string(_ selector: AudioObjectPropertySelector, of id: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static func isAlive(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsAlive,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    private static func hasInput(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                                 mScope: kAudioDevicePropertyScopeInput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return false }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return false }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.contains { $0.mNumberChannels > 0 }
    }
}

/// Stops a route-change recovery from turning into a loop. Restarting the
/// microphone can itself change the route (a headset switching modes), which
/// fired another restart, and every restart is an audible dropout.
struct MicrophoneRestartLimiter {
    static let window: TimeInterval = 60
    static let maximumRestarts = 3

    private(set) var restarts: [Date] = []

    mutating func allowRestart(now: Date = Date()) -> Bool {
        restarts.removeAll { now.timeIntervalSince($0) >= Self.window }
        guard restarts.count < Self.maximumRestarts else { return false }
        restarts.append(now)
        return true
    }

    mutating func reset() { restarts.removeAll() }
}

/// How long to wait before each attempt to bring a lost microphone back.
///
/// A headset switching profiles can refuse the microphone for several seconds;
/// one attempt followed by giving up left the rest of the meeting without a
/// microphone. Early attempts are quick so a short switch costs little speech;
/// later ones are spaced out so a genuinely missing microphone is not hammered.
enum MicrophoneRecoveryPolicy {
    static let delays: [TimeInterval] = [1, 2, 4, 8, 15, 15, 15, 15, 15, 15]
    /// Failures in a row before the user is told. A short blip stays silent.
    static let failuresBeforeWarning = 3

    static func delay(forAttempt attempt: Int) -> TimeInterval? {
        guard attempt >= 1, attempt <= delays.count else { return nil }
        return delays[attempt - 1]
    }

    /// Frames must have arrived this recently for an engine to count as healthy.
    static let healthyFrameAge: TimeInterval = 2

    /// Whether an `AVAudioEngineConfigurationChange` needs the microphone
    /// reopened. A Bluetooth headset flips between call and music profiles each
    /// time its microphone is opened, which posts another change for the engine
    /// that was just opened: restarting on every one was an endless loop that
    /// kept the microphone closed for a second or two out of every few. An
    /// engine that is running and delivering audio is already on the new route.
    static func engineChangeNeedsRestart(engineIsRunning: Bool, secondsSinceLastFrame: TimeInterval) -> Bool {
        !(engineIsRunning && secondsSinceLastFrame < healthyFrameAge)
    }

    /// Wait before the `streak`-th restart in a row that the limiter refused:
    /// 4 then 8 seconds. The system has already stopped the engine by then, so
    /// the wait is time without a microphone and is kept short.
    static func backoff(streak: Int) -> TimeInterval {
        min(8, 4 * pow(2, Double(max(0, streak - 1))))
    }
}

/// Whether sound is going to headphones, which decides if the speakers can echo
/// into the microphone.
enum OutputRouting {
    /// Bluetooth output, or the Mac's own jack with something plugged in
    /// (its data source is "headphones" rather than "speakers").
    static func defaultOutputIsHeadphones() -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return false }
        return isHeadphones(transport: transport(of: id), dataSource: dataSource(of: id))
    }

    /// Pure, so the rule is tested without hardware.
    static func isHeadphones(transport: UInt32, dataSource: UInt32?) -> Bool {
        if MicrophoneRouting.isBluetooth(transport: transport) { return true }
        return transport == kAudioDeviceTransportTypeBuiltIn && dataSource == headphonesDataSource
    }

    /// `'hdpn'`: the data source Core Audio reports for the Mac's headphone jack.
    static let headphonesDataSource: UInt32 = 0x6864_706E

    private static func transport(of id: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : 0
    }

    private static func dataSource(of id: AudioDeviceID) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDataSource,
                                                 mScope: kAudioDevicePropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : nil
    }
}

/// How a lost microphone permission is reported.
///
/// The system alert is a modal window of its own that also pulls the app to the
/// front, which is exactly what must not happen while Stealth Mode is keeping
/// the app out of a shared screen. In stealth the notice goes into the overlay
/// banner instead, a window stealth already excludes from capture.
enum MicrophonePermissionNotice: Equatable {
    case systemAlert
    case overlayBanner

    static func style(stealth: Bool) -> Self { stealth ? .overlayBanner : .systemAlert }

    /// Stealth defaults to on, as the Settings switch does when never touched.
    static var isStealthOn: Bool {
        UserDefaults.standard.object(forKey: "isStealthMode") as? Bool ?? true
    }

    static let bannerText = "⚠️ Microphone access is off. Turn it on in System Settings → Privacy & Security → Microphone."
}

/// Calls back when the default microphone changes, or a microphone is added or
/// removed: a headset connecting, a USB or wired mic plugged in or pulled out.
///
/// `AVAudioEngineConfigurationChange` only reaches a capture that is using
/// `AVAudioEngine`. The capture session used while a Bluetooth headset is the
/// default gets no such signal, so a wired headset plugged in later, or a
/// picked microphone pulled out, went unnoticed.
final class InputRouteWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.interviewai.audio.route-watch", qos: .utility)
    private var listener: AudioObjectPropertyListenerBlock?
    private let selectors: [AudioObjectPropertySelector]

    /// `includesOutput` also reports a change of the default output, for a
    /// screen that shows whether headphones are on.
    init(includesOutput: Bool = false) {
        selectors = [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDevices]
            + (includesOutput ? [kAudioHardwarePropertyDefaultOutputDevice] : [])
    }

    var isWatching: Bool { queue.sync { listener != nil } }

    /// `onChange` runs on the watcher's own queue; hop before touching UI state.
    func start(_ onChange: @escaping @Sendable () -> Void) {
        queue.sync {
            guard listener == nil else { return }
            let block: AudioObjectPropertyListenerBlock = { _, _ in onChange() }
            listener = block
            for selector in selectors {
                var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                         mElement: kAudioObjectPropertyElementMain)
                AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, block)
            }
        }
    }

    func stop() {
        queue.sync {
            guard let block = listener else { return }
            for selector in selectors {
                var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                         mElement: kAudioObjectPropertyElementMain)
                AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, block)
            }
            listener = nil
        }
    }

    deinit { stop() }
}

/// Picks which channel of a multi-channel microphone to use.
///
/// The MacBook's built-in mic presents three capsules that are not phase
/// aligned: averaging them cancelled speech to a thirteenth of its level. The
/// loudest channel is used instead, smoothed and with hysteresis so the choice
/// does not flicker between capsules from one buffer to the next.
struct MicrophoneChannelSelector {
    static let smoothing: Float = 0.8
    /// Another channel must be this much louder before the choice moves.
    static let switchRatio: Float = 1.5

    private(set) var current = 0
    private var energy: [Float] = []

    mutating func select(_ interleaved: [Float], channels: Int) -> Int {
        guard channels > 1 else { return 0 }
        if energy.count != channels { energy = Array(repeating: 0, count: channels); current = 0 }
        let frames = interleaved.count / channels
        guard frames > 0 else { return current }
        for channel in 0..<channels {
            var sum: Float = 0
            var index = channel
            for _ in 0..<frames { sum += interleaved[index] * interleaved[index]; index += channels }
            energy[channel] = Self.smoothing * energy[channel] + (1 - Self.smoothing) * (sum / Float(frames))
        }
        if let loudest = energy.indices.max(by: { energy[$0] < energy[$1] }),
           loudest != current, energy[loudest] > energy[current] * Self.switchRatio {
            current = loudest
        }
        return current
    }

    static func extract(_ channel: Int, from interleaved: [Float], channels: Int) -> [Float] {
        guard channels > 1 else { return interleaved }
        return stride(from: channel, to: interleaved.count, by: channels).map { interleaved[$0] }
    }
}
