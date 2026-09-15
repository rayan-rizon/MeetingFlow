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
            .contentShape(Capsule())
    }
}

/// Pill for the one primary action in a view.
///
/// Replaces `.buttonStyle(.borderedProminent).tint(.brandOrange)`, which hands
/// the fill to AppKit: it blends the tint with its own material, so the same
/// `brandOrange` came out visibly duller than a capsule filled with that colour
/// directly. Two "primary orange" buttons in the app did not match each other.
struct PillProminentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(PillChrome.buttonFont)
            .foregroundStyle(.white)
            .padding(.horizontal, PillChrome.horizontalPadding)
            .padding(.vertical, PillChrome.verticalPadding)
            .background(Color.brandOrange, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1.0) : 0.45)
            .contentShape(Capsule())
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
        .overlay {
            Capsule().stroke(PillChrome.stroke(colorScheme), lineWidth: 0.8)
        }
        .contentShape(Capsule())
    }
}
