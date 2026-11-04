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

    private let screenRecordingGranted: @MainActor () -> Bool

    init(screenRecordingGranted: @escaping @MainActor () -> Bool = { SystemAudioStatus.hasScreenRecordingPermission() }) {
        self.screenRecordingGranted = screenRecordingGranted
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
            return "Meeting Flow needs Screen & System Audio Recording permission to hear the other speaker. Allow it once in System Settings, then start the meeting."
        case .failed(let reason):
            return "Speaker capture could not start: \(reason)"
        case .degraded(let reason):
            return "Speaker audio paused: \(reason). Meeting Flow is trying to reconnect."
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

    public func setIdle()      { state = .idle }
    public func setStarting()  { state = .starting }
    public func setActive()    { state = .active }
    public func setDegraded(_ reason: String = "No audio output received recently") {
        state = .degraded(reason)
    }

    public func setFailure(_ error: Error) {
        if let appError = error as? AppError, case .audioPermissionDenied = appError {
            state = .permissionRequired
        } else if !screenRecordingGranted() {
            // ScreenCaptureKit surfaces a missing TCC grant through several
            // different error domains; the preflight is the reliable signal.
            state = .permissionRequired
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
        let action = AccessAction.choose(granted: hasScreenRecordingPermission(),
                                         promptShown: UserDefaults.standard.bool(forKey: promptShownKey))
        return action == .openSystemSettings ? "Open Settings" : "Grant Access"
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
