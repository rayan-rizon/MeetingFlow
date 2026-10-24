import AppKit
import Sentry

extension NSAlert {
    /// `runModal()` that Sentry's app-hang tracker does not count as a hang.
    ///
    /// A modal alert runs a nested event loop on the main thread for as long as
    /// the person takes to read it, which the tracker cannot tell from a frozen
    /// app: waiting on an alert was reported as a 2-second "App Hanging" issue.
    @MainActor
    @discardableResult
    func runModalWithoutHangTracking() -> NSApplication.ModalResponse {
        SentrySDK.pauseAppHangTracking()
        defer { SentrySDK.resumeAppHangTracking() }
        return runModal()
    }
}
