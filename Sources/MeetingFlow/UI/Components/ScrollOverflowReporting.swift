import SwiftUI

/// The two scrolling columns of the live overlay.
enum OverlayColumn: String {
    case transcript
    case response
}

/// Content height minus visible height for a column: positive when it
/// overflows, negative when the column has spare room.
struct OverlayColumnOverflow {
    let column: OverlayColumn
    let delta: CGFloat
}

extension Notification.Name {
    /// Posted with an `OverlayColumnOverflow`. The window controller sizes the
    /// panel to what the columns need, so the window follows the transcript and
    /// the answer instead of jumping to a fixed height.
    static let overlayColumnOverflowChanged = Notification.Name("overlayColumnOverflowChanged")
}

private struct ScrollContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ScrollOverflowReporter: ViewModifier {
    let column: OverlayColumn
    let isEnabled: Bool
    @State private var contentHeight: CGFloat = 0
    @State private var viewportHeight: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .background(GeometryReader { geometry in
                Color.clear
                    .onAppear { updateViewport(geometry.size.height) }
                    .onChange(of: geometry.size.height) { _, height in updateViewport(height) }
            })
            .onPreferenceChange(ScrollContentHeightKey.self) { height in
                contentHeight = height
                post()
            }
    }

    private func updateViewport(_ height: CGFloat) {
        viewportHeight = height
        post()
    }

    private func post() {
        guard isEnabled, viewportHeight > 0 else { return }
        NotificationCenter.default.post(
            name: .overlayColumnOverflowChanged,
            object: OverlayColumnOverflow(column: column, delta: contentHeight - viewportHeight)
        )
    }
}

extension View {
    /// Apply to the content inside a `ScrollView` whose overflow is reported.
    func measuresScrollContentHeight() -> some View {
        background(GeometryReader { geometry in
            Color.clear.preference(key: ScrollContentHeightKey.self, value: geometry.size.height)
        })
    }

    /// Apply to the `ScrollView` itself. A filtered view (search, pinned only)
    /// passes `isEnabled: false` so it never resizes the window.
    func reportsScrollOverflow(_ column: OverlayColumn, isEnabled: Bool = true) -> some View {
        modifier(ScrollOverflowReporter(column: column, isEnabled: isEnabled))
    }
}
