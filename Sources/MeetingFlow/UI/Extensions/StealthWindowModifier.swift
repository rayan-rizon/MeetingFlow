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
}
