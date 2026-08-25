import SwiftUI

/// Uses the current macOS Liquid Glass API when it is available while retaining
/// an adaptive material surface on the app's macOS 14 deployment target.
struct MeetingFlowCapsuleGlass: ViewModifier {
    let isInteractive: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(
                isInteractive ? .regular.interactive() : .regular,
                in: Capsule()
            )
        } else {
            content
                .background {
                    Capsule().fill(Color(nsColor: .windowBackgroundColor).opacity(0.42))
                    Capsule().fill(.ultraThinMaterial)
                }
                .overlay {
                    Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
                }
        }
    }
}

/// Circular controls use the same native/fallback treatment as capsule actions.
/// Keeping this separate preserves the actual hit shape and avoids stretching a
/// circular control into an arbitrary rounded rectangle.
struct MeetingFlowCircleGlass: ViewModifier {
    let isInteractive: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(
                isInteractive ? .regular.interactive() : .regular,
                in: Circle()
            )
        } else {
            content
                .background {
                    Circle().fill(Color(nsColor: .windowBackgroundColor).opacity(0.42))
                    Circle().fill(.ultraThinMaterial)
                }
                .overlay {
                    Circle().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
                }
        }
    }
}

struct MeetingFlowOverlayGlass: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            content
        }
    }
}

extension View {
    func meetingFlowCapsuleGlass(isInteractive: Bool = true) -> some View {
        modifier(MeetingFlowCapsuleGlass(isInteractive: isInteractive))
    }

    func meetingFlowCircleGlass(isInteractive: Bool = true) -> some View {
        modifier(MeetingFlowCircleGlass(isInteractive: isInteractive))
    }

    func meetingFlowOverlayGlass(cornerRadius: CGFloat) -> some View {
        modifier(MeetingFlowOverlayGlass(cornerRadius: cornerRadius))
    }
}
