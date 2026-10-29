import AppKit
import Combine
import SwiftUI

/// Pages a SwiftUI `ScrollView` from a shortcut. `ScrollViewProxy` can only
/// jump to an id, and an answer is one long block of text, so this reaches the
/// `NSScrollView` behind it and moves by most of a page — keeping a few lines
/// of the last view on screen, so the eye does not lose its place.
private final class KeyboardScrollAnchorView: NSView {
    var reduceMotion = false

    func page(_ step: Int) {
        guard let scrollView = enclosingScrollView, let document = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let visible = clip.bounds.height
        let maxY = max(0, document.frame.height - visible)
        let delta = CGFloat(step) * visible * KeyboardScrollDriver.pageFraction
        // SwiftUI's document view is flipped (y grows downwards); handle both.
        let direction: CGFloat = document.isFlipped ? 1 : -1
        let target = min(max(0, clip.bounds.origin.y + delta * direction), maxY)
        guard abs(target - clip.bounds.origin.y) > 0.5 else { return }
        let origin = NSPoint(x: clip.bounds.origin.x, y: target)
        if reduceMotion {
            clip.setBoundsOrigin(origin)
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                clip.animator().setBoundsOrigin(origin)
            }
        }
        scrollView.reflectScrolledClipView(clip)
    }
}

private struct KeyboardScrollAnchor: NSViewRepresentable {
    let reduceMotion: Bool
    let requests: NotificationCenter.Publisher

    func makeNSView(context: Context) -> KeyboardScrollAnchorView {
        let view = KeyboardScrollAnchorView()
        context.coordinator.subscribe(view, to: requests)
        return view
    }

    func updateNSView(_ view: KeyboardScrollAnchorView, context: Context) {
        view.reduceMotion = reduceMotion
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        private var observation: AnyCancellable?

        func subscribe(_ view: KeyboardScrollAnchorView, to requests: NotificationCenter.Publisher) {
            observation = requests
                .receive(on: RunLoop.main)
                .sink { [weak view] note in view?.page(note.object as? Int ?? 0) }
        }
    }
}

enum KeyboardScrollDriver {
    /// How much of the visible height one press moves.
    static let pageFraction: CGFloat = 0.8
}

extension View {
    /// Apply to the content inside a `ScrollView`: each `name` notification
    /// (object: +1 down, -1 up) pages it.
    func scrollsFromKeyboard(on name: Notification.Name) -> some View {
        modifier(KeyboardScrollModifier(name: name))
    }
}

private struct KeyboardScrollModifier: ViewModifier {
    let name: Notification.Name
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.background(
            KeyboardScrollAnchor(reduceMotion: reduceMotion,
                                 requests: NotificationCenter.default.publisher(for: name))
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        )
    }
}
