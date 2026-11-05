import SwiftUI

// MARK: - Shared pill chrome
//
// Settings mixed three different control shapes on one page: capsules (the
// profile picker, "Parse & Autofill"), `.bordered` squircles (the add/delete
// profile buttons, "Upload Resume") and AppKit's square popup buttons with blue
// chevrons (every `.pickerStyle(.menu)`). Rows read as a stack of unrelated
// widgets rather than one form.
//
// These two types are the single definition of the pill, so a control cannot
// drift from it by being written a slightly different way.

/// Fill and stroke for every pill control, in both appearances.
enum PillChrome {
    static func fill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .white.opacity(0.12) : .black.opacity(0.07)
    }

    static func stroke(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .white.opacity(0.14) : .black.opacity(0.12)
    }

    // Tuned to land on ~28pt, AppKit's regular control height — the same size
    // the popup buttons these replaced used to be. 12/7 at 13pt read as cramped
    // once every control on the page became a pill; 14/9 at 14pt overshot and
    // read as oversized. This sits where a standard macOS control sits.
    static let horizontalPadding: CGFloat = 12
    static let verticalPadding: CGFloat = 6
    static let labelFont: Font = .system(size: 13)
    static let buttonFont: Font = .system(size: 13, weight: .medium)
}

/// Pill replacement for `.buttonStyle(.bordered)`.
///
/// `.bordered` draws a small-radius rounded rectangle that AppKit owns, so it
/// could not be reconciled with the capsules beside it.
struct PillButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    /// Tint for a destructive action; `nil` keeps the neutral chrome.
    var role: ButtonRole?

    func makeBody(configuration: Configuration) -> some View {
        let destructive = role == .destructive
        return configuration.label
            .font(PillChrome.buttonFont)
            .foregroundStyle(destructive ? Color.statusDanger : Color.primary)
            .padding(.horizontal, PillChrome.horizontalPadding)
            .padding(.vertical, PillChrome.verticalPadding)
            .background(PillChrome.fill(colorScheme), in: Capsule())
            .overlay {
                Capsule().stroke(PillChrome.stroke(colorScheme), lineWidth: 0.8)
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1.0) : 0.45)
            // Heard-the-click feedback, like the prominent pill. Critically
            // damped, so release does not wobble.
            .scaleEffect(isEnabled && configuration.isPressed ? 0.97 : 1.0)
            .animation(reduceMotion ? nil : OverlayMotion.press, value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

/// Pill for the one primary action in a view.
///
/// Replaces `.buttonStyle(.borderedProminent).tint(.brandOrange)`, which hands
/// the fill to AppKit: it blends the tint with its own material, so the same
/// `brandOrange` came out visibly duller than a capsule filled with that colour
/// directly. Two "primary orange" buttons in the app did not match each other.
///
/// Same surface as the Start Meeting and Sign In buttons: light from above, a
/// touch of depth below, and an inset hairline. Disabled, it drops the orange
/// for the neutral pill chrome — the old 45%-opacity orange composited into a
/// muddy brown that read as a rendering bug rather than "not available yet".
struct PillProminentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PillProminentBody(configuration: configuration)
    }
}

/// The body lives in its own view because a `ButtonStyle` cannot hold `@State`,
/// and hover needs it: the button brightens under the pointer and dims a little
/// when pressed, so it answers to the cursor like the Start Meeting button does.
private struct PillProminentBody: View {
    let configuration: ButtonStyleConfiguration

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .font(PillChrome.buttonFont)
            .foregroundStyle(isEnabled ? Color.white : Color.primary.opacity(0.4))
            .padding(.horizontal, PillChrome.horizontalPadding)
            .padding(.vertical, PillChrome.verticalPadding)
            .background {
                if isEnabled {
                    ZStack {
                        Capsule().fill(Color.brandOrange)
                        Capsule().fill(
                            LinearGradient(
                                colors: [Color.white.opacity(isHovered ? 0.24 : 0.16), .clear, Color.black.opacity(0.10)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }
                } else {
                    Capsule().fill(PillChrome.fill(colorScheme))
                }
            }
            .overlay {
                Capsule().strokeBorder(
                    isEnabled
                        ? AnyShapeStyle(LinearGradient(
                            colors: [Color.white.opacity(isHovered ? 0.55 : 0.42), Color.white.opacity(0.06), Color.black.opacity(0.18)],
                            startPoint: .top,
                            endPoint: .bottom
                        ))
                        : AnyShapeStyle(PillChrome.stroke(colorScheme)),
                    lineWidth: isEnabled ? 1 : 0.8
                )
            }
            // A soft, short shadow lifts the enabled button off the card.
            .shadow(color: Color.brandOrange.opacity(isEnabled ? (isHovered ? 0.34 : 0.20) : 0),
                    radius: isHovered ? 6 : 3, y: isHovered ? 3 : 2)
            .opacity(isEnabled && configuration.isPressed ? 0.82 : 1.0)
            .scaleEffect(isEnabled && configuration.isPressed ? 0.98 : 1.0)
            .contentShape(Capsule())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }
}

extension ButtonStyle where Self == PillProminentButtonStyle {
    /// The single primary action in a view. Use at most one per screen.
    static var pillProminent: PillProminentButtonStyle { PillProminentButtonStyle() }
}

extension ButtonStyle where Self == PillButtonStyle {
    /// Neutral pill button.
    static var pill: PillButtonStyle { PillButtonStyle() }

    /// Pill button tinted for a destructive action.
    static var pillDestructive: PillButtonStyle { PillButtonStyle(role: .destructive) }
}

/// Pill replacement for `Picker(...).pickerStyle(.menu)`.
///
/// Built on `Menu` rather than `Picker` so the chrome is ours: a menu-style
/// `Picker` on macOS is an `NSPopUpButton`, whose square frame and blue chevron
/// cannot be restyled. `Menu` keeps the real dropdown behaviour — keyboard,
/// VoiceOver, menu placement — and lets the label be a capsule.
///
/// The selected row is marked with a checkmark, which `Picker` gave for free and
/// a hand-built menu otherwise loses.
struct PillPicker<Value: Hashable>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    let options: [Value]
    @Binding var selection: Value
    /// Display text for a value. Kept separate from the value so codes can be
    /// stored while names are shown.
    let title: (Value) -> String
    var width: CGFloat = 200
    var accessibilityName: String = ""
    /// Rows a `Picker` would have marked `.disabled` — plan-locked models, for
    /// instance. They stay listed so the user can see what exists.
    var isSelectable: (Value) -> Bool = { _ in true }

    var body: some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button {
                    selection = option
                } label: {
                    if option == selection {
                        Label(title(option), systemImage: "checkmark")
                    } else {
                        Text(title(option))
                    }
                }
                .disabled(!isSelectable(option))
            }
        } label: {
            pillLabel
        }
        .menuStyle(.button)
        // `.borderlessButton` draws its own background and puts its indicator on
        // the LEFT: it covered the capsule and left the control reading as a flat
        // grey bar half the height of the pills beside it. `.button` combined
        // with `.plain` contributes no chrome, so the label below is exactly what
        // gets drawn.
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(title(selection))
    }

    private var pillLabel: some View {
        HStack(spacing: 8) {
            Text(title(selection))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .font(PillChrome.labelFont)
        .padding(.horizontal, PillChrome.horizontalPadding)
        .padding(.vertical, PillChrome.verticalPadding)
        .frame(width: width, alignment: .leading)
        .background(PillChrome.fill(colorScheme), in: Capsule())
        .overlay(Capsule().fill(Color.primary.opacity(isHovered ? 0.05 : 0)))
        .overlay {
            Capsule().stroke(isHovered ? Color.primary.opacity(0.26) : PillChrome.stroke(colorScheme), lineWidth: 0.8)
        }
        .contentShape(Capsule())
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Text field chrome

/// Fill and border shared by every text field and text area.
///
/// Deliberately quiet. The field keeps its resting hairline and only the
/// surface changes: a faint top-lit sheen that brightens on hover and a little
/// more on focus, like a pane of glass catching light. No colour, no extra
/// stroke. Short ease-outs, dropped under Reduce Motion.
private struct FieldChrome<S: InsettableShape>: ViewModifier {
    let shape: S
    let isFocused: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var lift: Double { isFocused ? 0.06 : (isHovered ? 0.03 : 0) }

    func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    shape.fill(Color.primary.opacity(0.06 + lift))
                    shape.fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.05 + lift), .clear],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
                }
            )
            .overlay(
                shape.strokeBorder(Color.primary.opacity(isFocused ? 0.2 : 0.14), lineWidth: 1)
            )
            .contentShape(shape)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isFocused)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

extension View {
    /// Field surface with hover and focus states. Pass the field's own focus.
    func fieldChrome<S: InsettableShape>(_ shape: S, isFocused: Bool) -> some View {
        modifier(FieldChrome(shape: shape, isFocused: isFocused))
    }
}

// MARK: - Segmented pill

/// Capsule replacement for `.pickerStyle(.segmented)`, whose AppKit control is a
/// square-cornered bar that sat among capsules like a different app.
///
/// The selected segment is a capsule thumb that slides between options on a
/// critically damped spring, so a quick second click retargets from where the
/// thumb is instead of restarting. Built from real buttons, so keyboard and
/// VoiceOver see a row of selectable options.
struct PillSegmented<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    var accessibilityName: String = ""

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var thumb

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button {
                    selection = option
                } label: {
                    Text(title(option))
                        .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .padding(.horizontal, 12)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(colorScheme == .dark ? Color.white.opacity(0.16) : Color.white)
                                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                                    .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "thumb", in: thumb)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(PillChrome.fill(colorScheme).opacity(0.7), in: Capsule())
        .overlay(Capsule().stroke(PillChrome.stroke(colorScheme), lineWidth: 0.8))
        .animation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityName)
    }
}
