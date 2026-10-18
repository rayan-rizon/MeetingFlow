import AppKit

/// Custom window subclass to ensure activation in LSUIElement mode.
@MainActor
final class SettingsWindow: NSWindow, NSWindowDelegate {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    private var stealthObserver: NSObjectProtocol?

    /// Keeps Settings out of screen shares while Stealth Mode is on, like the
    /// overlay, the control bar and their popovers. Settings is a window of its
    /// own, so the overlay's protection never reached it: a shared screen showed
    /// the whole Settings window, résumé and account included.
    ///
    /// Follows the toggle live — it lives on a page inside this window, so the
    /// protection has to change the moment it is flipped, not on the next open.
    /// (`stealthModeWindow` is not reused here: it also forces `isOpaque = false`,
    /// which would let the title strip paint the desktop through again.)
    func followStealthMode() {
        applyStealthMode()
        stealthObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyStealthMode() }
        }
    }

    private func applyStealthMode() {
        let target: NSWindow.SharingType = UserDefaults.standard.bool(forKey: "isStealthMode") ? .none : .readOnly
        if sharingType != target { sharingType = target }
    }

    func windowWillClose(_ notification: Notification) {
        if let stealthObserver { NotificationCenter.default.removeObserver(stealthObserver) }
        stealthObserver = nil
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let content = contentRect(forFrameRect: NSRect(origin: .zero, size: frameSize)).size
        let clamped = DesktopWindowLayout.clampedSettingsSize(content)
        return frameRect(forContentRect: NSRect(origin: .zero, size: clamped)).size
    }

    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame: NSRect) -> NSRect {
        let size = frameRect(forContentRect: NSRect(origin: .zero, size: DesktopWindowLayout.settingsPreferred)).size
        let frame = NSRect(x: defaultFrame.midX - size.width / 2,
                           y: defaultFrame.midY - size.height / 2,
                           width: size.width, height: size.height)
        guard let screen = screen ?? NSScreen.main else { return frame }
        return DesktopWindowLayout.fittedFrame(frame, within: screen.visibleFrame)
    }

    // SwiftUI/AppKit layout can propose new native minimums after a tab
    // change. Enforce our content contract at the resize boundary too.
    override var minSize: NSSize {
        get {
            let required = frameRect(forContentRect: NSRect(origin: .zero, size: DesktopWindowLayout.settingsMinimum)).size
            return NSSize(width: max(super.minSize.width, required.width),
                          height: max(super.minSize.height, required.height))
        }
        set {
            let required = frameRect(forContentRect: NSRect(origin: .zero, size: DesktopWindowLayout.settingsMinimum)).size
            super.minSize = NSSize(width: max(newValue.width, required.width),
                                   height: max(newValue.height, required.height))
        }
    }
}

