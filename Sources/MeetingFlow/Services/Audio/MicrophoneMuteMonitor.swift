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
    private var isObserving = false

    /// Queue the CoreAudio listener blocks are delivered on. Keeping it off the
    /// main queue means a busy UI cannot delay HAL's callback dispatch.
    private let listenerQueue = DispatchQueue(label: "com.meetingflow.mutemonitor")

    /// Retained so each listener can be removed with the same block pointer it
    /// was registered with — CoreAudio matches on identity, and dropping these
    /// would leak the registrations past `stop()`.
    private var deviceMuteListener: AudioObjectPropertyListenerBlock?
    private var defaultDeviceListener: AudioObjectPropertyListenerBlock?

    private static var defaultInputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultInputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    /// Elements to watch for mute. Devices differ over whether they publish it
    /// on the master element or per channel, which is why `readMuteProperty`
    /// tries all three; the listeners have to cover the same set.
    private static let muteElements: [AudioObjectPropertyElement] = [
        AudioObjectPropertyElement(kAudioObjectPropertyElementMain), 1, 2
    ]

    private init() {}

    // MARK: - Lifecycle

    /// Observe the system input's mute state.
    ///
    /// Event-driven rather than polled. The previous implementation woke the
    /// main run loop once a second for the entire time the app was running,
    /// including while it sat idle in the menu bar with no meeting — enough to
    /// keep macOS from ever granting the process App Nap or letting the CPU
    /// settle into its deeper idle states. `AudioObjectAddPropertyListenerBlock`
    /// is the block-based listener API, so the "requires a C callback" caveat
    /// the old comment gave for not using it does not apply.
    public func start() {
        guard !isObserving else { return }
        isObserving = true

        let onDefaultDeviceChange: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in self?.rebindToDefaultInputDevice() }
        }
        defaultDeviceListener = onDefaultDeviceChange
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &Self.defaultInputAddress,
            listenerQueue,
            onDefaultDeviceChange
        )

        rebindToDefaultInputDevice()
    }

    public func stop() {
        guard isObserving else { return }
        isObserving = false

        if let listener = defaultDeviceListener {
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &Self.defaultInputAddress,
                listenerQueue,
                listener
            )
            defaultDeviceListener = nil
        }

        removeDeviceMuteListener()
        observedDeviceID = nil
        isMuted = false
    }

    // MARK: - Listener binding

    /// Point the mute listener at whatever the current default input is.
    ///
    /// The mute property lives on the *device*, so switching inputs — plugging
    /// in a headset, AirPods connecting — means unregistering from the old
    /// device and registering on the new one.
    private func rebindToDefaultInputDevice() {
        // A HAL notification already dispatched on `listenerQueue` still runs
        // its block after `stop()` has removed the registrations, and that block
        // hops here on the main actor. Without this guard it would re-register
        // listeners on the hardware device while `isObserving` is already false
        // — and the `guard isObserving` in `stop()` then makes every later stop
        // a no-op, so the resurrected listeners live for the rest of the process.
        guard isObserving else { return }
        removeDeviceMuteListener()

        guard let deviceID = defaultInputDeviceID() else {
            observedDeviceID = nil
            if isMuted { isMuted = false }
            return
        }
        observedDeviceID = deviceID

        let onMuteChange: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in self?.refresh() }
        }
        deviceMuteListener = onMuteChange

        for element in Self.muteElements {
            var address = Self.muteAddress(element: element)
            guard AudioObjectHasProperty(deviceID, &address) else { continue }
            AudioObjectAddPropertyListenerBlock(deviceID, &address, listenerQueue, onMuteChange)
        }

        // Read once on bind: listeners only report transitions, so the state at
        // the moment of binding has to be sampled directly.
        refresh()
    }

    private func removeDeviceMuteListener() {
        guard let deviceID = observedDeviceID, let listener = deviceMuteListener else { return }
        for element in Self.muteElements {
            var address = Self.muteAddress(element: element)
            guard AudioObjectHasProperty(deviceID, &address) else { continue }
            AudioObjectRemovePropertyListenerBlock(deviceID, &address, listenerQueue, listener)
        }
        deviceMuteListener = nil
    }

    private static func muteAddress(element: AudioObjectPropertyElement) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: element
        )
    }

    // MARK: - Reading CoreAudio

    private func refresh() {
        // Same reasoning as `rebindToDefaultInputDevice`: an in-flight mute
        // notification must not write `isMuted` after the monitor was stopped.
        guard isObserving else { return }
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
