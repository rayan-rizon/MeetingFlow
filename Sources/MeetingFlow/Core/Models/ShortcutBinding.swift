import Carbon.HIToolbox
import Foundation

// MARK: - ShortcutBinding

/// A key plus modifiers, as `RegisterEventHotKey` wants them.
struct ShortcutBinding: Codable, Equatable, Hashable, Sendable {
    var keyCode: UInt32
    /// Carbon modifier mask (`cmdKey`, `optionKey`, …) — not `NSEvent.ModifierFlags`.
    var carbonModifiers: UInt32
    /// How the key reads on a key cap ("S", "↩", "F8"). Stored with the binding
    /// because the same key code is a different character on another layout.
    var keyLabel: String

    static let optionCommandMask = UInt32(optionKey | cmdKey)

    /// ⌥⌘ + a key, the default for everything the app registers.
    static func optionCommand(_ keyCode: UInt32, _ label: String) -> ShortcutBinding {
        ShortcutBinding(keyCode: keyCode, carbonModifiers: optionCommandMask, keyLabel: label)
    }

    /// Key caps in the order macOS writes them: ⌃ ⌥ ⇧ ⌘, then the key.
    var keys: [String] {
        var caps: [String] = []
        if carbonModifiers & UInt32(controlKey) != 0 { caps.append("⌃") }
        if carbonModifiers & UInt32(optionKey) != 0 { caps.append("⌥") }
        if carbonModifiers & UInt32(shiftKey) != 0 { caps.append("⇧") }
        if carbonModifiers & UInt32(cmdKey) != 0 { caps.append("⌘") }
        caps.append(keyLabel)
        return caps
    }

    var label: String { keys.joined() }

    var isFunctionKey: Bool { Self.functionKeyCodes.contains(keyCode) }

    /// Keys that write nothing on their own, so a modifier is not needed to
    /// keep them from being typed (but is still needed for the rest of the app).
    var isPrintable: Bool { !isFunctionKey && !Self.nonPrintableKeyCodes.contains(keyCode) }

    static let functionKeyCodes: Set<UInt32> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
    static let nonPrintableKeyCodes: Set<UInt32> = [36, 48, 49, 51, 53, 76, 117, 115, 119, 116, 121, 123, 124, 125, 126]

    /// The label for keys that have no character, or nil when the recorded
    /// character should be used.
    static func specialKeyLabel(for keyCode: UInt32) -> String? {
        switch keyCode {
        case 36, 76: return "↩"
        case 48: return "⇥"
        case 49: return "Space"
        case 51: return "⌫"
        case 53: return "Esc"
        case 117: return "⌦"
        case 115: return "Home"
        case 119: return "End"
        case 116: return "Page Up"
        case 121: return "Page Down"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        case 122: return "F1"
        case 120: return "F2"
        case 99: return "F3"
        case 118: return "F4"
        case 96: return "F5"
        case 97: return "F6"
        case 98: return "F7"
        case 100: return "F8"
        case 101: return "F9"
        case 109: return "F10"
        case 103: return "F11"
        case 111: return "F12"
        case 105: return "F13"
        case 107: return "F14"
        case 113: return "F15"
        case 106: return "F16"
        case 64: return "F17"
        case 79: return "F18"
        case 80: return "F19"
        case 90: return "F20"
        default: return nil
        }
    }
}

// MARK: - Validation

/// Why a combination was refused, in words for the person who pressed it.
enum ShortcutBindingError: Equatable, Sendable {
    case needsModifier
    case blocksTyping
    case reservedBySystem(String)
    case taken(by: String)

    var message: String {
        switch self {
        case .needsModifier:
            return "Hold ⌥, ⌘ or ⌃ with the key — on its own it would be typed into other apps."
        case .blocksTyping:
            return "Use ⌥⌘, ⌃⌥ or ⌃⌘ with a letter or number. A single modifier would stop you typing characters like ß or é in other apps."
        case .reservedBySystem(let name):
            return "macOS already uses \(name)."
        case .taken(let title):
            return "Already used for “\(title)”."
        }
    }
}

extension ShortcutBinding {
    /// Combinations macOS owns. Registering one would take it from the whole
    /// system, and a few of them (⌥⌘Esc) are how you recover from a hung app.
    private static let reserved: [(keyCode: UInt32, modifiers: UInt32, name: String)] = [
        (53, optionCommandMask, "⌥⌘Esc (Force Quit)"),
        (49, optionCommandMask, "⌥⌘Space (Finder search)"),
        (2, optionCommandMask, "⌥⌘D (hide the Dock)"),
        (4, optionCommandMask, "⌥⌘H (hide other apps)"),
        (46, optionCommandMask, "⌥⌘M (minimize all)"),
        (13, optionCommandMask, "⌥⌘W (close all windows)"),
        (49, UInt32(controlKey | cmdKey), "⌃⌘Space (emoji picker)"),
        (12, UInt32(controlKey | cmdKey), "⌃⌘Q (lock screen)"),
        (49, UInt32(cmdKey), "⌘Space (Spotlight)"),
        (48, UInt32(cmdKey), "⌘Tab (app switcher)"),
    ]

    /// Rules a combination must meet to be safe to take from every other app.
    /// Conflicts with the app's own shortcuts are checked by `ShortcutStore`.
    func systemError() -> ShortcutBindingError? {
        if let hit = Self.reserved.first(where: { $0.keyCode == keyCode && $0.modifiers == carbonModifiers }) {
            return .reservedBySystem(hit.name)
        }
        // Function keys are not typed and are safe on their own.
        if isFunctionKey { return nil }
        let held = carbonModifiers & UInt32(controlKey | optionKey | cmdKey)
        if held == 0 { return .needsModifier }
        if isPrintable {
            let control = UInt32(controlKey), option = UInt32(optionKey), command = UInt32(cmdKey)
            let hasPair = (held & (option | command)) == (option | command)
                || (held & (control | option)) == (control | option)
                || (held & (control | command)) == (control | command)
            return hasPair ? nil : .blocksTyping
        }
        // Return, Space, Tab, arrows…: ⌘ alone is every app's own shortcut
        // (⌘↩ sends a chat message), and ⌃ alone is Spaces or the input menu.
        if held == UInt32(cmdKey) || held == UInt32(controlKey) { return .blocksTyping }
        return nil
    }
}

// MARK: - ShortcutStore

extension Notification.Name {
    /// A shortcut was rebound or reset; registrations and labels refresh.
    static let shortcutBindingsChanged = Notification.Name("shortcutBindingsChanged")
}

/// The user's chosen keys for the shortcuts they may rebind. Anything not
/// overridden stays at its default, so an untouched install is unchanged.
enum ShortcutStore {
    static let defaultsKey = "shortcutBindings.v1"

    static func override(for id: String, defaults: UserDefaults = .standard) -> ShortcutBinding? {
        stored(defaults)[id]
    }

    /// The key in force: the user's choice, else the default.
    static func binding(for id: String, defaults: UserDefaults = .standard) -> ShortcutBinding? {
        override(for: id, defaults: defaults) ?? ShortcutCatalog.defaultBinding(for: id)
    }

    static func isCustomized(_ id: String, defaults: UserDefaults = .standard) -> Bool {
        override(for: id, defaults: defaults) != nil
    }

    /// Binds `id`, or returns why it cannot be. Never writes on failure.
    @discardableResult
    static func set(_ binding: ShortcutBinding, for id: String, defaults: UserDefaults = .standard) -> ShortcutBindingError? {
        if let error = validate(binding, for: id, defaults: defaults) { return error }
        var all = stored(defaults)
        if binding == ShortcutCatalog.defaultBinding(for: id) {
            all[id] = nil
        } else {
            all[id] = binding
        }
        save(all, defaults)
        return nil
    }

    /// The master switch. Off, Meeting Flow registers no global key at all, so
    /// it can never take one from another app; the buttons and the menu bar
    /// still do everything.
    static let enabledKey = "shortcutsEnabled"

    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    static func setEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        guard isEnabled(defaults: defaults) != enabled else { return }
        defaults.set(enabled, forKey: enabledKey)
        NotificationCenter.default.post(name: .shortcutBindingsChanged, object: nil)
    }

    /// Show/hide used to be one of five presets (`ToggleHotkeyBinding`). It is a
    /// free key now, so a preset someone picked is carried over once, as their
    /// own key, instead of silently going back to ⌥Space.
    static func migrateLegacyToggle(defaults: UserDefaults = .standard) {
        guard let raw = defaults.string(forKey: ToggleHotkeyBinding.defaultsKey) else { return }
        defaults.removeObject(forKey: ToggleHotkeyBinding.defaultsKey)
        guard let legacy = ToggleHotkeyBinding(rawValue: raw), legacy != .optionSpace,
              override(for: "toggle", defaults: defaults) == nil else { return }
        var all = stored(defaults)
        all["toggle"] = ShortcutBinding(keyCode: legacy.keyCode, carbonModifiers: legacy.carbonModifiers,
                                        keyLabel: legacy.keyCaps.last ?? "")
        save(all, defaults)
    }

    static func reset(_ id: String, defaults: UserDefaults = .standard) {
        var all = stored(defaults)
        guard all.removeValue(forKey: id) != nil else { return }
        save(all, defaults)
    }

    /// Every built-in key back to its default. Your own shortcuts stay: they
    /// have no default to go back to.
    static func resetAll(defaults: UserDefaults = .standard) {
        guard !stored(defaults).isEmpty else { return }
        defaults.removeObject(forKey: defaultsKey)
        NotificationCenter.default.post(name: .shortcutBindingsChanged, object: nil)
    }

    static func validate(_ binding: ShortcutBinding, for id: String, defaults: UserDefaults = .standard) -> ShortcutBindingError? {
        // Putting a shortcut back on its own default is always allowed — it is
        // the way out of any muddle — unless something else took it since.
        if binding != ShortcutCatalog.defaultBinding(for: id), let error = binding.systemError() { return error }
        let chord = ShortcutChord(keyCode: binding.keyCode, modifiers: binding.carbonModifiers)
        for entry in ShortcutCatalog.all(defaults: defaults) where entry.id != id && entry.chords.contains(chord) {
            return .taken(by: entry.title)
        }
        return nil
    }

    private static func stored(_ defaults: UserDefaults) -> [String: ShortcutBinding] {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([String: ShortcutBinding].self, from: data) else { return [:] }
        return decoded
    }

    private static func save(_ all: [String: ShortcutBinding], _ defaults: UserDefaults) {
        if all.isEmpty {
            defaults.removeObject(forKey: defaultsKey)
        } else if let data = try? JSONEncoder().encode(all) {
            defaults.set(data, forKey: defaultsKey)
        }
        NotificationCenter.default.post(name: .shortcutBindingsChanged, object: nil)
    }
}
