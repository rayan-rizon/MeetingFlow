import AppKit

/// Fits the outer window, including its title bar, into the usable desktop.
/// Content scrolls independently; Retina pixel density never changes text sizes.
enum DesktopWindowLayout {
    static let margin: CGFloat = 16
    static let settingsMinimum = NSSize(width: 920, height: 620)
    static let settingsMaximum = NSSize(width: 1100, height: 820)
    static let settingsPreferred = NSSize(width: 980, height: 740)

    static func clampedSettingsSize(_ size: NSSize) -> NSSize {
        NSSize(width: min(max(size.width, settingsMinimum.width), settingsMaximum.width),
               height: min(max(size.height, settingsMinimum.height), settingsMaximum.height))
    }

    static func fittedFrame(_ frame: NSRect, within visibleFrame: NSRect) -> NSRect {
        let inset = min(margin, max(0, min(visibleFrame.width, visibleFrame.height) / 4))
        let desktop = visibleFrame.insetBy(dx: inset, dy: inset)
        let size = NSSize(width: min(frame.width, desktop.width), height: min(frame.height, desktop.height))
        return NSRect(
            x: min(max(frame.minX, desktop.minX), desktop.maxX - size.width),
            y: min(max(frame.minY, desktop.minY), desktop.maxY - size.height),
            width: size.width, height: size.height
        )
    }

    @MainActor
    static func fit(_ window: NSWindow) {
        guard let screen = window.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let frame = fittedFrame(window.frame, within: screen.visibleFrame)
        if frame != window.frame { window.setFrame(frame, display: true) }
    }
}

/// A resizable window that can never be dragged below `minimumContentSize`.
///
/// `contentMinSize` alone is not enough for a SwiftUI-hosted window: the hosting
/// controller can rewrite it after layout. The minimum is therefore enforced in
/// the places AppKit consults while resizing — `minSize`/`contentMinSize` and
/// `windowWillResize` — exactly as `SettingsWindow` does.
@MainActor
class MinimumSizeWindow: NSWindow, NSWindowDelegate {
    var minimumContentSize = NSSize(width: 1, height: 1) {
        didSet { enforceMinimum() }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    private var minimumFrameSize: NSSize {
        frameRect(forContentRect: NSRect(origin: .zero, size: minimumContentSize)).size
    }

    override var minSize: NSSize {
        get {
            let required = minimumFrameSize
            return NSSize(width: max(super.minSize.width, required.width),
                          height: max(super.minSize.height, required.height))
        }
        set {
            let required = minimumFrameSize
            super.minSize = NSSize(width: max(newValue.width, required.width),
                                   height: max(newValue.height, required.height))
        }
    }

    override var contentMinSize: NSSize {
        get {
            NSSize(width: max(super.contentMinSize.width, minimumContentSize.width),
                   height: max(super.contentMinSize.height, minimumContentSize.height))
        }
        set {
            super.contentMinSize = NSSize(width: max(newValue.width, minimumContentSize.width),
                                          height: max(newValue.height, minimumContentSize.height))
        }
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let required = minimumFrameSize
        return NSSize(width: max(frameSize.width, required.width),
                      height: max(frameSize.height, required.height))
    }

    private var stealthObserver: NSObjectProtocol?

    /// Keeps the window out of screen shares while Stealth Mode is on. Sign-in
    /// and onboarding are windows of their own, so the overlay's protection
    /// never reached them: a shared screen showed the sign-in form (and it can
    /// reopen mid-meeting if the session expires). Follows the toggle live.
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

    /// Call once after creating the window.
    func install(minimumContentSize: NSSize) {
        delegate = self
        self.minimumContentSize = minimumContentSize
    }

    private func enforceMinimum() {
        contentMinSize = contentMinSize
        minSize = minSize
        let required = minimumFrameSize
        var frame = self.frame
        guard frame.width < required.width || frame.height < required.height else { return }
        let newSize = NSSize(width: max(frame.width, required.width), height: max(frame.height, required.height))
        frame.origin.y += frame.height - newSize.height
        frame.size = newSize
        setFrame(frame, display: true)
    }
}
