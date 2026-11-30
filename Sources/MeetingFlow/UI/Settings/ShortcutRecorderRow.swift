import AppKit
import Carbon.HIToolbox
import SwiftUI

// MARK: - Recording

/// Only one row records at a time: starting a second one cancels the first, so
/// two monitors never fight over the same key press.
@MainActor
enum ShortcutRecording {
    private static var cancelActive: (() -> Void)?

    static func begin(cancelling cancel: @escaping () -> Void) {
        cancelActive?()
        cancelActive = cancel
    }

    static func cancel() { cancelActive?() }

    static func end() { cancelActive = nil }
}

/// Press feedback for a key cap button, matching the rest of Settings: a small
/// dip on mouse-down, released without a wobble.
private struct KeycapButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(reduceMotion ? nil : OverlayMotion.press, value: configuration.isPressed)
    }
}

// MARK: - Row

/// One shortcut in Settings. Click its keys, press the ones you want. Esc
/// cancels, Delete puts the default back (or clears a shortcut you made).
/// Shortcuts you made can also be edited and deleted from their row.
struct ShortcutRecorderRow: View {
    let entryID: String
    /// Asks the parent to open the editor for a custom shortcut.
    var onEdit: ((String) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isRecording = false
    @State private var heldModifiers = ""
    @State private var error: String?
    @ObservedObject private var registrations = ShortcutRegistrationCenter.shared
    @State private var monitor: Any?
    @State private var isHovering = false

    private var entry: ShortcutEntry? { ShortcutCatalog.all.first { $0.id == entryID } }

    var body: some View {
        if let entry {
            let entryIssues = registrations.issues(for: entry.id)
            let hasConflict = !entryIssues.isEmpty && ShortcutStore.isEnabled()
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    ShortcutRowIcon(systemName: ShortcutRowIcon.symbol(for: entry))

                    titleBlock(entry)

                    Spacer(minLength: 8)

                    if entry.isCustom {
                        customActions(entry)
                    } else if ShortcutStore.isCustomized(entry.id), !isRecording {
                        Button {
                            ShortcutStore.reset(entry.id)
                            error = nil
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color.settingsSecondary)
                                .frame(width: 22, height: 22)
                                .contentShape(Circle())
                        }
                        .buttonStyle(KeycapButtonStyle())
                        .help(entry.defaultBinding.map { "Back to \($0.label)" } ?? "Clear shortcut")
                        .accessibilityLabel(entry.defaultBinding.map { "Reset \(entry.title) to \($0.label)" }
                                            ?? "Clear shortcut for \(entry.title)")
                        .transition(.opacity)
                    }

                    if hasConflict, !isRecording {
                        inUseBadge(title: entry.title)
                    }

                    keys(entry)
                }

                if let error {
                    conflictNotice(error, confirmed: true)
                        .transition(.opacity)
                } else if !isRecording {
                    ForEach(entryIssues, id: \.self) { conflictNotice($0, confirmed: true) }
                    if entryIssues.isEmpty, ShortcutStore.isEnabled(), let note = entry.overlapNote {
                        conflictNotice(note, confirmed: false)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(hasConflict
                          ? Color.statusWarning.opacity(0.08)
                          : Color.primary.opacity(isHovering || isRecording ? 0.05 : 0))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isRecording ? Color.brandOrange.opacity(0.38)
                            : hasConflict ? Color.statusWarning.opacity(0.28)
                            : isHovering ? Color.primary.opacity(0.08)
                            : Color.clear,
                        lineWidth: 0.75
                    )
            )
            .onHover { isHovering = $0 }
            .animation(reduceMotion ? nil : OverlayMotion.hover, value: isHovering)
            .animation(reduceMotion ? nil : OverlayMotion.surface(OverlayMotion.quick), value: isRecording)
            .animation(reduceMotion ? nil : OverlayMotion.surface(OverlayMotion.quick), value: error)
            .onAppear { startPendingRebindIfTargeted(entry) }
            .onChange(of: registrations.pendingRebindEntryID) { _, _ in
                startPendingRebindIfTargeted(entry)
            }
            .onDisappear(perform: stopRecording)
        }
    }

    // MARK: Pieces

    private func inUseBadge(title: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9.5, weight: .semibold))
            Text("In use")
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
        }
        .foregroundStyle(Color.statusWarning)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(
            Capsule().fill(Color.statusWarning.opacity(0.16))
        )
        .overlay(
            Capsule().strokeBorder(Color.statusWarning.opacity(0.42), lineWidth: 0.75)
        )
        .accessibilityLabel("\(title) is in use by another app")
    }

    private func startPendingRebindIfTargeted(_ entry: ShortcutEntry) {
        guard registrations.pendingRebindEntryID == entry.id,
              entry.isRebindable || entry.isCustom,
              !isRecording else { return }
        _ = registrations.consumePendingRebindEntryID()
        DispatchQueue.main.async {
            if !isRecording { startRecording() }
        }
    }

    private func conflictNotice(_ message: String, confirmed: Bool) -> some View {
        Label(message, systemImage: confirmed ? "exclamationmark.triangle.fill" : "info.circle")
            .font(.system(size: 11))
            .foregroundStyle(confirmed ? Color.statusWarning : Color.settingsSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 34)
    }

    private func titleBlock(_ entry: ShortcutEntry) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(entry.title)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if entry.isCustom, let prompt = CustomShortcutStore.shortcut(id: entry.id)?.prompt {
                Text(prompt)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.settingsSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    @ViewBuilder
    private func keys(_ entry: ShortcutEntry) -> some View {
        if entry.isRebindable || entry.isCustom {
            Button(action: toggleRecording) {
                ZStack(alignment: .trailing) {
                    if isRecording {
                        recordingCap
                            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)))
                    } else if entry.hasKey {
                        ShortcutKeys(keys: entry.keys)
                            .transition(.opacity)
                    } else {
                        Text("Set key")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.settingsSecondary)
                            .padding(.horizontal, 9)
                            .frame(minHeight: 22)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.22),
                                                  style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            )
                            .transition(.opacity)
                    }
                }
            }
            .buttonStyle(KeycapButtonStyle())
            .help(isRecording ? "Esc cancels · Delete \(entry.defaultBinding.map { "restores \($0.label)" } ?? "clears the key")"
                              : "Click, then press the keys you want")
            .accessibilityLabel("\(entry.title) shortcut, \(entry.hasKey ? entry.label : "no key set")")
            .accessibilityHint("Click to record a new shortcut")
        } else {
            // Fixed: shared by a group of keys, so one cannot move on its own.
            ShortcutKeys(keys: entry.keys)
                .opacity(0.7)
                .help("These keys work as a set and can't be changed")
        }
    }

    /// What the cap says while listening: the modifiers held so far, so the
    /// press is seen to land before the last key arrives.
    private var recordingCap: some View {
        Text(heldModifiers.isEmpty ? "Press keys…" : heldModifiers + " …")
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(Color.brandOrange)
            .padding(.horizontal, 9)
            .frame(minHeight: 22)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.brandOrange.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.brandOrange, lineWidth: 1)
            )
    }

    private func customActions(_ entry: ShortcutEntry) -> some View {
        HStack(spacing: 2) {
            iconButton("pencil", help: "Edit", label: "Edit \(entry.title)") { onEdit?(entry.id) }
            iconButton("trash", help: "Delete", label: "Delete \(entry.title)") {
                stopRecording()
                CustomShortcutStore.delete(id: entry.id)
            }
        }
        .opacity(isHovering || isRecording ? 1 : 0.55)
    }

    private func iconButton(_ name: String, help: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.settingsSecondary)
                .frame(width: 24, height: 24)
                .contentShape(Circle())
        }
        .buttonStyle(KeycapButtonStyle())
        .help(help)
        .accessibilityLabel(label)
    }

    // MARK: Recording

    private func toggleRecording() {
        isRecording ? stopRecording() : startRecording()
    }

    private func startRecording() {
        error = nil
        heldModifiers = ""
        ShortcutRecording.begin(cancelling: stopRecording)
        isRecording = true
        UnifiedWindowController.shared.setShortcutRecording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            if event.type == .flagsChanged {
                heldModifiers = Self.modifierCaps(event.modifierFlags)
                return event
            }
            handle(event)
            return nil
        }
    }

    private func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        heldModifiers = ""
        ShortcutRecording.end()
        UnifiedWindowController.shared.setShortcutRecording(false)
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func handle(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let keyCode = UInt32(event.keyCode)
        if flags.intersection([.command, .option, .control, .shift]).isEmpty,
           handleRecorderCommand(keyCode) { return }

        let label = ShortcutBinding.specialKeyLabel(for: keyCode)
            ?? event.charactersIgnoringModifiers?.uppercased()
            ?? "?"
        let binding = ShortcutBinding(keyCode: keyCode, carbonModifiers: Self.carbonModifiers(flags), keyLabel: label)
        if let failure = ShortcutStore.validate(binding, for: entryID)?.message
            ?? ShortcutRegistrationCenter.probe(binding.chord) {
            error = failure
            NSSound.beep()
            return
        }

        if entryID.hasPrefix(CustomShortcut.idPrefix) {
            CustomShortcutStore.setBinding(binding, for: entryID)
        } else {
            ShortcutStore.set(binding, for: entryID)
        }
        error = nil
        stopRecording()
    }

    private func handleRecorderCommand(_ keyCode: UInt32) -> Bool {
        switch Int(keyCode) {
        case kVK_Escape:
            stopRecording()
        case kVK_Delete, kVK_ForwardDelete:
            if entryID.hasPrefix(CustomShortcut.idPrefix) {
                CustomShortcutStore.setBinding(nil, for: entryID)
            } else {
                ShortcutStore.reset(entryID)
            }
            error = nil
            stopRecording()
        default:
            return false
        }
        return true
    }

    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var mask: UInt32 = 0
        if flags.contains(.command) { mask |= UInt32(cmdKey) }
        if flags.contains(.option) { mask |= UInt32(optionKey) }
        if flags.contains(.control) { mask |= UInt32(controlKey) }
        if flags.contains(.shift) { mask |= UInt32(shiftKey) }
        return mask
    }

    /// Held modifiers as key caps, in the order macOS writes them.
    static func modifierCaps(_ flags: NSEvent.ModifierFlags) -> String {
        var caps = ""
        if flags.contains(.control) { caps += "⌃" }
        if flags.contains(.option) { caps += "⌥" }
        if flags.contains(.shift) { caps += "⇧" }
        if flags.contains(.command) { caps += "⌘" }
        return caps
    }
}

// MARK: - Icon

/// The small tinted tile before a shortcut's name. It carries no meaning of its
/// own — the name does — but it gives the eye something to hold on to in a list
/// of twenty rows that are otherwise all text.
struct ShortcutRowIcon: View {
    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(Color.settingsSecondary)
            .frame(width: 24, height: 24)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
            .accessibilityHidden(true)
    }

    static func symbol(for entry: ShortcutEntry) -> String {
        if entry.isCustom { return "bolt.fill" }
        switch entry.id {
        case "toggle":       return "eye"
        case "startStop":    return "play.circle"
        case "capture":      return "text.viewfinder"
        case "selectArea":   return "rectangle.dashed"
        case "recapture":    return "arrow.counterclockwise"
        case "lastCapture":  return "rectangle.on.rectangle"
        case "clickThrough": return "cursorarrow.click"
        case "move":         return "arrow.up.and.down.and.arrow.left.and.right"
        case "cheatSheet":   return "keyboard"
        case "toggleApp":    return "macwindow"
        case "answerNow":    return "sparkles"
        case "refine":       return "slider.horizontal.3"
        case "alternates":   return "square.stack.3d.up"
        case "copy":         return "doc.on.doc"
        case "note":         return "square.and.pencil"
        case "pause":        return "pause.circle"
        case "glance":       return "text.alignleft"
        case "scroll":       return "arrow.up.arrow.down"
        case "stopAnswer":   return "stop.circle"
        case "panelTab":     return "rectangle.stack"
        default:             return "command"
        }
    }
}
