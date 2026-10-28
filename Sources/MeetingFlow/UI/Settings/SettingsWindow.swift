import AppKit
import QuartzCore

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

    /// Brings the window forward by growing it out of where it was triggered —
    /// the menu bar icon — so it reads as opening from Meeting Flow instead of
    /// materialising from nothing (spatial consistency). It scales up on a
    /// critically damped spring (no overshoot: nothing was thrown). A very
    /// short fade only softens the edges while the window is still small, so
    /// it is the motion, not the fade, that does the work. Reduce Motion keeps
    /// a plain fade.
    ///
    /// Only the layer animates; its model value stays identity, so AppKit's
    /// layout and the live window never see a scaled frame, and an interrupted
    /// open (close right away, reopen) starts from the real window.
    ///
    /// `originOnScreen` is the point it grows out of (screen coordinates);
    /// without one it grows from its top centre.
    /// The window's corner radius: the open animation's background and the stealth rim follow it.
    static let cornerRadius: CGFloat = 16

    func presentAnimated(from originOnScreen: NSPoint? = nil) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        alphaValue = 0
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.18 : 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }

        // The frame view is not layer-backed by default; without a layer the
        // scale below has nothing to act on and only the fade would play.
        contentView?.superview?.wantsLayer = true
        guard !reduceMotion, let layer = contentView?.superview?.layer else { return }

        // The window's own background and shadow stay full size, so a scaled
        // window left a dark, empty silhouette of the finished window behind it.
        // Move the background onto the layer that scales and drop the shadow
        // for the length of the animation, so everything grows as one surface.
        let restoreBackground = backgroundColor
        let restoreShadow = hasShadow
        let restoreOpaque = isOpaque
        var surface = NSColor.windowBackgroundColor.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { surface = NSColor.windowBackgroundColor.cgColor }
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        layer.backgroundColor = surface
        layer.cornerRadius = Self.cornerRadius
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        let size = layer.bounds.size

        // The grow point, in layer coordinates, kept on the window's top edge
        // so the window unfolds downward from the icon.
        var x = size.width / 2
        if let originOnScreen {
            x = min(max(convertPoint(fromScreen: originOnScreen).x, 0), size.width)
        }
        let anchor = CGPoint(x: x, y: layer.isGeometryFlipped ? 0 : size.height)

        let scale: CGFloat = 0.9
        var start = CATransform3DMakeTranslation(anchor.x, anchor.y, 0)
        start = CATransform3DScale(start, scale, scale, 1)
        start = CATransform3DTranslate(start, -anchor.x, -anchor.y, 0)

        // Apple's critically damped spring (damping 1.0), response 0.45s.
        let response = 0.45
        let stiffness = pow(2 * Double.pi / response, 2)
        let spring = CASpringAnimation(keyPath: "transform")
        spring.mass = 1
        spring.stiffness = stiffness
        spring.damping = 2 * stiffness.squareRoot()
        spring.fromValue = NSValue(caTransform3D: start)
        spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        spring.duration = spring.settlingDuration
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak layer] in
            guard let self else { return }
            self.backgroundColor = restoreBackground
            self.isOpaque = restoreOpaque
            self.hasShadow = restoreShadow
            layer?.backgroundColor = nil
            layer?.cornerRadius = 0
            layer?.masksToBounds = false
        }
        layer.add(spring, forKey: "presentSpring")
        CATransaction.commit()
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

