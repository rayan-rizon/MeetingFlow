import CoreAudio
import Foundation
import MeetingFlowCore

/// What the default output device is, as Core Audio reports it. Echo
/// cancellation stands aside only for an output the OS itself names as
/// headphones: mic-level guesses read laptop speakers as headphones and let
/// the speaker's words into the user's transcript (2026-11-13).
enum AudioOutputRoute {
    struct Reading: Equatable {
        var kind: AudioOutputKind
        /// Transport and data source four-char codes, for diagnostics.
        var detail: String
    }

    /// Data source codes of the built-in output.
    static let headphonesJack: UInt32 = 0x6864_706E // 'hdpn'
    static let internalSpeaker: UInt32 = 0x6973_706B // 'ispk'

    /// Bluetooth audio and the built-in headphone jack are headphones; the
    /// built-in speaker is a speaker; anything else (USB, HDMI, aggregate,
    /// virtual, a failed query) is unknown and keeps cancellation on.
    static func kind(transport: UInt32, dataSource: UInt32?) -> AudioOutputKind {
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return .headphones
        case kAudioDeviceTransportTypeBuiltIn:
            switch dataSource {
            case headphonesJack?: return .headphones
            case internalSpeaker?: return .speakers
            default: return .unknown
            }
        default:
            return .unknown
        }
    }

    static func read(_ device: AudioObjectID = defaultOutputDevice()) -> Reading {
        guard device != kAudioObjectUnknown,
              let transport = uint32(kAudioDevicePropertyTransportType, of: device,
                                     scope: kAudioObjectPropertyScopeGlobal) else {
            return Reading(kind: .unknown, detail: "none")
        }
        let source = uint32(kAudioDevicePropertyDataSource, of: device, scope: kAudioDevicePropertyScopeOutput)
        let detail = fourCC(transport) + (source.map { "/" + fourCC($0) } ?? "")
        return Reading(kind: kind(transport: transport, dataSource: source), detail: detail)
    }

    static func defaultOutputDevice() -> AudioObjectID {
        uint32(kAudioHardwarePropertyDefaultOutputDevice, of: AudioObjectID(kAudioObjectSystemObject),
               scope: kAudioObjectPropertyScopeGlobal) ?? AudioObjectID(kAudioObjectUnknown)
    }

    static func fourCC(_ code: UInt32) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
        guard bytes.allSatisfy({ (0x20...0x7E).contains($0) }) else { return String(code) }
        return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }

    private static func uint32(_ selector: AudioObjectPropertySelector, of object: AudioObjectID,
                               scope: AudioObjectPropertyScope) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(object, &address) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }
}

/// Re-reads the output route when the default output device changes, or when
/// the current device switches data source (headphones plugged into the jack).
final class AudioOutputRouteObserver: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.meetingflow.output-route")
    private let onChange: (AudioOutputRoute.Reading) -> Void
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var systemListener: AudioObjectPropertyListenerBlock?
    private var deviceListener: AudioObjectPropertyListenerBlock?

    private static func defaultOutputAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                   mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func dataSourceAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDataSource,
                                   mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    }

    init(onChange: @escaping (AudioOutputRoute.Reading) -> Void) {
        self.onChange = onChange
    }

    func start() {
        queue.async { [self] in
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refresh() }
            systemListener = listener
            var address = Self.defaultOutputAddress()
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener)
            refresh()
        }
    }

    /// Runs on `queue`.
    private func refresh() {
        let current = AudioOutputRoute.defaultOutputDevice()
        var address = Self.dataSourceAddress()
        if current != device {
            if let listener = deviceListener, device != kAudioObjectUnknown {
                AudioObjectRemovePropertyListenerBlock(device, &address, queue, listener)
            }
            deviceListener = nil
            device = current
            if current != kAudioObjectUnknown, AudioObjectHasProperty(current, &address) {
                let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refresh() }
                deviceListener = listener
                AudioObjectAddPropertyListenerBlock(current, &address, queue, listener)
            }
        }
        onChange(AudioOutputRoute.read(current))
    }
}
