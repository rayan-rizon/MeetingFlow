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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(
                .regular.tint(overlayTint),
                in: .rect(cornerRadius: cornerRadius)
            )
        } else {
            content
        }
    }

    /// A large floating panel samples far more of the desktop than a compact
    /// toolbar control. A subtle neutral tint keeps text and controls readable
    /// over both bright and mid-tone windows while preserving native refraction.
    private var overlayTint: Color {
        let isIncreasedContrast = colorSchemeContrast == .increased
        if colorScheme == .dark {
            return .black.opacity(isIncreasedContrast ? 0.46 : 0.32)
        }
        return .white.opacity(isIncreasedContrast ? 0.42 : 0.28)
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
