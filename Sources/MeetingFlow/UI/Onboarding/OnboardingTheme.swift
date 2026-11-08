import AppKit
import SwiftUI

/// Setup's two palettes: Ember (dark) and Paper (light). They follow the system
/// appearance, so a Mac in light mode gets Paper and one in dark mode gets Ember.
///
/// Surfaces are neutral and separated by hairlines. Brand orange is a signal
/// (progress, selection, switches that are on, the answer rule, focus), never a
/// fill for large areas. The primary button is orange on Ember and ink on Paper.
enum OB {
    private static func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    private static func token(dark: NSColor, light: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    // NSColor forms exist so AppKit (the window background) can share the tokens.
    static let bgNS = token(dark: rgb(0x0A0A0B), light: rgb(0xFBFBFA))
    static let stageNS = token(dark: rgb(0x0F0F11), light: rgb(0xF0EFED))

    static let bg = Color(nsColor: bgNS)
    static let stage = Color(nsColor: stageNS)
    static let fg = Color(nsColor: token(dark: rgb(0xF2F2F3), light: rgb(0x111113)))
    static let muted = Color(nsColor: token(dark: rgb(0x8E8E96), light: rgb(0x6A6A71)))
    static let faint = Color(nsColor: token(dark: rgb(0x5D5D65), light: rgb(0x9C9CA2)))
    static let line = Color(nsColor: token(dark: NSColor.white.withAlphaComponent(0.07), light: NSColor.black.withAlphaComponent(0.08)))
    static let line2 = Color(nsColor: token(dark: NSColor.white.withAlphaComponent(0.13), light: NSColor.black.withAlphaComponent(0.15)))
    static let row = Color(nsColor: token(dark: NSColor.white.withAlphaComponent(0.03), light: NSColor.black.withAlphaComponent(0.025)))
    static let rowHi = Color(nsColor: token(dark: NSColor.white.withAlphaComponent(0.065), light: NSColor.black.withAlphaComponent(0.05)))
    static let card = Color(nsColor: token(dark: rgb(0x141416), light: rgb(0xFFFFFF)))
    static let accent = Color.brandOrange
    static let ok = Color(nsColor: token(dark: rgb(0x3DDC97), light: rgb(0x10B981)))
    static let primaryFill = Color(nsColor: token(dark: rgb(0xFF5500), light: rgb(0x111113)))
    static let primaryText = Color.white
    static let glow = Color(nsColor: token(dark: NSColor.white.withAlphaComponent(0.045), light: rgb(0xFF5500, alpha: 0.08)))

    // MARK: Motion

    /// `cubic-bezier(.23, 1, .32, 1)`: a strong ease-out. Entrances respond at once.
    static func ease(_ duration: Double = 0.28) -> Animation {
        .timingCurve(0.23, 1, 0.32, 1, duration: duration)
    }
    static let press: Animation = .timingCurve(0.23, 1, 0.32, 1, duration: 0.14)
}

// MARK: - Buttons

/// Every pressable control in setup shares one press response: it answers on
/// pointer-down with a small scale, then releases.
struct OBPressStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .animation(OB.press, value: configuration.isPressed)
    }
}

struct OBPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(isEnabled ? OB.primaryText : OB.faint)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isEnabled ? OB.primaryFill : OB.rowHi)
            )
            .opacity(configuration.isPressed ? 0.9 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(OB.press, value: configuration.isPressed)
            .animation(OB.ease(0.2), value: isEnabled)
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

struct OBOutlineButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(OB.fg)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(configuration.isPressed ? OB.rowHi : Color.clear)
            )
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(OB.line2, lineWidth: 1))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(OB.press, value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

// MARK: - Entrance

/// A staggered rise for the items on a screen: 8 pt and a fade, 45 ms apart.
/// Interaction is never blocked while it plays, and Reduce Motion skips it.
private struct RevealModifier: ViewModifier {
    let index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown || reduceMotion ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 8)
            .onAppear {
                guard !reduceMotion else { shown = true; return }
                withAnimation(OB.ease(0.32).delay(0.06 + Double(index) * 0.045)) { shown = true }
            }
    }
}

extension View {
    func obReveal(_ index: Int) -> some View { modifier(RevealModifier(index: index)) }
}

// MARK: - Step transitions

/// Opacity, a small slide and a touch of blur. The blur hides the moment where
/// the old and new screens overlap, so they read as one thing changing.
struct OBShift: ViewModifier {
    var dx: CGFloat = 0
    var scale: CGFloat = 1
    var blur: CGFloat = 0
    var opacity: Double = 1

    func body(content: Content) -> some View {
        content
            .opacity(opacity)
            .scaleEffect(scale)
            .offset(x: dx)
            .blur(radius: blur)
    }
}

extension AnyTransition {
    /// New content arrives from the direction of travel; old content leaves quickly.
    static func obStep(forward: Bool, reduceMotion: Bool) -> AnyTransition {
        if reduceMotion { return .opacity }
        let dx: CGFloat = forward ? 18 : -18
        return .asymmetric(
            insertion: .modifier(active: OBShift(dx: dx, blur: 4, opacity: 0), identity: OBShift()),
            removal: .modifier(active: OBShift(blur: 2, opacity: 0), identity: OBShift())
        )
    }

    /// The right pane eases in at 0.985 scale (never from nothing).
    static func obStage(reduceMotion: Bool) -> AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .modifier(active: OBShift(scale: 0.985, blur: 4, opacity: 0), identity: OBShift()),
            removal: .modifier(active: OBShift(blur: 2, opacity: 0), identity: OBShift())
        )
    }
}

// MARK: - Small pieces

/// The two-state switch used for permissions. It is a button: tapping it asks
/// for the permission, and it flips to on when macOS reports access.
struct OBSwitch: View {
    let isOn: Bool
    var isBusy = false
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? OB.accent : OB.line2)
                Circle()
                    .fill(Color.white)
                    .frame(width: 20, height: 20)
                    .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                    .padding(3)
            }
            .frame(width: 42, height: 26)
            .animation(OB.ease(0.26), value: isOn)
            .overlay {
                if isBusy {
                    ProgressView().controlSize(.small).tint(OB.fg).scaleEffect(0.7)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(OBPressStyle(scale: 0.94))
        .disabled(isOn)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

/// A 1 px divider in the palette's hairline colour.
struct OBHairline: View {
    var body: some View { Rectangle().fill(OB.line).frame(height: 1) }
}
