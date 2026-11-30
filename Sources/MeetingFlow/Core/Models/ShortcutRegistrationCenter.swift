import Carbon.HIToolbox
import Combine
import Foundation

struct ShortcutRegistration: Hashable {
    let id: UInt32
    let chord: ShortcutChord
    let entryID: String
}

/// Owns the global registrations and reports failures against their Settings rows.
@MainActor
final class ShortcutRegistrationCenter: ObservableObject {
    static let shared = ShortcutRegistrationCenter()
    nonisolated static let signature: UInt32 = 0x4D464D53

    @Published private(set) var entries = ShortcutCatalog.all
    @Published private(set) var issues: [ShortcutRegistration: String] = [:]
    @Published private(set) var bannerDismissed = false
    @Published var pendingRebindEntryID: String?
    @Published private(set) var pendingScrollEntryID: String?
    @Published private(set) var conflictSignature = ""
    private var references: [ShortcutRegistration: EventHotKeyRef] = [:]

    private init() {}

    var conflictEntries: [ShortcutEntry] {
        guard ShortcutStore.isEnabled() else { return [] }
        return entries.filter { !issues(for: $0.id).isEmpty }
    }

    var primaryConflictEntry: ShortcutEntry? {
        let conflicted = conflictEntries
        return conflicted.first { $0.isRebindable || $0.isCustom } ?? conflicted.first
    }

    var isBannerVisible: Bool {
        ShortcutStore.isEnabled() && !issues.isEmpty && !bannerDismissed
    }

    var preflightDetail: String? {
        let conflicted = conflictEntries
        guard let first = primaryConflictEntry else { return nil }
        if conflicted.count == 1 {
            return "\(first.title) (\(first.label)) is in use by another app or macOS"
        }
        return "\(conflicted.count) shortcuts (including \(first.label)) are in use by another app or macOS"
    }

    var bannerTooltip: String? {
        let lines = conflictEntries.compactMap { entry -> String? in
            guard let reason = issues(for: entry.id).first else { return nil }
            return "• \(entry.title) (\(entry.label)): \(reason)"
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    func dismissBanner() {
        guard !issues.isEmpty else { return }
        bannerDismissed = true
    }

    func requestRebind(entryID: String? = nil) {
        let target = entryID ?? primaryConflictEntry?.id
        pendingRebindEntryID = target
        pendingScrollEntryID = target
        EventBus.shared.publish(.settingsOpenRequested(tab: "Appearance"))
    }

    func consumePendingRebindEntryID() -> String? {
        let id = pendingRebindEntryID
        pendingRebindEntryID = nil
        return id
    }

    func consumePendingScrollEntryID() -> String? {
        let id = pendingScrollEntryID
        pendingScrollEntryID = nil
        return id
    }

    func update(activeEntryIDs: Set<String>, checkInactive: Bool) {
        refreshCatalog()
        let all = entries.flatMap(\.registrations)
        let wanted = all.filter { activeEntryIDs.contains($0.entryID) }
        let systemKeys = Self.systemChords()
        release(unless: Set(wanted.filter { !systemKeys.contains($0.chord) }))

        // Keep the last result for scoped shortcuts that aren't currently active.
        let valid = Set(all)
        var failures = issues.filter { valid.contains($0.key) }
        for route in wanted where references[route] == nil {
            failures[route] = activate(route, systemKeys: systemKeys)
        }
        let inactive = checkInactive ? all.filter { !activeEntryIDs.contains($0.entryID) } : []
        for route in inactive {
            failures[route] = Self.probe(route.chord, systemKeys: systemKeys)
        }
        let nextSignature = failures.keys
            .sorted { ($0.entryID, $0.id) < ($1.entryID, $1.id) }
            .map { "\($0.entryID):\($0.id)" }
            .joined(separator: "|")
        if nextSignature.isEmpty || nextSignature != conflictSignature {
            bannerDismissed = false
        }
        conflictSignature = nextSignature
        if issues != failures { issues = failures }
    }

    func suspend(clearIssues: Bool) {
        release(unless: [])
        if clearIssues {
            if !issues.isEmpty { issues = [:] }
            conflictSignature = ""
            bannerDismissed = false
        }
        refreshCatalog()
    }

    func isRegistered(_ id: UInt32) -> Bool {
        references.keys.contains { $0.id == id }
    }

    func issues(for entryID: String) -> [String] {
        let routes = entries.first { $0.id == entryID }?.registrations ?? []
        return Array(Set(routes.compactMap { issues[$0] })).sorted()
    }

    /// The recorder releases Meeting Flow's registrations before calling this.
    static func probe(_ chord: ShortcutChord) -> String? {
        probe(chord, systemKeys: systemChords())
    }

    private func activate(_ route: ShortcutRegistration, systemKeys: Set<ShortcutChord>) -> String? {
        if let issue = Self.systemIssue(for: route.chord, in: systemKeys) { return issue }
        let (reference, failure) = Self.register(route.chord, id: route.id)
        references[route] = reference
        return failure
    }

    private func refreshCatalog() {
        let catalog = ShortcutCatalog.all
        if entries != catalog { entries = catalog }
    }

    private func release(unless wanted: Set<ShortcutRegistration>) {
        for route in Set(references.keys).subtracting(wanted) {
            if let ref = references.removeValue(forKey: route) { UnregisterEventHotKey(ref) }
        }
    }

    private static func probe(_ chord: ShortcutChord, systemKeys: Set<ShortcutChord>) -> String? {
        if let issue = systemIssue(for: chord, in: systemKeys) { return issue }
        let (ref, failure) = register(chord, id: .max)
        if let ref { UnregisterEventHotKey(ref) }
        return failure
    }

    private static func register(_ chord: ShortcutChord, id: UInt32) -> (EventHotKeyRef?, String?) {
        var ref: EventHotKeyRef?
        let key = EventHotKeyID(signature: signature, id: id)
        let status = RegisterEventHotKey(chord.keyCode, chord.modifiers, key, GetApplicationEventTarget(),
                                         UInt32(kEventHotKeyExclusive), &ref)
        if status == noErr, let ref { return (ref, nil) }
        if status == eventHotKeyExistsErr { return (nil, "Already registered by another app or macOS.") }
        return (nil, "macOS could not register this shortcut (\(status)).")
    }

    private static func systemIssue(for chord: ShortcutChord, in keys: Set<ShortcutChord>) -> String? {
        keys.contains(chord) ? "Already assigned in macOS Keyboard Shortcuts." : nil
    }

    private static func systemChords() -> Set<ShortcutChord> {
        var array: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&array) == noErr, let array else { return [] }
        let rows = array.takeRetainedValue() as NSArray
        let supported = UInt32(controlKey | optionKey | shiftKey | cmdKey)
        return Set(rows.compactMap { row in
            guard let values = row as? [String: NSNumber],
                  values["kHISymbolicHotKeyEnabled"]?.boolValue == true,
                  let code = values["kHISymbolicHotKeyCode"]?.uint32Value, code < 0xFFFF,
                  let modifiers = values["kHISymbolicHotKeyModifiers"]?.uint32Value,
                  modifiers & ~supported == 0 else { return nil }
            return ShortcutChord(keyCode: code, modifiers: modifiers)
        })
    }
}
