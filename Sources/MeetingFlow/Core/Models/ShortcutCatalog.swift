import Carbon.HIToolbox
import Foundation

/// When a shortcut is registered with macOS. Anything outside "anytime" exists
/// only for part of the day, so it never takes a key from another app otherwise.
enum ShortcutScope: Int, CaseIterable, Identifiable, Sendable {
    case anytime
    case onScreen
    case meeting
    case answerWriting
    case capturePanel

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .anytime:       return "Anytime"
        case .onScreen:      return "While Meeting Flow is on screen"
        case .meeting:       return "During a meeting"
        case .answerWriting: return "While an answer is being written"
        case .capturePanel:  return "While the screen panel is open"
        }
    }

    var caption: String {
        switch self {
        case .anytime:       return "Work in or out of a meeting."
        case .onScreen:      return "Off while you have hidden Meeting Flow and no meeting runs, so apps like your editor and browser get these keys back."
        case .meeting:       return "On only while a meeting runs, so other apps keep these keys the rest of the day."
        case .answerWriting: return "On only for the seconds an answer is being written."
        case .capturePanel:  return "On only while the screen panel is open."
        }
    }
}

/// One key + modifiers pair, for spotting two shortcuts that would collide.
struct ShortcutChord: Hashable, Sendable {
    let keyCode: UInt32
    let modifiers: UInt32

    var overlapNote: String? {
        switch (keyCode, modifiers) {
        case (UInt32(kVK_Space), UInt32(optionKey)):
            return "Raycast or Alfred may use this to open their launcher."
        case (UInt32(kVK_ANSI_K), UInt32(cmdKey)):
            return "Some apps use this for search or inserting a link."
        case (UInt32(kVK_ANSI_J), UInt32(cmdKey)):
            return "Some browsers use this to open downloads."
        case (UInt32(kVK_ANSI_S), ShortcutBinding.optionCommandMask):
            return "Some editors use this to save all files."
        default:
            return nil
        }
    }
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
    var fixedHotKeyIDs: [UInt32] = []

    var label: String { keys.joined() }
    var isRebindable: Bool { hotKeyID != nil && !isCustom }
    /// Whether this action currently has keys to display.
    var hasKey: Bool { !chords.isEmpty }
    var overlapNote: String? { chords.lazy.compactMap(\.overlapNote).first }

    var registrations: [ShortcutRegistration] {
        let ids = hotKeyID.map { [$0] } ?? fixedHotKeyIDs
        return zip(ids, chords).map { ShortcutRegistration(id: $0, chord: $1, entryID: id) }
    }
}

/// The single list of shortcuts: registration, Settings, the ⌥⌘/ cheat sheet
/// and the collision tests all read it, so a shortcut cannot be listed and not
/// exist, or exist and not be listed. Ordered the way a meeting goes — what you
/// reach for first comes first.
enum ShortcutCatalog {
    private static let chord = ["⌥", "⌘"]
    private static let optionCommand = ShortcutBinding.optionCommandMask

    private static let optionOnly = UInt32(optionKey)
    static let defaultBindings: [String: ShortcutBinding] = [
        "capture":    ShortcutBinding(keyCode: MeetingShortcut.captureKeyCode, carbonModifiers: UInt32(cmdKey), keyLabel: "K"),
        "selectArea": ShortcutBinding(keyCode: MeetingShortcut.selectAreaKeyCode, carbonModifiers: optionOnly, keyLabel: "⇥"),
        "recapture":  .optionCommand(MeetingShortcut.recaptureKeyCode, "R"),
        "lastCapture": .optionCommand(MeetingShortcut.lastCaptureKeyCode, "V"),
        "clickThrough": .optionCommand(MeetingShortcut.clickThroughKeyCode, "P"),
        "cheatSheet": .optionCommand(MeetingShortcut.cheatSheetKeyCode, "/"),
        "toggleApp": .optionCommand(MeetingShortcut.toggleAppKeyCode, "O"),
        "toggle":     ShortcutBinding(keyCode: UInt32(kVK_Space), carbonModifiers: optionOnly, keyLabel: "Space"),
        "answerNow":  ShortcutBinding(keyCode: MeetingShortcut.answerNowKeyCode, carbonModifiers: optionOnly, keyLabel: "↩"),
        "note":       ShortcutBinding(keyCode: MeetingShortcut.noteKeyCode, carbonModifiers: UInt32(cmdKey), keyLabel: "J"),
        "copy":       .optionCommand(MeetingShortcut.copyAnswerKeyCode, "C"),
        "pause":      .optionCommand(MeetingShortcut.pauseKeyCode, "L"),
        "glance":     .optionCommand(MeetingShortcut.glanceKeyCode, "B"),
        // Esc on its own, like every other "stop": it is registered only while
        // an answer is being written, so it is never taken from other apps longer.
        "stopAnswer": ShortcutBinding(keyCode: MeetingShortcut.stopAnswerKeyCode, carbonModifiers: 0, keyLabel: "Esc"),
    ]

    static var all: [ShortcutEntry] { all(defaults: .standard) }

    static func all(defaults: UserDefaults) -> [ShortcutEntry] {
        func rebindable(_ id: String, _ scope: ShortcutScope, _ title: String, hotKeyID: UInt32) -> ShortcutEntry {
            let binding = ShortcutStore.binding(for: id, defaults: defaults)
            return ShortcutEntry(id: id, scope: scope, title: title, keys: binding?.keys ?? [],
                                 chords: binding.map { [$0.chord] } ?? [],
                                 hotKeyID: hotKeyID, defaultBinding: defaultBindings[id])
        }
        func fixed(_ id: String, _ scope: ShortcutScope, _ title: String, keys: [String], codes: [UInt32],
                   ids: [UInt32] = [], modifiers: UInt32 = optionCommand) -> ShortcutEntry {
            ShortcutEntry(id: id, scope: scope, title: title, keys: keys,
                          chords: codes.map { ShortcutChord(keyCode: $0, modifiers: modifiers) },
                          hotKeyID: nil, defaultBinding: nil, fixedHotKeyIDs: ids)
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
            rebindable("selectArea", .anytime, "Add an area to ask about", hotKeyID: 20),
            rebindable("cheatSheet", .anytime, "Show every shortcut", hotKeyID: 26),
            rebindable("toggleApp", .anytime, "Show or hide Meeting Flow", hotKeyID: 30),

            rebindable("capture", .onScreen, "Read the screen", hotKeyID: 7),
            rebindable("recapture", .onScreen, "Capture the last area again", hotKeyID: 21),
            rebindable("lastCapture", .onScreen, "Show or hide the last screen reading", hotKeyID: 32),
            rebindable("clickThrough", .onScreen, "Let clicks pass through the overlay", hotKeyID: 8),
            fixed("move", .onScreen, "Move the overlay", keys: chord + ["Arrows"], codes: MeetingShortcut.moveKeyCodes, ids: [3, 4, 5, 6]),

            rebindable("answerNow", .meeting, "Answer what was just said", hotKeyID: 19),
            fixed("refine", .meeting, "Refine the answer", keys: chord + ["1–5"], codes: MeetingShortcut.refineKeyCodes, ids: [11, 12, 13, 14, 15]),
            fixed("alternates", .meeting, "More responses, or generate alternates", keys: chord + ["6"],
                  codes: [MeetingShortcut.alternatesKeyCode], ids: [10]),
            rebindable("copy", .meeting, "Copy the answer", hotKeyID: 27),
            rebindable("note", .meeting, "Tell AI what to change, or ask it something", hotKeyID: 18),
            rebindable("pause", .meeting, "Pause or resume listening", hotKeyID: 28),
            rebindable("glance", .meeting, "Key points only (Glance mode)", hotKeyID: 29),
            // Two keys, not three: scrolling is what you do most while reading.
            // ⌥ + an arrow types nothing, and it is held only while the answer
            // is on screen in a meeting (or the screen panel is open).
            fixed("scroll", .meeting, "Scroll the answer, or the screen panel when it is open", keys: ["⌥", "↓ ↑"],
                  codes: [MeetingShortcut.scrollDownKeyCode, MeetingShortcut.scrollUpKeyCode],
                  ids: [22, 23], modifiers: MeetingShortcut.scrollModifiers),

            // ⌥← jumps a word in text fields, so like scrolling it is held
            // only while the answer is on screen in a meeting.
            fixed("browse", .meeting, "Earlier or newer answer", keys: ["⌥", "← →"],
                  codes: [MeetingShortcut.previousAnswerKeyCode, MeetingShortcut.nextAnswerKeyCode],
                  ids: [33, 34], modifiers: MeetingShortcut.scrollModifiers),

            rebindable("stopAnswer", .answerWriting, "Stop the answer", hotKeyID: 31),

            fixed("panelTab", .capturePanel, "Switch tab and take the keyboard", keys: chord + ["T"],
                  codes: [MeetingShortcut.panelTabKeyCode], ids: [24]),
            // Plain keys inside the panel, once it has the keyboard. Listed so they can be
            // found; they hold no global key, so they cannot clash with anything.
            fixed("panelAsk", .capturePanel, "Run a suggested follow-up", keys: ["1–6"], codes: []),
            fixed("panelScroll", .capturePanel, "Scroll the panel", keys: ["J", "K"], codes: []),
            fixed("panelRun", .capturePanel, "Run the examples again", keys: ["E"], codes: []),
            fixed("panelRegenerate", .capturePanel, "Write a different solution", keys: ["R"], codes: []),
            fixed("panelType", .capturePanel, "Typing mode: big code, line by line", keys: ["L"], codes: []),
            fixed("panelCopy", .capturePanel, "Copy the code, or what to say", keys: ["C"], codes: []),
            fixed("panelHistory", .capturePanel, "Earlier or later reading", keys: ["←", "→"], codes: []),
            fixed("panelClose", .capturePanel, "Stop, or close the panel", keys: ["Esc"], codes: []),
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
