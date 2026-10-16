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
