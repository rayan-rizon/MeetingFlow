import AppKit
import AVFoundation
import CoreGraphics
import Observation

/// Owns permission requests independently of the page's rendering lifecycle.
/// A denied request must lead to Settings, never another request/spinner loop.
@MainActor @Observable
final class OnboardingPermissions {
    enum Permission { case microphone, screenRecording, systemAudio }

    @MainActor struct Dependencies {
        var microphoneStatus: @MainActor () -> AVAuthorizationStatus
        var requestMicrophone: @MainActor () async -> Bool
        var screenGranted: @MainActor () -> Bool
        var requestScreen: @MainActor () -> Bool
        var screenWasRequested: @MainActor () -> Bool
        var rememberScreenRequest: @MainActor () -> Void
        var openSettings: @MainActor (Permission) -> Bool
        var restart: @MainActor () async throws -> Void
        /// System Audio Recording is a separate macOS grant from Screen Recording
        /// (listed as "System Audio Recording Only"); hearing the other speaker needs both.
        var systemAudioStatus: @MainActor () -> SystemAudioTapPermission.State = { .granted }
        var requestSystemAudio: @MainActor () async -> Void = {}

        static var live: Self {
            Self(
                microphoneStatus: { AVCaptureDevice.authorizationStatus(for: .audio) },
                requestMicrophone: { await AVCaptureDevice.requestAccess(for: .audio) },
                screenGranted: { CGPreflightScreenCaptureAccess() },
                requestScreen: { CGRequestScreenCaptureAccess() },
                screenWasRequested: { UserDefaults.standard.bool(forKey: "onboardingScreenPermissionRequested") },
                rememberScreenRequest: { UserDefaults.standard.set(true, forKey: "onboardingScreenPermissionRequested") },
                openSettings: { permission in
                    // System Audio Recording lives in the Screen & System Audio Recording pane.
                    let pane = permission == .microphone ? "Privacy_Microphone" : "Privacy_ScreenCapture"
                    guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return false }
                    return NSWorkspace.shared.open(url)
                },
                restart: {
                    // Launch Services must reopen only after this process exits.
                    // Starting a second instance first races AppKit registration
                    // and teardown, leaving the replacement without a window.
                    let relauncher = Process()
                    relauncher.executableURL = URL(fileURLWithPath: "/bin/sh")
                    relauncher.arguments = [
                        "-c",
                        "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open -n \"$2\"",
                        "meeting-flow-relaunch",
                        String(ProcessInfo.processInfo.processIdentifier),
                        Bundle.main.bundleURL.path
                    ]
                    relauncher.standardInput = FileHandle.nullDevice
                    relauncher.standardOutput = FileHandle.nullDevice
                    relauncher.standardError = FileHandle.nullDevice
                    try relauncher.run()
                    NSApp.terminate(nil)
                },
                systemAudioStatus: { SystemAudioTapPermission.current() },
                requestSystemAudio: { _ = await SystemAudioTapPermission.requestIfNeeded() }
            )
        }
    }

    private let dependencies: Dependencies
    private var waitingForScreenSettings = false
    private(set) var microphoneStatus: AVAuthorizationStatus = .notDetermined
    private(set) var screenGranted = false
    private(set) var screenWasRequested = false
    private(set) var systemAudioState: SystemAudioTapPermission.State = .granted
    private(set) var isCheckingMic = false
    private(set) var isCheckingScreen = false
    private(set) var isCheckingSystemAudio = false
    private(set) var isRestarting = false
    var showRestartGuidance = false
    private(set) var recoveryMessage: String?

    init(dependencies: Dependencies = .live) {
        self.dependencies = dependencies
        refresh()
    }

    /// The permission the Access screen's primary button asks for next.
    var nextPending: Permission? {
        OnboardingFlowPolicy.nextPermission(micGranted: micGranted, screenGranted: screenGranted,
                                            systemAudioGranted: systemAudioGranted)
    }

    /// An answer macOS cannot give counts as allowed, as it does when capturing.
    var systemAudioGranted: Bool { systemAudioState == .granted || systemAudioState == .unknown }
    /// Refused earlier: macOS never asks again, only the System Settings switch changes it.
    var systemAudioNeedsSettings: Bool { systemAudioState == .denied }
    /// What the "Screen & system audio" row stands for: both grants are on.
    var speakerGranted: Bool { screenGranted && systemAudioGranted }

    /// Screen & System Audio Recording was asked for and is still off: the person
    /// has to turn it on in System Settings, and macOS may need a relaunch to see it.
    var screenAwaitingSettings: Bool { screenWasRequested && !screenGranted }

    /// Asks for whatever is still missing, in order, so one button covers both.
    func requestNext() async {
        switch nextPending {
        case .microphone: await requestMicrophone()
        case .screenRecording: requestScreen()
        case .systemAudio: await requestSystemAudio()
        case nil: break
        }
    }

    /// Opens the right System Settings pane for a permission.
    func openSettingsPane(for permission: Permission) {
        openSettings(permission)
    }

    var micGranted: Bool { microphoneStatus == .authorized }
    var microphoneNeedsSettings: Bool { microphoneStatus == .denied || microphoneStatus == .restricted }
    var isBusy: Bool { isCheckingMic || isCheckingScreen || isCheckingSystemAudio || isRestarting }

    func refresh() {
        microphoneStatus = dependencies.microphoneStatus()
        screenGranted = dependencies.screenGranted()
        screenWasRequested = dependencies.screenWasRequested()
        systemAudioState = dependencies.systemAudioStatus()
    }

    func didBecomeActive() {
        refresh()
        guard waitingForScreenSettings else { return }
        waitingForScreenSettings = false
        // A false preflight may be cached until restart. Let the user confirm
        // they enabled access; never restart automatically or claim it is granted.
        showRestartGuidance = !screenGranted
    }

    func requestMicrophone() async {
        guard !isBusy else { return }
        refresh()
        guard !micGranted else { return }
        recoveryMessage = nil
        if microphoneNeedsSettings {
            openSettings(.microphone)
            return
        }
        isCheckingMic = true
        defer { isCheckingMic = false }
        _ = await dependencies.requestMicrophone()
        refresh()
    }

    func requestScreen() {
        guard !isBusy else { return }
        refresh()
        guard !screenGranted else { return }
        recoveryMessage = nil
        if screenWasRequested {
            // See SystemAudioStatus: the flag can outlive macOS's own record, so
            // ask again before sending the person to Settings.
            if dependencies.requestScreen() { refresh(); return }
            openSettings(.screenRecording)
            return
        }
        isCheckingScreen = true
        dependencies.rememberScreenRequest()
        _ = dependencies.requestScreen()
        refresh()
        isCheckingScreen = false
    }

    func requestSystemAudio() async {
        guard !isBusy else { return }
        refresh()
        guard !systemAudioGranted else { return }
        recoveryMessage = nil
        if systemAudioNeedsSettings {
            openSettings(.systemAudio)
            return
        }
        isCheckingSystemAudio = true
        defer { isCheckingSystemAudio = false }
        await dependencies.requestSystemAudio()
        refresh()
    }

    private func openSettings(_ permission: Permission) {
        guard dependencies.openSettings(permission) else {
            recoveryMessage = "Open System Settings → Privacy & Security → \(permission == .microphone ? "Microphone" : "Screen & System Audio Recording"), then enable Meeting Flow."
            return
        }
        if permission == .screenRecording { waitingForScreenSettings = true }
    }

    func restart() async {
        guard !isBusy else { return }
        isRestarting = true
        defer { isRestarting = false }
        do { try await dependencies.restart() }
        catch { recoveryMessage = "Couldn’t restart automatically. Quit Meeting Flow, then open it again. Your setup choices are saved." }
    }
}
