import SwiftUI

// MARK: - Key caps

/// A shortcut as quiet, static key caps. `KeyCapView` pulses forever, which is
/// fine for one key on the onboarding screen and distracting in a list of
/// twenty.
struct ShortcutKeys: View {
    let keys: [String]
    var compact = false

    var body: some View {
        HStack(spacing: compact ? 3 : 4) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(.system(size: compact ? 10 : 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, key.count > 1 ? 7 : 6)
                    .frame(minWidth: compact ? 18 : 22, minHeight: compact ? 18 : 20)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.primary.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
                    )
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(keys.joined(separator: " "))
    }
}

// MARK: - Inline keycap

/// A shortcut shown inside the control it presses ("Start Meeting ⌥⌘G").
///
/// Quiet on purpose: the label stays the focal point and the cap reads as a
/// secondary fact, like the shortcut column of a macOS menu. It is a small
/// physical key (fill, hairline, a darker lower edge) so it is recognisable
/// at a glance, and it never animates: it is read hundreds of times a day.
struct Keycap: View {
    /// `hint` / `hintOnAccent` are the keycap while ⌥⌘ is held: the same cap, same
    /// size, lit in brand orange (white on an accent button) so the key reads at a
    /// glance without anything drawn over the label.
    /// `onBrightAccent` is for a light accent fill (the dark-mode info blue),
    /// where the cap needs dark ink instead of white.
    enum Tone { case neutral, onAccent, onBrightAccent, hint, hintOnAccent }

    let label: String
    var tone: Tone = .neutral

    init(_ label: String, tone: Tone = .neutral) {
        self.label = label
        self.tone = tone
    }

    @Environment(\.colorScheme) private var colorScheme

    private var ink: Color {
        switch tone {
        case .onAccent: return .white.opacity(0.92)
        case .onBrightAccent: return Color(red: 0.03, green: 0.15, blue: 0.26).opacity(0.82)
        case .neutral: return OverlayInk.keycap(colorScheme)
        case .hint: return .white
        case .hintOnAccent: return Color.brandOrange
        }
    }

    private var fill: Color {
        switch tone {
        case .onAccent: return .white.opacity(0.18)
        case .onBrightAccent: return .black.opacity(0.09)
        case .neutral: return .primary.opacity(colorScheme == .dark ? 0.08 : 0.06)
        case .hint: return Color.brandOrange
        case .hintOnAccent: return .white
        }
    }

    private var edge: Color {
        switch tone {
        case .onAccent: return .white.opacity(0.28)
        case .onBrightAccent: return .black.opacity(0.14)
        case .neutral: return .primary.opacity(0.14)
        case .hint, .hintOnAccent: return .white.opacity(0.45)
        }
    }

    var body: some View {
        Text(label)
            .font(.system(size: 9, weight: .semibold, design: .rounded))
            // Glyphs like ⌥⌘ crowd at 10pt; a hair of tracking keeps them apart.
            .tracking(0)
            .monospacedDigit()
            .foregroundStyle(ink)
            .lineLimit(1)
            .fixedSize()
            // Width matters: the live bar fits the 880pt panel with only a few
            // points to spare, and a wider cap overflows it and shifts the bar.
            .padding(.horizontal, 3)
            .padding(.top, 1.5)
            .padding(.bottom, 2)
            .background(
                Capsule()
                    .fill(fill)
            )
            .overlay(
                // A key's lower edge sits a touch darker, as if lit from above.
                Capsule()
                    .strokeBorder(
                        LinearGradient(colors: [edge.opacity(0.7), edge],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.75
                    )
            )
            .accessibilityHidden(true)
    }
}

/// An inline hint for the user's current global binding.
struct GlobalShortcutKeycap: View {
    enum Style {
        case compact, spaced

        func label(for entry: ShortcutEntry) -> String {
            switch self {
            case .compact:
                return entry.label
            case .spaced:
                return entry.keys.joined(separator: "\u{2002}")
            }
        }
    }

    let id: String
    var tone: Keycap.Tone = .neutral
    var style: Style = .compact

    @AppStorage(ShortcutStore.enabledKey) private var enabled = true
    @ObservedObject private var registrations = ShortcutRegistrationCenter.shared

    var body: some View {
        if enabled, registrations.issues(for: id).isEmpty,
           let entry = registrations.entries.first(where: { $0.id == id }), entry.hasKey {
            Keycap(style.label(for: entry), tone: tone)
        }
    }
}

// MARK: - Feedback toast

/// One-line confirmation for a shortcut that has no button to flash — a global
/// key press does nothing visible on its own, so "Answer copied" is the only
/// sign it worked. Shared state rather than a notification so it is correct
/// even if the overlay was not on screen when the key was pressed.
@MainActor
final class ShortcutFeedback: ObservableObject {
    static let shared = ShortcutFeedback()

    struct Message: Equatable, Identifiable {
        let id = UUID()
        let text: String
        let systemImage: String
    }

    @Published private(set) var message: Message?
    private var dismissTask: Task<Void, Never>?

    private init() {}

    func show(_ text: String, systemImage: String = "checkmark.circle.fill", duration: TimeInterval = 2.2) {
        let message = Message(text: text, systemImage: systemImage)
        self.message = message
        dismissTask?.cancel()
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, self?.message?.id == message.id else { return }
            self?.message = nil
        }
    }

    func dismiss() {
        dismissTask?.cancel()
        message = nil
    }
}

struct ShortcutToastView: View {
    let message: ShortcutFeedback.Message
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: message.systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.brandOrange)
            Text(message.text)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            Capsule().fill(colorScheme == .dark ? Color.black.opacity(0.78) : Color.white.opacity(0.92))
        )
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(message.text)
        .accessibilityAddTraits(.isStaticText)
    }
}

// MARK: - Cheat sheet

/// Whether the ⌥⌘/ cheat sheet is open. It is drawn inside the overlay rather
/// than in a window of its own, so it follows Stealth Mode with everything else
/// and can never show on a shared screen.
@MainActor
final class ShortcutCheatSheetState: ObservableObject {
    static let shared = ShortcutCheatSheetState()
    @Published var isPresented = false
    private init() {}
}

struct ShortcutCheatSheetView: View {
    @ObservedObject private var registrations = ShortcutRegistrationCenter.shared
    @Environment(\.colorScheme) private var colorScheme
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "command")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.brandOrange)
                Text("Shortcuts")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                Spacer()
                Text("Press")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                GlobalShortcutKeycap(id: "cheatSheet")
                Text("or click to close")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close shortcuts")
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)

            ScrollView {
                HStack(alignment: .top, spacing: 28) {
                    VStack(alignment: .leading, spacing: 16) {
                        group(.anytime)
                        group(.onScreen)
                        group(.capturePanel)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: 16) {
                        group(.meeting)
                        group(.answerWriting)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(colorScheme == .dark ? Color.black.opacity(0.9) : Color.white.opacity(0.95))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onClose)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Keyboard shortcuts")
    }

    private func group(_ scope: ShortcutScope) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(scope.title.uppercased())
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .tracking(0.6)
                .foregroundStyle(.secondary)
            ForEach(registrations.entries.filter { $0.scope == scope && $0.hasKey }) { entry in
                HStack(spacing: 10) {
                    Text(entry.title)
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    ShortcutKeys(keys: entry.keys, compact: true)
                }
            }
        }
    }
}
