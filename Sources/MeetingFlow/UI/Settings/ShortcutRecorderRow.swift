import AppKit
import Carbon.HIToolbox
import SwiftUI

/// One shortcut in Settings. Rebindable ones are a button: click it, press the
/// keys you want. Escape cancels; Delete puts the default back.
struct ShortcutRecorderRow: View {
    let entryID: String

    @State private var isRecording = false
    @State private var error: ShortcutBindingError?
    @State private var monitor: Any?
    /// Bumped when any binding changes, so the key caps redraw.
    @State private var version = 0

    private var entry: ShortcutEntry? { ShortcutCatalog.all.first { $0.id == entryID } }

    var body: some View {
        if let entry {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text(entry.title)
                        .font(.system(size: 13, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)

                    if ShortcutStore.isCustomized(entry.id), !isRecording {
                        Button("Reset") { ShortcutStore.reset(entry.id); error = nil }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.settingsSecondary)
                            .accessibilityLabel("Reset \(entry.title) to \(entry.defaultBinding?.label ?? "default")")
                    }

                    Button(action: toggleRecording) {
                        if isRecording {
                            Text("Press new shortcut…")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.brandOrange)
                                .padding(.horizontal, 8)
                                .frame(minHeight: 20)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .strokeBorder(Color.brandOrange, lineWidth: 1)
                                )
                        } else {
                            ShortcutKeys(keys: entry.keys)
                        }
                    }
                    .buttonStyle(.plain)
                    .help(isRecording ? "Esc cancels · Delete restores \(entry.defaultBinding?.label ?? "the default")"
                                      : "Click, then press the keys you want")
                    .accessibilityLabel("\(entry.title) shortcut, \(entry.label)")
                    .accessibilityHint("Click to record a new shortcut")
                }

                if let error {
                    Text(error.message)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.brandOrange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .id(version)
            .onReceive(NotificationCenter.default.publisher(for: .shortcutBindingsChanged)) { _ in version += 1 }
            .onDisappear(perform: stopRecording)
        }
    }

    private func toggleRecording() {
        isRecording ? stopRecording() : startRecording()
    }

    private func startRecording() {
        error = nil
        isRecording = true
        UnifiedWindowController.shared.setShortcutRecording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event)
            return nil
        }
    }

    private func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        UnifiedWindowController.shared.setShortcutRecording(false)
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func handle(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let keyCode = UInt32(event.keyCode)
        let bare = flags.intersection([.command, .option, .control, .shift]).isEmpty

        if bare, keyCode == UInt32(kVK_Escape) { stopRecording(); return }
        if bare, keyCode == UInt32(kVK_Delete) || keyCode == UInt32(kVK_ForwardDelete) {
            ShortcutStore.reset(entryID)
            error = nil
            stopRecording()
            return
        }

        let label = ShortcutBinding.specialKeyLabel(for: keyCode)
            ?? event.charactersIgnoringModifiers?.uppercased()
            ?? "?"
        let binding = ShortcutBinding(keyCode: keyCode, carbonModifiers: Self.carbonModifiers(flags), keyLabel: label)
        if let failure = ShortcutStore.set(binding, for: entryID) {
            // Stay in recording so a second try is one key press, not two clicks.
            error = failure
            NSSound.beep()
        } else {
            error = nil
            stopRecording()
        }
    }

    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var mask: UInt32 = 0
        if flags.contains(.command) { mask |= UInt32(cmdKey) }
        if flags.contains(.option) { mask |= UInt32(optionKey) }
        if flags.contains(.control) { mask |= UInt32(controlKey) }
        if flags.contains(.shift) { mask |= UInt32(shiftKey) }
        return mask
    }
}
