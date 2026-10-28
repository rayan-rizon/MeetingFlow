import SwiftUI
import AppKit

extension View {
    /// Lets a press-and-drag on this view's empty space move the overlay panel.
    /// The lane sits *behind* the content, so buttons and other controls keep
    /// their own clicks; only the gaps, dividers and static labels start a drag.
    func movesWindowOnDrag() -> some View {
        background(WindowDragLane())
    }
}

/// macOS 14-compatible, intentionally narrow window-drag bridge. macOS 15's
/// `WindowDragGesture` has the same role but is not available to this app's
/// macOS 14 deployment target.
struct WindowDragLane: NSViewRepresentable {
    func makeNSView(context: Context) -> DragLaneView {
        DragLaneView()
    }

    func updateNSView(_ nsView: DragLaneView, context: Context) {}

    final class DragLaneView: NSView {
        override var isOpaque: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            // A double-click is a gesture on the content above (the pill's
            // double-click-to-expand), not the start of another drag.
            if event.clickCount >= 2 {
                nextResponder?.mouseDown(with: event)
                return
            }
            window?.performDrag(with: event)
        }
    }
}
