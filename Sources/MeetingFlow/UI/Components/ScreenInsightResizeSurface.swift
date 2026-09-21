import AppKit
import SwiftUI

/// AppKit owns the cursor rectangle and pointer drag; SwiftUI still owns the
/// panel height. `onHover` alone cannot hold a resize cursor in an NSPanel —
/// AppKit resets it on the next cursor-rect pass, leaving the ordinary arrow.
struct ScreenInsightResizeSurface: NSViewRepresentable {
    var onDrag: (CGFloat) -> Void
    var onEnd: (CGFloat) -> Void
    var onHover: (Bool) -> Void

    func makeNSView(context: Context) -> ResizeView {
        let view = ResizeView()
        view.onDrag = onDrag
        view.onEnd = onEnd
        view.onHover = onHover
        return view
    }

    func updateNSView(_ view: ResizeView, context: Context) {
        view.onDrag = onDrag
        view.onEnd = onEnd
        view.onHover = onHover
    }

    final class ResizeView: NSView {
        var onDrag: ((CGFloat) -> Void)?
        var onEnd: ((CGFloat) -> Void)?
        var onHover: ((Bool) -> Void)?
        private var dragStartY: CGFloat?
        private var hoverTrackingArea: NSTrackingArea?

        override var isOpaque: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeUpDown)
        }

        override func updateTrackingAreas() {
            if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            hoverTrackingArea = area
            super.updateTrackingAreas()
        }

        override func mouseEntered(with event: NSEvent) {
            onHover?(true)
            NSCursor.resizeUpDown.set()
        }

        override func mouseExited(with event: NSEvent) {
            onHover?(false)
        }

        override func mouseDown(with event: NSEvent) {
            dragStartY = NSEvent.mouseLocation.y
        }

        override func mouseDragged(with event: NSEvent) {
            guard let dragStartY else { return }
            NSCursor.resizeUpDown.set()
            onDrag?(dragStartY - NSEvent.mouseLocation.y)
        }

        override func mouseUp(with event: NSEvent) {
            guard let dragStartY else { return }
            onEnd?(dragStartY - NSEvent.mouseLocation.y)
            self.dragStartY = nil
        }
    }
}
