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


extension View {
    /// Drag the window from this view's empty space, through SwiftUI's own hit
    /// testing (so buttons and text keep their clicks). The AppKit lane above
    /// is never reached through the hosting view in the Refined layout.
    @ViewBuilder
    func movesWindowOnDragGesture() -> some View {
        if #available(macOS 15.0, *) {
            background { Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()) }
        } else {
            movesWindowOnDrag()
        }
    }
}

/// A small grip at the panel's bottom-right corner that resizes the window.
/// Quiet at rest, brighter under the pointer; honours the panel's min and max.
struct WindowResizeGrip: View {
    @State private var isHovered = false

    var body: some View {
        Canvas { context, size in
            var path = Path()
            for inset in [4.0, 8.0, 12.0] {
                path.move(to: CGPoint(x: size.width - 2, y: size.height - inset))
                path.addLine(to: CGPoint(x: size.width - inset, y: size.height - 2))
            }
            context.stroke(path, with: .color(.white.opacity(isHovered ? 0.6 : 0.32)),
                           style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
        }
        .frame(width: 18, height: 18)
        .overlay(ResizeGripHandle())
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .help("Drag to resize")
        .accessibilityLabel("Resize overlay")
    }
}

private struct ResizeGripHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> GripView { GripView() }
    func updateNSView(_ nsView: GripView, context: Context) {}

    final class GripView: NSView {
        private var startFrame = NSRect.zero
        private var startMouse = NSPoint.zero

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .crosshair)
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            startFrame = window.frame
            startMouse = NSEvent.mouseLocation
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window else { return }
            let mouse = NSEvent.mouseLocation
            let width = min(max(startFrame.width + (mouse.x - startMouse.x), window.minSize.width), window.maxSize.width)
            let height = min(max(startFrame.height - (mouse.y - startMouse.y), window.minSize.height), window.maxSize.height)
            // The top-left corner stays where it is.
            window.setFrame(NSRect(x: startFrame.minX, y: startFrame.maxY - height, width: width, height: height), display: true)
        }
    }
}
