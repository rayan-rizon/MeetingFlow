import SwiftUI

// MARK: - Stealth Window Tracking

public struct StealthWindowIntrospector: NSViewRepresentable {
    public var isStealthMode: Bool
    
    public init(isStealthMode: Bool) {
        self.isStealthMode = isStealthMode
    }
    
    public func makeNSView(context: Context) -> StealthTrackingNSView {
        let view = StealthTrackingNSView()
        view.isStealthMode = isStealthMode
        return view
    }
    
    public func updateNSView(_ nsView: StealthTrackingNSView, context: Context) {
        nsView.isStealthMode = isStealthMode
        nsView.updateWindow()
    }
}

public class StealthTrackingNSView: NSView {
    public var isStealthMode: Bool = false
    
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateWindow()
    }
    
    public func updateWindow() {
        if let win = window {
            win.sharingType = isStealthMode ? .none : .readOnly
            
            // Popovers in SwiftUI might initially have `isOpaque = true` ignoring `.clear` backgrounds.
            // If stealth mode is making it look weird, this ensures standard behavior.
            win.isOpaque = false
        }
    }
}

public extension View {
    func stealthModeWindow(isStealthMode: Bool) -> some View {
        self.background(StealthWindowIntrospector(isStealthMode: isStealthMode))
    }

    /// For popovers and other separate windows the overlay opens: they live in
    /// windows of their own, so the overlay's stealth did not cover them and a
    /// shared screen showed quick settings while the overlay itself was hidden.
    func followsStealthMode() -> some View {
        modifier(FollowsStealthMode())
    }

    /// For a `.sheet`: hidden from capture like everything else, but its window
    /// is left alone. A sheet hangs off its parent window; `followsStealthMode`
    /// also raises the window to pop-up level, lets it join every Space and
    /// orders it front on every update, which is meant for the overlay's
    /// free-floating popovers. On a sheet that made the window jump (a flash at
    /// the screen's bottom-left) as it opened.
    func followsStealthModeAsSheet() -> some View {
        modifier(FollowsStealthModeAsSheet())
    }
}

private struct FollowsStealthModeAsSheet: ViewModifier {
    @AppStorage("isStealthMode") private var isStealthMode = true

    func body(content: Content) -> some View {
        content.stealthModeWindow(isStealthMode: isStealthMode)
    }
}

private struct FollowsStealthMode: ViewModifier {
    @AppStorage("isStealthMode") private var isStealthMode = true

    func body(content: Content) -> some View {
        content
            .stealthModeWindow(isStealthMode: isStealthMode)
            .background(OverlayPopoverRaiser())
    }
}

/// Lifts a popover's window above the overlay.
///
/// The overlay is a `.floating` panel that never activates the app, so the
/// window AppKit creates for a popover it opens kept an ordinary level and
/// opened *behind* the app the user was working in — the capture options
/// appeared to do nothing. Raising it to the pop-up menu level (and letting it
/// join every Space, like the overlay) keeps it in front.
private struct OverlayPopoverRaiser: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { RaisingView() }
    func updateNSView(_ nsView: NSView, context: Context) { (nsView as? RaisingView)?.raise() }

    private final class RaisingView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            raise()
        }

        func raise() {
            guard let window else { return }
            if window.level < .popUpMenu { window.level = .popUpMenu }
            window.collectionBehavior.insert([.canJoinAllSpaces, .fullScreenAuxiliary])
            window.orderFrontRegardless()
        }
    }
}

/// A live status signal reflecting the setting that drives `NSWindow.sharingType`
/// for Meeting Flow's floating surfaces.
public struct StealthProtectionIndicator: View {
    public let isEnabled: Bool

    public init(isEnabled: Bool) {
        self.isEnabled = isEnabled
    }

    public var body: some View {
        Label {
            Text(isEnabled ? "Screen-share protection on" : "Off — the overlay shows when you share your screen")
                .font(.system(size: 10.5, weight: .semibold))
        } icon: {
            Image(systemName: isEnabled ? "checkmark.shield.fill" : "shield.slash")
                .font(.system(size: 10, weight: .semibold))
        }
        // Off is a risk, so it reads as a warning rather than a neutral grey.
        .foregroundStyle(isEnabled ? Color.statusSuccess : Color.statusWarning)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(isEnabled ? Color.statusSuccess.opacity(0.10) : Color.statusWarning.opacity(0.12), in: Capsule())
        .accessibilityLabel(isEnabled ? "Screen-share protection is on" : "Screen-share protection is off")
        .accessibilityHint("Controls whether Meeting Flow requests exclusion from macOS window sharing")
    }
}
