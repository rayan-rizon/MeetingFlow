import Carbon.HIToolbox
import Foundation

/// A whole set of keys, applied in one click from Settings › Shortcuts.
///
/// The default chords are ⌥⌘ + a letter: safe in every app, but three keys.
/// Function keys type nothing, so they are safe on their own — one key on a
/// desk keyboard, fn + the key on a laptop, and what a Stream Deck or a mouse
/// with extra buttons sends. A preset only moves the keys reached for during
/// a meeting; everything else keeps its default.
enum ShortcutPreset: String, CaseIterable, Identifiable, Sendable {
    case standard
    case functionKeys

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard:     return "Default"
        case .functionKeys: return "Function keys"
        }
    }

    var detail: String {
        switch self {
        case .standard:
            return "⌥⌘ with a letter. Works on every keyboard."
        case .functionKeys:
            return "F6 answer, F7 select area, F8 read screen, F9 ask, F10 pause. Press fn as well on a laptop."
        }
    }

    /// The keys this preset sets. Ids it does not list stay at their default.
    var bindings: [String: ShortcutBinding] {
        switch self {
        case .standard:
            return [:]
        case .functionKeys:
            return [
                "answerNow":  Self.function(kVK_F6),
                "selectArea": Self.function(kVK_F7),
                "capture":    Self.function(kVK_F8),
                "note":       Self.function(kVK_F9),
                "pause":      Self.function(kVK_F10),
            ]
        }
    }

    private static func function(_ code: Int) -> ShortcutBinding {
        let keyCode = UInt32(code)
        return ShortcutBinding(keyCode: keyCode, carbonModifiers: 0,
                               keyLabel: ShortcutBinding.specialKeyLabel(for: keyCode) ?? "F")
    }

    /// The preset the user's keys match, or nil when they have made their own.
    static func current(defaults: UserDefaults = .standard) -> ShortcutPreset? {
        let rebindable = ShortcutCatalog.all(defaults: defaults).filter { $0.isRebindable && !$0.isCustom }
        return allCases.first { preset in
            rebindable.allSatisfy { entry in
                let expected = preset.bindings[entry.id] ?? ShortcutCatalog.defaultBinding(for: entry.id)
                return ShortcutStore.binding(for: entry.id, defaults: defaults) == expected
            }
        }
    }

    /// Puts every built-in key back to its default, then sets this preset's
    /// keys. Returns the ids whose key could not be set — taken by one of the
    /// user's own shortcuts — which keep their default.
    @discardableResult
    func apply(defaults: UserDefaults = .standard) -> [String] {
        ShortcutStore.resetAll(defaults: defaults)
        return bindings.keys.sorted().filter { id in
            guard let binding = bindings[id] else { return false }
            return ShortcutStore.set(binding, for: id, defaults: defaults) != nil
        }
    }
}
