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

/// Reads the call app's own mute control through Accessibility.
///
/// Zoom lists "Mute Audio" / "Unmute Audio" in its Meeting menu, which is
/// cheap to read and present even when the toolbar is hidden. Teams and Webex
/// expose a toolbar button named "Mute" / "Unmute"; their windows are walked
/// with a hard node budget. Browsers are not read: their call controls live in
/// web content that is not reliably exposed, so a browser call reports
/// Unknown and the microphone keeps transcribing.
enum CallMuteReader {
    static let callApps: [String] = [
        "us.zoom.xos", "com.microsoft.teams2", "com.microsoft.teams", "Cisco-Systems.Spark", "com.webex.meetingmanager",
    ]

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Lists Meeting Flow under Accessibility and opens that page of System
    /// Settings. User-initiated only. Asking with the prompt option is what
    /// adds the app to the list, but macOS shows its own prompt only the first
    /// time; after that the call is silent and the button looked dead. So the
    /// page is opened as well, and the user turns Meeting Flow on there.
    static func requestAccess() {
        // The literal value of kAXTrustedCheckOptionPrompt (a global var Swift 6 rejects).
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        guard !AXIsProcessTrustedWithOptions(options) else { return }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Labels of every candidate mute control in running call apps.
    /// Runs Accessibility IPC; call off the main actor.
    static func labels() -> [String] {
        guard isTrusted else { return [] }
        var labels: [String] = []
        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier, callApps.contains(id) else { continue }
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.25)
            if id == "us.zoom.xos" {
                labels += menuLabels(element, menuTitle: "Meeting")
            }
            if labels.isEmpty {
                labels += windowButtonLabels(element)
            }
        }
        return labels
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    private static func text(_ element: AXUIElement) -> [String] {
        [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute]
            .compactMap { attribute(element, $0) as? String }
            .filter { !$0.isEmpty }
    }

    private static func isMuteish(_ label: String) -> Bool {
        let l = label.lowercased()
        return l.contains("mute") || l.contains("microphone")
    }

    static func menuLabels(_ app: AXUIElement, menuTitle: String) -> [String] {
        guard let bar = attribute(app, kAXMenuBarAttribute) else { return [] }
        let barElement = bar as! AXUIElement // swiftlint:disable:this force_cast
        for item in children(barElement) where (attribute(item, kAXTitleAttribute) as? String) == menuTitle {
            return children(item).flatMap(children).flatMap(text).filter(isMuteish)
        }
        return []
    }

    static func windowButtonLabels(_ app: AXUIElement, budget: Int = 1_500) -> [String] {
        var queue = (attribute(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        var visited = 0
        var labels: [String] = []
        while !queue.isEmpty, visited < budget {
            let element = queue.removeFirst()
            visited += 1
            if (attribute(element, kAXRoleAttribute) as? String) == kAXButtonRole as String
                || (attribute(element, kAXRoleAttribute) as? String) == kAXCheckBoxRole as String {
                labels += text(element).filter(isMuteish)
                continue
            }
            queue += children(element)
        }
        return labels
    }
}
