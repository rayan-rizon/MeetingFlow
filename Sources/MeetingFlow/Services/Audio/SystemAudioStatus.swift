import Foundation
#if canImport(AppKit)
import AppKit
import CoreGraphics
#endif

// MARK: - SystemAudioStatus

/// Observable truth about system-audio (speaker) capture.
///
/// The `enableSystemAudio` default only records what the user *asked for*. It
/// stays on across a failed start so a transient error doesn't force the user to
/// re-toggle it. That made the settings switch read "on" while nothing was being
/// captured, so the UI now renders this status instead of inferring state from
/// the preference.
@MainActor
public final class SystemAudioStatus: ObservableObject {

    public static let shared = SystemAudioStatus()

    public enum State: Equatable {
        /// The user turned speaker capture off.
        case disabled
        /// Enabled, but no meeting is running so there is nothing to capture yet.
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
        case .disabled:           return "Off"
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
        case .disabled, .idle, .starting, .active:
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

    public func setDisabled()  { state = .disabled }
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

    /// Asks macOS to show its own Screen Recording prompt exactly once.
    /// Returns `true` if permission is already granted.
    @discardableResult
    public static func requestScreenRecordingPermission() -> Bool {
        #if canImport(AppKit)
        if CGPreflightScreenCaptureAccess() { return true }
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
