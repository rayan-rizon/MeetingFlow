import AppKit
import Combine
import SwiftUI

// MARK: - State

/// Holding ⌥⌘ for a moment shows every button's key on the button itself, the
/// way macOS menus reveal alternates. Tooltips need the mouse, so someone who
/// works from the keyboard never saw them; this needs nothing but the keys.
///
/// The modifier state is read by polling, not an event monitor: a global key
/// monitor needs Accessibility permission, and reading the current flags does
/// not. Ten reads a second while the overlay is on screen costs nothing.
@MainActor
final class ShortcutHintState: ObservableObject {
    static let shared = ShortcutHintState()

    @Published private(set) var isShowing = false

    /// How long ⌥⌘ must be held: a chord pressed at normal speed never flashes hints.
    static let holdDelay: TimeInterval = 0.3
    private static let pollInterval: TimeInterval = 0.1

    private var timer: Timer?
    private var heldSince: Date?

    private init() {}

    /// Polls while `active`; off, the hints hide and nothing runs.
    func setActive(_ active: Bool) {
        guard active != (timer != nil) else { return }
        if active {
            let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { _ in
                MainActor.assumeIsolated { ShortcutHintState.shared.tick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else {
            timer?.invalidate()
            timer = nil
            heldSince = nil
            isShowing = false
        }
    }

    private func tick() {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let held = Self.isHintChord(flags)
        guard held else {
            heldSince = nil
            if isShowing { isShowing = false }
            return
        }
        let since = heldSince ?? Date()
        heldSince = since
        let show = Date().timeIntervalSince(since) >= Self.holdDelay
        if show != isShowing { isShowing = show }
    }

    /// Exactly ⌥⌘ — with ⇧ or ⌃ as well it is some other app's shortcut.
    nonisolated static func isHintChord(_ flags: CGEventFlags) -> Bool {
        let relevant: CGEventFlags = [.maskCommand, .maskAlternate, .maskShift, .maskControl]
        return flags.intersection(relevant) == [.maskCommand, .maskAlternate]
    }
}

// MARK: - On a button

private struct ShortcutHintModifier: ViewModifier {
    let id: String
    @ObservedObject private var registrations = ShortcutRegistrationCenter.shared
    @ObservedObject private var hints = ShortcutHintState.shared

    func body(content: Content) -> some View {
        content.overlay {
            if hints.isShowing, registrations.issues(for: id).isEmpty,
               let entry = registrations.entries.first(where: { $0.id == id }), entry.hasKey {
                ShortcutHintBadge(keys: entry.keys)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    .allowsHitTesting(false)
            }
        }
        .animation(OverlayMotion.swap(OverlayMotion.fast), value: hints.isShowing)
    }
}

/// The key, drawn over the button it presses. Opaque so it reads on glass.
private struct ShortcutHintBadge: View {
    let keys: [String]
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Text(keys.joined())
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.brandOrange))
            .overlay(Capsule().strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.25 : 0.45), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Shows a catalog shortcut's key over this view while ⌥⌘ is held.
    ///
    /// `inline` means the control already carries its key (a keycap, lit by
    /// `ShortcutHintState`), so nothing is drawn over it.
    @ViewBuilder
    func shortcutHint(_ id: String, inline: Bool = false) -> some View {
        if inline {
            self
        } else {
            modifier(ShortcutHintModifier(id: id))
        }
    }
}

// MARK: - Numbers on the answer actions

/// The number that runs an answer action with ⌥⌘, shown in place of its icon
/// while ⌥⌘ is held — the way a sidebar reveals ⌘1, ⌘2… when ⌘ is down. Solid
/// so it reads at a glance over a moving video; no animation, since it is
/// keyboard-driven and seen many times a day.
struct NumberBadge: View {
    let number: Int
    var size: CGFloat = 15
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Text("\(number)")
            .font(.system(size: size * 0.66, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(Color.white.opacity(0.92))
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(colorScheme == .dark ? Color(white: 0.10).opacity(0.92) : Color.black.opacity(0.78))
            )
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
            )
            .accessibilityHidden(true)
    }
}

private struct NumberedSlotModifier: ViewModifier {
    let number: Int?
    var size: CGFloat
    let alwaysVisible: Bool
    @AppStorage(ShortcutStore.enabledKey) private var enabled = true
    @ObservedObject private var hints = ShortcutHintState.shared
    @ObservedObject private var registrations = ShortcutRegistrationCenter.shared

    func body(content: Content) -> some View {
        let group = number == MeetingShortcut.alternatesNumber ? "alternates" : "refine"
        let shows = enabled && number != nil && (alwaysVisible || hints.isShowing)
            && registrations.issues(for: group).isEmpty
        // Drawn over the icon, never beside it: the chip keeps its width, so
        // nothing shifts when ⌥⌘ goes down or up.
        content
            .opacity(shows ? 0 : 1)
            .overlay {
                if shows, let number { NumberBadge(number: number, size: size) }
            }
            .transaction { $0.animation = nil }
    }
}

extension View {
    /// Shows the action's number in the icon slot.
    func numberedSlot(_ number: Int?, size: CGFloat = 15, alwaysVisible: Bool = false) -> some View {
        modifier(NumberedSlotModifier(number: number, size: size, alwaysVisible: alwaysVisible))
    }
}

// MARK: - Strip in the overlay

/// The keys for what the overlay can do right now, along its bottom edge while
/// ⌥⌘ is held. Read from the catalog, so it follows the user's own keys.
struct ShortcutHintStrip: View {
    let isMeeting: Bool
    let isWriting: Bool
    @ObservedObject private var registrations = ShortcutRegistrationCenter.shared
    @Environment(\.colorScheme) private var colorScheme

    /// Only what matters in the moment; everything else is one key away in the
    /// cheat sheet. The strip used to list up to eleven keys over the chips and
    /// the composer.
    private var ids: [String] {
        var ids: [String] = []
        if isWriting { ids.append("stopAnswer") }
        if isMeeting {
            ids += ["answerNow", "toggle", "capture", "note", "pause"]
        } else {
            ids += ["startStop", "capture"]
        }
        return ids + ["cheatSheet"]
    }

    private var entries: [ShortcutEntry] {
        ids.compactMap { id in
            guard registrations.issues(for: id).isEmpty else { return nil }
            return registrations.entries.first { $0.id == id && $0.hasKey }
        }
    }

    var body: some View {
        // Wraps instead of dropping keys. It replaces the composer row while
        // ⌥⌘ is held: an opaque bar over exactly that row, not text printed
        // over text.
        FlowLayout(spacing: 10) {
            ForEach(entries) { entry in
                HStack(spacing: 5) {
                    ShortcutKeys(keys: entry.keys, compact: true)
                    Text(Self.shortTitle(entry.id) ?? entry.title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.85))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(colorScheme == .dark ? Color(white: 0.07) : Color.white)
        )
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Keyboard shortcuts")
    }

    /// The strip has one line per key, so it uses the short words.
    static func shortTitle(_ id: String) -> String? {
        switch id {
        case "stopAnswer": return "Stop"
        case "answerNow":  return "Answer"
        case "scroll":     return "Scroll"
        case "browse":     return "Earlier answer"
        case "refine":     return "Refine"
        case "note":       return "Steer or ask"
        case "startStop":  return "Start meeting"
        case "capture":    return "Read screen"
        case "selectArea": return "Select area"
        case "toggle":     return "Show / hide"
        case "pause":      return "Pause"
        case "glance":     return "Key points"
        case "cheatSheet": return "All shortcuts"
        default:           return nil
        }
    }
}
