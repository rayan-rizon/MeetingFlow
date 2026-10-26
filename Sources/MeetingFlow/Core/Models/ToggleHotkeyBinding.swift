import Carbon.HIToolbox
import Foundation

// MARK: - ToggleHotkeyBinding

/// The global shortcut that shows and hides the transcript overlay.
///
/// This exists because the shortcut needs to be changeable. macOS lets any
/// number of applications register the same global hotkey through Carbon, and
/// every one of them receives the keypress — so when ⌥Space is also claimed by
/// a launcher or an AI assistant, both fire and nothing reports a conflict.
/// There is no API that answers "is someone else already using this", so the
/// only dependable remedy is letting the user pick a different combination.
///
/// A fixed set rather than a free-form recorder: these are combinations that are
/// reachable one-handed, not reserved by macOS, and unlikely to collide with an
/// app's own menu shortcuts.
public enum ToggleHotkeyBinding: String, CaseIterable, Identifiable, Sendable {
    case optionSpace
    case controlOptionSpace
    case optionBackslash
    case optionGrave
    case controlOptionM

    public var id: String { rawValue }

    public static let defaultsKey = "toggleHotkeyBinding"

    /// The user's current choice, falling back to the historical default.
    public static var current: ToggleHotkeyBinding {
        guard let raw = UserDefaults.standard.string(forKey: defaultsKey),
              let binding = ToggleHotkeyBinding(rawValue: raw) else {
            return .optionSpace
        }
        return binding
    }

    /// Virtual key code, as understood by `RegisterEventHotKey`.
    public var keyCode: UInt32 {
        switch self {
        case .optionSpace, .controlOptionSpace: return UInt32(kVK_Space)
        case .optionBackslash:                  return UInt32(kVK_ANSI_Backslash)
        case .optionGrave:                      return UInt32(kVK_ANSI_Grave)
        case .controlOptionM:                   return UInt32(kVK_ANSI_M)
        }
    }

    /// Carbon modifier mask. Note these are Carbon constants (`optionKey`,
    /// `controlKey`), not `NSEvent.ModifierFlags` — the two are not interchangeable.
    public var carbonModifiers: UInt32 {
        switch self {
        case .optionSpace, .optionBackslash, .optionGrave:
            return UInt32(optionKey)
        case .controlOptionSpace, .controlOptionM:
            return UInt32(controlKey | optionKey)
        }
    }

    /// How the shortcut is written in the UI, using the standard glyphs.
    public var displayName: String {
        switch self {
        case .optionSpace:        return "⌥Space"
        case .controlOptionSpace: return "⌃⌥Space"
        case .optionBackslash:    return "⌥\\"
        case .optionGrave:        return "⌥`"
        case .controlOptionM:     return "⌃⌥M"
        }
    }

    /// The same shortcut as separate key caps, for the cheat sheet and Settings.
    public var keyCaps: [String] {
        switch self {
        case .optionSpace:        return ["⌥", "Space"]
        case .controlOptionSpace: return ["⌃", "⌥", "Space"]
        case .optionBackslash:    return ["⌥", "\\"]
        case .optionGrave:        return ["⌥", "`"]
        case .controlOptionM:     return ["⌃", "⌥", "M"]
        }
    }

    /// Shown next to the choice so the trade-off is visible before picking.
    public var note: String? {
        switch self {
        case .optionSpace:
            return "Default shortcut."
        case .controlOptionSpace:
            return "Less likely to conflict."
        case .optionBackslash, .optionGrave, .controlOptionM:
            return nil
        }
    }
}
