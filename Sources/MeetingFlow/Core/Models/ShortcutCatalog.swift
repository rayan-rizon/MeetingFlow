import Carbon.HIToolbox
import Foundation

/// When a shortcut is registered with macOS. Anything outside "anytime" exists
/// only for part of the day, so it never takes a key from another app otherwise.
enum ShortcutScope: Int, CaseIterable, Identifiable, Sendable {
    case anytime
    case meeting
    case capturePanel

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .anytime:      return "Anytime"
        case .meeting:      return "During a meeting"
        case .capturePanel: return "While the screen panel is open"
        }
    }

    var caption: String {
        switch self {
        case .anytime:      return "Work in or out of a meeting."
        case .meeting:      return "On only while a meeting runs, so other apps keep these keys the rest of the day."
        case .capturePanel: return "On only while the screen panel is open."
        }
    }
}

/// One key + modifiers pair, for spotting two shortcuts that would collide.
struct ShortcutChord: Hashable, Sendable {
    let keyCode: UInt32
    let modifiers: UInt32
}

/// One shortcut as the user reads it.
struct ShortcutEntry: Identifiable, Equatable, Sendable {
    let id: String
    let scope: ShortcutScope
    let title: String
    /// Key caps in press order, e.g. `["⌥", "⌘", "G"]`.
    let keys: [String]
    /// Every combination this entry holds.
    let chords: [ShortcutChord]
    /// The key `RegisterEventHotKey` is given, and the id the handler switches
    /// on. Nil for entries that are a group of keys (refine, move…) or the
    /// separately-configured show/hide.
    let hotKeyID: UInt32?
    /// Set for entries the user can rebind; nil for fixed ones.
    let defaultBinding: ShortcutBinding?
    /// A shortcut the user made (see `CustomShortcut`): it can be renamed and
    /// deleted, and has no default key to go back to.
    var isCustom = false

    var label: String { keys.joined() }
    var isRebindable: Bool { defaultBinding != nil }
    /// Whether the user has put a key on it. Built-ins always have one.
    var hasKey: Bool { !chords.isEmpty }
    var binding: ShortcutBinding? { isRebindable ? ShortcutStore.binding(for: id) : nil }
}

/// The single list of shortcuts: registration, Settings, the ⌥⌘/ cheat sheet
/// and the collision tests all read it, so a shortcut cannot be listed and not
/// exist, or exist and not be listed. Ordered the way a meeting goes — what you
/// reach for first comes first.
enum ShortcutCatalog {
    private static let chord = ["⌥", "⌘"]
    private static let optionCommand = ShortcutBinding.optionCommandMask

    /// Where each rebindable shortcut starts. The two used most — answer now and
    /// add a screenshot — are one modifier and one key, on keys that type
    /// nothing (↩, ⇥), so they cannot take a character from another app. The
    /// rest are ⌥⌘ + a letter, where a single modifier would block typing é or @.
    private static let optionOnly = UInt32(optionKey)
    /// Where each rebindable shortcut starts.
    static let defaultBindings: [String: ShortcutBinding] = [
        "startStop":  .optionCommand(MeetingShortcut.startStopKeyCode, "G"),
        "capture":    .optionCommand(MeetingShortcut.captureKeyCode, "S"),
        "selectArea": ShortcutBinding(keyCode: MeetingShortcut.selectAreaKeyCode, carbonModifiers: optionOnly, keyLabel: "⇥"),
        "recapture":  .optionCommand(MeetingShortcut.recaptureKeyCode, "R"),
        "clickThrough": .optionCommand(MeetingShortcut.clickThroughKeyCode, "P"),
        "cheatSheet": .optionCommand(MeetingShortcut.cheatSheetKeyCode, "/"),
        "toggleApp": .optionCommand(MeetingShortcut.toggleAppKeyCode, "O"),
        "toggle":     ShortcutBinding(keyCode: UInt32(kVK_Space), carbonModifiers: optionOnly, keyLabel: "Space"),
        "answerNow":  ShortcutBinding(keyCode: MeetingShortcut.answerNowKeyCode, carbonModifiers: optionOnly, keyLabel: "↩"),
        "copy":       .optionCommand(MeetingShortcut.copyAnswerKeyCode, "C"),
        "note":       .optionCommand(MeetingShortcut.noteKeyCode, "N"),
        "pause":      .optionCommand(MeetingShortcut.pauseKeyCode, "L"),
        "glance":     .optionCommand(MeetingShortcut.glanceKeyCode, "B"),
    ]

    static var all: [ShortcutEntry] { all(defaults: .standard) }

    static func all(defaults: UserDefaults) -> [ShortcutEntry] {
        func rebindable(_ id: String, _ scope: ShortcutScope, _ title: String, hotKeyID: UInt32) -> ShortcutEntry {
            let def = defaultBindings[id]!
            let b = ShortcutStore.binding(for: id, defaults: defaults) ?? def
            return ShortcutEntry(id: id, scope: scope, title: title, keys: b.keys,
                                 chords: [ShortcutChord(keyCode: b.keyCode, modifiers: b.carbonModifiers)],
                                 hotKeyID: hotKeyID, defaultBinding: def)
        }
        func fixed(_ id: String, _ scope: ShortcutScope, _ title: String, keys: [String], codes: [UInt32]) -> ShortcutEntry {
            ShortcutEntry(id: id, scope: scope, title: title, keys: keys,
                          chords: codes.map { ShortcutChord(keyCode: $0, modifiers: optionCommand) },
                          hotKeyID: nil, defaultBinding: nil)
        }
        let custom: [ShortcutEntry] = CustomShortcutStore.all(defaults: defaults).enumerated().map { index, shortcut in
            ShortcutEntry(id: shortcut.id, scope: .meeting, title: shortcut.name,
                          keys: shortcut.binding?.keys ?? [],
                          chords: shortcut.binding.map { [ShortcutChord(keyCode: $0.keyCode, modifiers: $0.carbonModifiers)] } ?? [],
                          hotKeyID: CustomShortcutStore.hotKeyBase + UInt32(index),
                          defaultBinding: nil, isCustom: true)
        }

        let builtIn: [ShortcutEntry] = [
            rebindable("toggle", .anytime, "Show or hide the overlay", hotKeyID: 1),
            rebindable("startStop", .anytime, "Start a meeting · press twice to end it", hotKeyID: 25),
            rebindable("capture", .anytime, "Read the screen", hotKeyID: 7),
            rebindable("selectArea", .anytime, "Add an area to ask about", hotKeyID: 20),
            rebindable("recapture", .anytime, "Capture the last area again", hotKeyID: 21),
            rebindable("clickThrough", .anytime, "Let clicks pass through the overlay", hotKeyID: 8),
            fixed("move", .anytime, "Move the overlay", keys: chord + ["Arrows"], codes: MeetingShortcut.moveKeyCodes),
            rebindable("cheatSheet", .anytime, "Show every shortcut", hotKeyID: 26),
            rebindable("toggleApp", .anytime, "Show or hide Meeting Flow", hotKeyID: 30),

            rebindable("answerNow", .meeting, "Answer what was just said", hotKeyID: 19),
            fixed("refine", .meeting, "Refine the answer", keys: chord + ["1–5"], codes: MeetingShortcut.refineKeyCodes),
            rebindable("copy", .meeting, "Copy the answer", hotKeyID: 27),
            fixed("browse", .meeting, "Earlier or newer answer", keys: chord + ["[ ]"],
                  codes: [MeetingShortcut.olderAnswerKeyCode, MeetingShortcut.newerAnswerKeyCode]),
            rebindable("note", .meeting, "Tell AI what to change, or ask it something", hotKeyID: 18),
            rebindable("pause", .meeting, "Pause or resume listening", hotKeyID: 28),
            rebindable("glance", .meeting, "Key points only (Glance mode)", hotKeyID: 29),

            fixed("panelScroll", .capturePanel, "Scroll the result", keys: chord + ["J K"],
                  codes: [MeetingShortcut.panelScrollDownKeyCode, MeetingShortcut.panelScrollUpKeyCode]),
            fixed("panelTab", .capturePanel, "Switch tab and take the keyboard", keys: chord + ["T"],
                  codes: [MeetingShortcut.panelTabKeyCode]),
        ]
        // Custom shortcuts sit at the end of the meeting group.
        guard let lastMeeting = builtIn.lastIndex(where: { $0.scope == .meeting }) else { return builtIn + custom }
        var merged = builtIn
        merged.insert(contentsOf: custom, at: lastMeeting + 1)
        return merged
    }

    static func entries(in scope: ShortcutScope) -> [ShortcutEntry] {
        all.filter { $0.scope == scope }
    }

    /// The default for a rebindable shortcut, without consulting the user's choices.
    static func defaultBinding(for id: String) -> ShortcutBinding? { defaultBindings[id] }

    /// "⌥⌘G" for a catalog id, for tooltips and menus. Follows the user's keys.
    static func label(_ id: String) -> String {
        all.first { $0.id == id }?.label ?? ""
    }
}
