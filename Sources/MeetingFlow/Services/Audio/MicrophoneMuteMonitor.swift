import Combine
import CoreAudio
import Foundation

// MARK: - MicrophoneMuteMonitor

/// Tracks whether the default input device is muted at the system level.
///
/// When the user is muted, nothing the app does is observable to the meeting —
/// that is free airtime. The overlay can be more forthcoming (full prose rather
/// than glance fragments, longer prompts) precisely because there is no cost to
/// the user reading for a moment.
///
/// **What this can and cannot see.** It reads CoreAudio's mute property on the
/// default input device, so it catches the system mute, hardware mute keys, and
/// apps that mute the device itself. It does *not* see in-app mute in Zoom,
/// Meet or Teams — those keep the device live and drop the audio internally,
/// and there is no API that exposes it without each vendor's SDK. So `isMuted
/// == true` is reliable; `isMuted == false` only means "not muted at the system
/// level". Every use of this must be safe under that asymmetry: it may only
/// *add* helpfulness when muted, never withhold anything when not.
@MainActor
public final class MicrophoneMuteMonitor: ObservableObject {

    public static let shared = MicrophoneMuteMonitor()

    /// True only when the system input is definitively muted. See the type
    /// documentation for why `false` is weaker than it looks.
    @Published public private(set) var isMuted: Bool = false

    private var observedDeviceID: AudioDeviceID?
    private var pollTimer: Timer?

    private init() {}

    // MARK: - Lifecycle

    public func start() {
        guard pollTimer == nil else { return }
        refresh()
        // CoreAudio property listeners require a C callback and careful
        // teardown; at this cadence a poll is cheaper to reason about and the
        // latency is imperceptible for a UI hint.
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer.tolerance = 0.3
        pollTimer = timer
    }

    public func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        observedDeviceID = nil
        isMuted = false
    }

    // MARK: - Reading CoreAudio

    private func refresh() {
        guard let deviceID = defaultInputDeviceID() else {
            if isMuted { isMuted = false }
            return
        }
        observedDeviceID = deviceID

        let muted = readMuteProperty(for: deviceID)
        if muted != isMuted {
            isMuted = muted
            AppLogger.audio.info("System input mute changed: \(muted)")
        }
    }

    private func defaultInputDeviceID() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        return deviceID
    }

    /// Reads `kAudioDevicePropertyMute`. Many devices expose it per-channel
    /// rather than on the master element, so both are tried before concluding
    /// the device simply doesn't report mute (in which case: not muted).
    private func readMuteProperty(for deviceID: AudioDeviceID) -> Bool {
        for element in [kAudioObjectPropertyElementMain, 1, 2] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: AudioObjectPropertyElement(element)
            )
            guard AudioObjectHasProperty(deviceID, &address) else { continue }

            var muted = UInt32(0)
            var size = UInt32(MemoryLayout<UInt32>.size)
            let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &muted)
            if status == noErr {
                return muted != 0
            }
        }
        return false
    }
}
