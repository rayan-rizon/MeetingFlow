import AppKit
import ApplicationServices
import CoreAudio
import MeetingFlowCore

/// Reads the permission-free signals the shared core turns into "a call is on".
///
/// - Which processes hold the microphone: Core Audio's process objects
///   (macOS 14+) say this per process, with no permission and no prompt.
/// - Which apps run: `NSWorkspace`.
/// - Window titles: `CGWindowList`. macOS only fills in titles when the app
///   already has Screen Recording access; without it the owners still come
///   through and the titles are simply empty. It never prompts.
enum MeetingSignalSampler {
    static func sample() -> MeetingSignals {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications
        let bundleByPID = Dictionary(apps.map { ($0.processIdentifier, $0.bundleIdentifier ?? $0.localizedName ?? "") },
                                     uniquingKeysWith: { a, _ in a })
        let micPIDs = microphoneProcesses().filter { $0.pid != ownPID }
        let micIDs = micPIDs.compactMap { $0.bundleID ?? bundleByPID[$0.pid] }.filter { !$0.isEmpty }
        return MeetingSignals(
            micProcesses: micIDs,
            runningProcesses: apps.compactMap(\.bundleIdentifier),
            windows: windows(bundleByPID: bundleByPID, excluding: ownPID),
            micInUse: !micPIDs.isEmpty || defaultInputIsRunningSomewhere()
        )
    }

    // MARK: Core Audio

    struct AudioProcess { let pid: pid_t; let bundleID: String? }

    static func microphoneProcesses() -> [AudioProcess] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else { return [] }
        return objects.compactMap { object in
            guard uint32(object, kAudioProcessPropertyIsRunningInput) == 1 else { return nil }
            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            var pidAddress = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyPID,
                                                        mScope: kAudioObjectPropertyScopeGlobal,
                                                        mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectGetPropertyData(object, &pidAddress, 0, nil, &pidSize, &pid) == noErr else { return nil }
            return AudioProcess(pid: pid, bundleID: string(object, kAudioProcessPropertyBundleID))
        }
    }

    private static func uint32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr,
              let string = value?.takeRetainedValue() as String?, !string.isEmpty else { return nil }
        return string
    }

    static func defaultInputDevice() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }
        return device
    }

    static func defaultInputIsRunningSomewhere() -> Bool {
        guard let device = defaultInputDevice() else { return false }
        return uint32(device, kAudioDevicePropertyDeviceIsRunningSomewhere) == 1
    }

    // MARK: Windows

    static func windows(bundleByPID: [pid_t: String], excluding ownPID: pid_t) -> [ObservedWindow] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return list.compactMap { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  (info[kCGWindowLayer as String] as? Int ?? 0) == 0 else { return nil }
            let owner = bundleByPID[pid] ?? (info[kCGWindowOwnerName as String] as? String ?? "")
            let title = info[kCGWindowName as String] as? String ?? ""
            return ObservedWindow(owner: owner, title: title)
        }
    }
}
