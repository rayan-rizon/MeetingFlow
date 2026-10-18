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
}

private struct FollowsStealthMode: ViewModifier {
    @AppStorage("isStealthMode") private var isStealthMode = true

    func body(content: Content) -> some View {
        content.stealthModeWindow(isStealthMode: isStealthMode)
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
            Text(isEnabled ? "Screen-share protection on" : "Off — the overlay appears when you share your screen")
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
