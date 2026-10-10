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

/// How much of the desktop shows through the live panel.
///
/// The "Window Opacity" setting weighs the material, never the text: the words
/// on top are always fully opaque, so the glass can stay light. Legibility
/// comes from that and from the answer and transcript cards' own backing — a
/// heavy tint across the whole panel (tried at ~55%) just read as a dark slab.
/// The default (95%) sits at the panel's original tint; 100% is a little
/// firmer, and 50% is nearly clear glass.
enum OverlaySurface {
    static let defaultOpacity = 0.95

    static func tint(opacity: Double, colorScheme: ColorScheme, increasedContrast: Bool) -> Color {
        let weight = (min(max(opacity, 0.5), 1.0) - 0.5) / 0.5
        let boost = increasedContrast ? 0.14 : 0
        if colorScheme == .dark {
            return .black.opacity(0.08 + weight * 0.26 + boost)   // 0.95 → 0.31
        }
        return .white.opacity(0.06 + weight * 0.24 + boost)       // 0.95 → 0.28
    }
}

struct MeetingFlowOverlayGlass: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage("overlayOpacity") private var overlayOpacity = OverlaySurface.defaultOpacity

    func body(content: Content) -> some View {
        if reduceTransparency {
            // Reduce Transparency asks for a solid surface, not lighter glass.
            content.background(
                Color(nsColor: .windowBackgroundColor),
                in: .rect(cornerRadius: cornerRadius, style: .continuous)
            )
        } else if #available(macOS 26.0, *) {
            content.glassEffect(
                .regular.tint(OverlaySurface.tint(
                    opacity: overlayOpacity,
                    colorScheme: colorScheme,
                    increasedContrast: colorSchemeContrast == .increased
                )),
                in: .rect(cornerRadius: cornerRadius)
            )
        } else {
            content
        }
    }
}

/// A native Liquid Glass surface for grouped content such as settings and
/// pricing cards. The fallback remains appearance-aware on macOS 14 and 15.
struct MeetingFlowRoundedGlass: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color?

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            // A private container prevents neighboring cards in dense grids
            // from morphing into one another while preserving native glass.
            GlassEffectContainer(spacing: 0) {
                if let tint {
                    content.glassEffect(
                        .regular.tint(tint),
                        in: .rect(cornerRadius: cornerRadius)
                    )
                } else {
                    content.glassEffect(
                        .regular,
                        in: .rect(cornerRadius: cornerRadius)
                    )
                }
            }
        } else {
            content
                .background {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor).opacity(0.48))
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
                }
        }
    }
}

/// Uses the platform button treatment on macOS 27 while preserving native
/// bordered buttons on the app's older supported systems.
struct MeetingFlowGlassButtonStyle: ViewModifier {
    let prominent: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                content
                    .buttonStyle(.glassProminent)
                    .tint(.brandOrange)
            } else {
                content.buttonStyle(.bordered)
            }
        } else if prominent {
            content
                .buttonStyle(.borderedProminent)
                .tint(.brandOrange)
        } else {
            content.buttonStyle(.bordered)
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

    func meetingFlowRoundedGlass(cornerRadius: CGFloat, tint: Color? = nil) -> some View {
        modifier(MeetingFlowRoundedGlass(cornerRadius: cornerRadius, tint: tint))
    }

    func meetingFlowGlassButtonStyle(prominent: Bool = false) -> some View {
        modifier(MeetingFlowGlassButtonStyle(prominent: prominent))
    }
}
