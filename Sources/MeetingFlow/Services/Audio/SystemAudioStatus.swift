import Foundation
#if canImport(AppKit)
import AppKit
import CoreGraphics
#endif

// MARK: - SystemAudioStatus

/// Observable truth about system-audio (speaker) capture.
///
/// Speaker capture is part of every meeting; there is no switch for it. The
/// UI renders this status so a failed start never reads as if audio were live.
@MainActor
public final class SystemAudioStatus: ObservableObject {

    public static let shared = SystemAudioStatus()

    public enum State: Equatable {
        /// No meeting is running, so there is nothing to capture yet.
        case idle
        /// A start attempt is in flight.
        case starting
        /// Capturing speaker audio right now.
        case active
        /// Screen / System Audio Recording permission is missing — the user must grant it.
        case permissionRequired
        /// Capture failed for some other reason.
        case failed(String)
        /// The stream is still alive but its output queue stopped delivering
        /// decoded audio. The app is rebuilding it in the background.
        case degraded(String)
    }

    @Published public private(set) var state: State = .idle

    /// Which of the two grants hearing the other speaker needs is still missing.
    /// macOS keeps them apart: Screen Recording, and System Audio Recording (the
    /// "System Audio Recording Only" list in System Settings). Having one says
    /// nothing about the other, so the banner and its button follow this.
    public enum SpeakerAccess: Equatable {
        case screenRecording
        case systemAudio
    }

    @Published public private(set) var missingAccess: SpeakerAccess?

    private let screenRecordingGranted: @MainActor () -> Bool
    private let systemAudioGranted: @MainActor () -> Bool

    init(screenRecordingGranted: @escaping @MainActor () -> Bool = { SystemAudioStatus.hasScreenRecordingPermission() },
         systemAudioGranted: @escaping @MainActor () -> Bool = { SystemAudioStatus.hasSystemAudioPermission() }) {
        self.screenRecordingGranted = screenRecordingGranted
        self.systemAudioGranted = systemAudioGranted
    }

    /// The first grant that is still off, Screen Recording before System Audio.
    func currentMissingAccess() -> SpeakerAccess? {
        if !screenRecordingGranted() { return .screenRecording }
        if !systemAudioGranted() { return .systemAudio }
        return nil
    }

    // MARK: - Presentation

    /// Short label for the status pill next to the toggle.
    public var shortLabel: String {
        switch state {
        case .idle:               return "Ready"
        case .starting:           return "Starting…"
        case .active:             return "Active"
        case .permissionRequired: return "Permission needed"
        case .failed:             return "Failed"
        case .degraded:           return "Reconnecting…"
        }
    }

    /// Longer explanation shown under the row when something needs attention.
    public var detailMessage: String? {
        switch state {
        case .idle, .starting, .active:
            return nil
        case .permissionRequired:
            return permissionMessage
        case .failed(let reason):
            return "Speaker capture could not start: \(reason)"
        case .degraded(let reason):
            return "Speaker audio paused: \(reason). Meeting Flow is trying to reconnect."
        }
    }

    /// What is missing and what to do about it, in the words of the grant that is off.
    public var permissionMessage: String {
        switch missingAccess {
        case .systemAudio:
            return "System Audio Recording is off, so Meeting Flow can’t hear the other speaker. Turn it on for Meeting Flow in System Settings, then start the meeting."
        case .screenRecording, nil:
            return "Screen Recording is off, so Meeting Flow can’t hear the other speaker. Allow it once in System Settings, then start the meeting."
        }
    }

    public var needsAttention: Bool {
        switch state {
        case .permissionRequired, .failed, .degraded: return true
        default: return false
        }
    }

    /// True only when audio is genuinely flowing.
    public var isActive: Bool { state == .active }

    // MARK: - Transitions

    public func setIdle()      { state = .idle; missingAccess = nil }
    public func setStarting()  { state = .starting }
    public func setActive()    { state = .active }
    public func setDegraded(_ reason: String = "No audio output received recently") {
        state = .degraded(reason)
    }

    public func setFailure(_ error: Error) {
        let missing = currentMissingAccess()
        if let appError = error as? AppError, case .audioPermissionDenied = appError {
            state = .permissionRequired
            missingAccess = missing
        } else if missing != nil {
            // ScreenCaptureKit surfaces a missing TCC grant through several
            // different error domains; the preflight is the reliable signal.
            state = .permissionRequired
            missingAccess = missing
        } else {
            state = .failed(error.localizedDescription)
        }
    }

    // MARK: - Permission

    /// Non-prompting check. Unlike `SCShareableContent`, this never triggers the
    /// system TCC dialog, so it is safe to call while rendering settings.
    public static func hasScreenRecordingPermission() -> Bool {
        #if canImport(AppKit)
        return CGPreflightScreenCaptureAccess()
        #else
        return false
        #endif
    }

    /// Non-prompting check for the System Audio Recording grant the speaker tap
    /// uses. An unresolvable answer counts as granted: capture then proceeds, as
    /// `SystemAudioTapPermission` documents, so a future OS change locks nobody out.
    public static func hasSystemAudioPermission() -> Bool {
        switch SystemAudioTapPermission.current() {
        case .granted, .unknown: return true
        case .denied, .notDetermined: return false
        }
    }

    /// Both grants hearing the other speaker needs.
    public static func hasSpeakerPermissions() -> Bool {
        hasScreenRecordingPermission() && hasSystemAudioPermission()
    }

    /// The grant that is still off right now.
    public static func missingSpeakerAccess() -> SpeakerAccess? {
        if !hasScreenRecordingPermission() { return .screenRecording }
        if !hasSystemAudioPermission() { return .systemAudio }
        return nil
    }

    /// What pressing "Grant Access" should do.
    enum AccessAction: Equatable {
        case alreadyGranted
        /// macOS shows its own prompt, and only once.
        case showSystemPrompt
        /// The prompt was shown before. macOS never shows it again, so a button
        /// that asked again did nothing; the user has to flip the switch in System Settings.
        case openSystemSettings

        static func choose(granted: Bool, promptShown: Bool) -> Self {
            if granted { return .alreadyGranted }
            return promptShown ? .openSystemSettings : .showSystemPrompt
        }
    }

    private static let promptShownKey = "screenRecordingPromptShown"

    /// The label for the grant button: it opens System Settings once the system
    /// prompt has been used up.
    public static var grantButtonTitle: String {
        switch missingSpeakerAccess() {
        case .systemAudio:
            return SystemAudioTapPermission.current() == .denied ? "Open Settings" : "Grant Access"
        case .screenRecording, nil:
            let action = AccessAction.choose(granted: hasScreenRecordingPermission(),
                                             promptShown: UserDefaults.standard.bool(forKey: promptShownKey))
            return action == .openSystemSettings ? "Open Settings" : "Grant Access"
        }
    }

    /// One press of "Grant Access": acts on whichever grant is actually missing,
    /// then settles the status so the banner never vanishes while something is
    /// still off. Returns `true` only when nothing is missing any more.
    @discardableResult
    public static func requestMissingSpeakerAccess() -> Bool {
        switch missingSpeakerAccess() {
        case nil:
            return true
        case .screenRecording:
            guard requestScreenRecordingPermission() else { return false }
            if hasSystemAudioPermission() { return true }
            // Screen Recording was already on: carry straight on to the other grant.
            requestSystemAudioPermission()
            return false
        case .systemAudio:
            requestSystemAudioPermission()
            return false
        }
    }

    /// Asks for System Audio Recording: macOS shows its own prompt the first
    /// time, and after a refusal only the switch in System Settings can change it.
    public static func requestSystemAudioPermission() {
        #if canImport(AppKit)
        guard SystemAudioTapPermission.current() != .denied else {
            openScreenRecordingSettings()
            return
        }
        UnifiedWindowController.shared.setInteractionEnabled(false)
        Task { @MainActor in
            _ = await SystemAudioTapPermission.requestIfNeeded()
            UnifiedWindowController.shared.setInteractionEnabled(true)
            let status = SystemAudioStatus.shared
            if hasSpeakerPermissions() {
                // Let the pipeline resume a meeting that is waiting on the grant.
                (NSApp.delegate as? AppDelegate)?.meetingPipeline.retrySpeakerCaptureIfPermissionGranted()
                if status.state == .permissionRequired { status.setIdle() }
            } else if status.state == .permissionRequired {
                status.setFailure(AppError.audioPermissionDenied)
            }
        }
        #endif
    }

    /// Gets the permission, the one way macOS allows: its prompt the first time,
    /// System Settings after that. Returns `true` if permission is already granted.
    @discardableResult
    public static func requestScreenRecordingPermission() -> Bool {
        #if canImport(AppKit)
        switch AccessAction.choose(granted: CGPreflightScreenCaptureAccess(),
                                   promptShown: UserDefaults.standard.bool(forKey: promptShownKey)) {
        case .alreadyGranted:
            return true
        case .openSystemSettings:
            // The "asked once" flag outlives a reset or an uninstall, while macOS
            // forgets the app. Asking again is a no-op when the answer is on
            // record, and shows the prompt (which lists the app) when it is not.
            if CGRequestScreenCaptureAccess() { return true }
            openScreenRecordingSettings()
            return false
        case .showSystemPrompt:
            UserDefaults.standard.set(true, forKey: promptShownKey)
        }
        // The app's panel floats above normal windows. Hide it while macOS owns
        // the permission decision so the system prompt is never obscured by the
        // meeting controls.
        UnifiedWindowController.shared.setInteractionEnabled(false)
        let granted = CGRequestScreenCaptureAccess()
        if granted {
            UnifiedWindowController.shared.setInteractionEnabled(true)
        } else {
            // If the user dismissed the prompt without leaving for System
            // Settings, restore the panel. Returning from System Settings is
            // handled by AppDelegate's activation observer.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                if NSApp.isActive {
                    UnifiedWindowController.shared.setInteractionEnabled(true)
                }
            }
        }
        return granted
        #else
        return false
        #endif
    }

    public static func openScreenRecordingSettings() {
        #if canImport(AppKit)
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else {
            return
        }
        UnifiedWindowController.shared.setInteractionEnabled(false)
        NSWorkspace.shared.open(url)
        #endif
    }
}
