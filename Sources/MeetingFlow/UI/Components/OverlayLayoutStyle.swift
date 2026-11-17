import SwiftUI

/// Which look the live overlay uses. `classic` is the layout shipped so far and
/// stays the default; `refined` keeps the same structure and shortcuts but gives
/// the screen one primary action and one mark on the answer:
///
/// - Answer is the only filled (ember) button, whenever there is something to answer.
/// - Send in the composer stays quiet, so two buttons never compete.
/// - The line to say first is underlined in ember (one mark, no boxes or tint).
///
/// Stored as a string so a future layout is one more case, and so the choice
/// survives an unknown value (it falls back to classic).
enum OverlayLayoutStyle: String, CaseIterable, Identifiable {
    case classic
    case refined

    static let defaultsKey = "overlayLayoutStyle"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: "Classic"
        case .refined: "Refined"
        }
    }

    var detail: String {
        switch self {
        case .classic: "Bar attached to the answer panel."
        case .refined: "Floating bar above a separate answer card."
        }
    }

    static func resolve(_ raw: String) -> OverlayLayoutStyle {
        OverlayLayoutStyle(rawValue: raw) ?? .classic
    }

    static var current: OverlayLayoutStyle {
        resolve(UserDefaults.standard.string(forKey: defaultsKey) ?? "")
    }
}

/// "Layout style": two cards, each a small drawing of what the overlay looks
/// like in that style, so the choice is seen, not read.
struct OverlayLayoutStylePicker: View {
    @AppStorage(OverlayLayoutStyle.defaultsKey) private var stored = OverlayLayoutStyle.classic.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Layout style")
                    .font(.system(size: 13, weight: .medium))
                Text("Applies at once, in a meeting too.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.settingsSecondary)
            }
            HStack(spacing: 12) {
                ForEach(OverlayLayoutStyle.allCases) { style in
                    LayoutStyleCard(style: style, isSelected: OverlayLayoutStyle.resolve(stored) == style) {
                        stored = style.rawValue
                    }
                }
            }
        }
    }
}

private struct LayoutStyleCard: View {
    let style: OverlayLayoutStyle
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                LayoutStyleSketch(style: style)
                    .frame(height: 62)
                HStack(spacing: 6) {
                    Text(style.title).font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 0)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.brandOrange)
                            .transition(.opacity)
                    }
                }
                Text(style.detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.settingsSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 12).fill(
                colorScheme == .dark
                    ? Color.primary.opacity(isHovered && !isSelected ? 0.08 : 0.05)
                    : Color.white.opacity(isHovered && !isSelected ? 0.95 : 0.8)))
            .shadow(color: .black.opacity(colorScheme == .dark ? 0 : 0.06), radius: 3, y: 1)
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(isSelected ? Color.brandOrange : Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.18), lineWidth: isSelected ? 1.5 : 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.overlayPress)
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isSelected)
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .accessibilityLabel(style.title)
        .accessibilityValue(isSelected ? "Selected" : "")
        .accessibilityHint(style.detail)
    }
}

/// A tiny drawing of the overlay in one style: Classic is one panel with the
/// bar as its top strip; Refined is a small floating pill above a separate
/// card. Drawn on a fixed dark tile (like the overlay over a wallpaper) so it reads the same in light and dark.
private struct LayoutStyleSketch: View {
    let style: OverlayLayoutStyle
    private var refined: Bool { style == .refined }
    private let ink = Color.white

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7)
                .fill(LinearGradient(colors: [Color(red: 0.20, green: 0.21, blue: 0.25), Color(red: 0.10, green: 0.10, blue: 0.13)],
                                     startPoint: .top, endPoint: .bottom))
            VStack(spacing: refined ? 5 : 0) {
                if refined {
                    // The bar: its own pill, narrower than the card.
                    barRow
                        .padding(.horizontal, 7)
                        .frame(width: 92, height: 14)
                        .background(Capsule().fill(ink.opacity(0.26)))
                    card
                } else {
                    // One surface: bar strip on top, answer under it.
                    VStack(spacing: 4) {
                        barRow.padding(.horizontal, 6).frame(height: 14)
                        answerLines
                    }
                    .padding(.bottom, 6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(ink.opacity(0.16)))
                }
            }
            .padding(7)
        }
        .accessibilityHidden(true)
    }

    private var barRow: some View {
        HStack(spacing: 3) {
            Capsule().fill(ink.opacity(0.45)).frame(width: 14, height: 5)
            Capsule().fill(ink.opacity(0.45)).frame(width: 12, height: 5)
            Spacer(minLength: 0)
            Circle().fill(Color.red.opacity(0.75)).frame(width: 5, height: 5)
        }
    }

    private var answerLines: some View {
        VStack(alignment: .leading, spacing: 3) {
            Capsule().fill(ink.opacity(0.8)).frame(width: 70, height: 3)
            Capsule().fill(ink.opacity(0.35)).frame(width: 96, height: 3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 7)
    }

    private var card: some View {
        VStack(spacing: 4) {
            answerLines.padding(.top, 7)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 6).fill(ink.opacity(0.16)))
    }
}
