import AVFoundation
import CoreAudio
import Foundation

/// Which microphone the meeting records from.
///
/// Opening a Bluetooth headset's microphone switches the headset from music
/// quality (A2DP) into call mode (HFP). Playback cuts out while it switches and
/// comes back mono and muffled, so a YouTube video or song playing alongside a
/// meeting dropped out every time the microphone started or restarted. When
/// the default input is Bluetooth, the Mac's own microphone is used instead,
/// which leaves the headset playing normally.
enum MicrophoneRouting {
    static let avoidBluetoothKey = "avoidBluetoothMicrophone"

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
        guard let choice = preferredInput(default: current, available: inputDevices(), avoidBluetooth: avoidsBluetooth),
              !choice.uid.isEmpty else { return nil }
        AppLogger.audio.info("Recording from \(choice.name, privacy: .public) so \(current?.name ?? "the headset", privacy: .public) keeps music-quality playback")
        return choice
    }

    /// What Settings shows as the microphone in use.
    static var effectiveInputName: String? {
        let current = defaultInputDevice()
        return preferredInput(default: current, available: inputDevices(), avoidBluetooth: avoidsBluetooth)?.name ?? current?.name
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
