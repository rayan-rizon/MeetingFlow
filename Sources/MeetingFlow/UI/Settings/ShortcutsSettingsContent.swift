import SwiftUI

/// The body of Settings › Shortcuts: the master switch, every built-in shortcut
/// grouped by when it works, and the user's own. Everything is read from
/// `ShortcutCatalog`, the list the ⌥⌘/ cheat sheet draws, so the two cannot
/// disagree.
struct ShortcutsSettingsContent: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ShortcutStore.enabledKey) private var shortcutsEnabled = true
    @ObservedObject private var registrations = ShortcutRegistrationCenter.shared
    @State private var checkedForConflicts = false
    /// The custom shortcut being edited; "new" for one not yet created.
    @State private var editingID: String?
    /// Keys a preset could not set, because one of the user's own shortcuts has them.
    @State private var presetConflicts: [String] = []

    private static let newID = "new"

    /// `opensEditor` starts with the new-shortcut form open (debug snapshots).
    init(opensEditor: Bool = false) {
        _editingID = State(initialValue: opensEditor ? Self.newID : nil)
    }

    private var hasCustomizedKeys: Bool {
        ShortcutCatalog.all.contains { $0.isRebindable && ShortcutStore.isCustomized($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            masterCard
            if shortcutsEnabled { conflictSummary }
            presetCard
                .opacity(shortcutsEnabled ? 1 : 0.4)
                .disabled(!shortcutsEnabled)

            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 8) {
                    Text("Click a key to change it. Esc cancels; Delete restores the default.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.settingsSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if hasCustomizedKeys {
                        Button {
                            presetConflicts = []
                            ShortcutStore.resetAll()
                            checkConflicts()
                        } label: {
                            Label("Restore defaults", systemImage: "arrow.counterclockwise")
                        }
                        .buttonStyle(.pill)
                        .accessibilityHint("Puts every built-in shortcut back to its default key")
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)))
                    }
                }

                ForEach(ShortcutScope.allCases) { scope in
                    group(scope)
                }

                customSection
            }
            .opacity(shortcutsEnabled ? 1 : 0.4)
            .disabled(!shortcutsEnabled)
            .animation(reduceMotion ? nil : OverlayMotion.surface(OverlayMotion.fast), value: shortcutsEnabled)
        }
        .animation(reduceMotion ? nil : OverlayMotion.surface(OverlayMotion.fast), value: hasCustomizedKeys)
        .onAppear(perform: checkConflicts)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            checkConflicts()
        }
    }

    // MARK: Master switch

    private var masterCard: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Global shortcuts")
                    .font(.system(size: 13, weight: .semibold))
                Text(shortcutsEnabled
                     ? "Shortcuts work even when another app is focused."
                     : "Off — Meeting Flow claims no keys. Use the buttons and the menu bar.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.settingsSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            Toggle("", isOn: $shortcutsEnabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .accessibilityLabel("Global shortcuts")
                .accessibilityHint("Turns every Meeting Flow keyboard shortcut on or off")
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .onChange(of: shortcutsEnabled) { _, _ in
            // The switch is read straight from defaults, so nudge the registrations.
            NotificationCenter.default.post(name: .shortcutBindingsChanged, object: nil)
            checkConflicts()
        }
    }

    @ViewBuilder
    private var conflictSummary: some View {
        let count = Set(registrations.issues.keys.map(\.entryID)).count
        if count > 0 {
            let summaryMessage = count == 1
                ? "1 shortcut below (marked \"In use\") is claimed by another app on your system and won't fire. Record a new key combo to fix it."
                : "\(count) shortcuts below (marked \"In use\") are claimed by another app on your system and won't fire. Record a new key combo for each to fix it."
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.statusWarning.opacity(0.18))
                        .frame(width: 24, height: 24)
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.statusWarning)
                }
                Text(summaryMessage)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.statusWarning)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Re-check", action: checkConflicts)
                    .buttonStyle(.pill)
                    .fixedSize()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.statusWarning.opacity(0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.statusWarning.opacity(0.35), lineWidth: 0.75)
            )
            .transition(reduceMotion ? .opacity : .scale(scale: 0.98, anchor: .top).combined(with: .opacity))
        } else {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    if checkedForConflicts {
                        Label("All global shortcuts are available", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.statusSuccess)
                    }
                    Text("Checks macOS assignments and registered global shortcuts. Apps may also use keys in their own windows.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.settingsSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("Check for conflicts", action: checkConflicts)
                    .buttonStyle(.pill)
                    .fixedSize()
            }
            .padding(.horizontal, 8)
        }
    }

    private func checkConflicts() {
        ShortcutRecording.cancel()
        UnifiedWindowController.shared.refreshHotkeys(checkInactive: true)
        checkedForConflicts = shortcutsEnabled
    }

    // MARK: Key style

    /// One click from ⌥⌘ chords to function keys and back. Reads "Custom"
    /// once the user has changed a key by hand.
    private var presetCard: some View {
        let current = ShortcutPreset.current()
        let selection = Binding<ShortcutPreset?>(
            get: { current },
            set: { preset in
                guard let preset else { return }
                presetConflicts = preset.apply()
                checkConflicts()
            }
        )
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Key style")
                    .font(.system(size: 13, weight: .semibold))
                Text(current?.detail ?? "You have changed some keys yourself.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.settingsSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !presetConflicts.isEmpty {
                    Text("Kept the default for \(presetConflicts.compactMap { id in ShortcutCatalog.all.first { $0.id == id }?.title }.joined(separator: ", ")): one of your shortcuts uses that key.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.statusWarning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 16)
            PillPicker(
                options: [ShortcutPreset?.none] + ShortcutPreset.allCases.map { $0 },
                selection: selection,
                title: { $0?.title ?? "Custom" },
                width: 150,
                accessibilityName: "Key style",
                isSelectable: { $0 != nil }
            )
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
    }

    // MARK: Built-in groups

    private func group(_ scope: ShortcutScope) -> some View {
        let entries = ShortcutCatalog.entries(in: scope).filter { !$0.isCustom }
        return VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                Text(scope.title)
                    .font(.system(size: 13, weight: .semibold))
                Text(scope.caption)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.settingsSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 2)
            ForEach(entries) { entry in
                ShortcutRecorderRow(entryID: entry.id)
                    .id("shortcut-\(entry.id)")
            }
        }
    }

    // MARK: Your shortcuts

    private var customSection: some View {
        let custom = ShortcutCatalog.all.filter(\.isCustom)
        let isFull = custom.count >= CustomShortcutStore.maxCount
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your shortcuts")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Give a key to something you ask often. It runs on the answer on screen — or asks it as a new question — and works only during a meeting. Uses credits like any request.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.settingsSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button {
                    editingID = Self.newID
                } label: {
                    Label("New", systemImage: "plus")
                }
                .buttonStyle(.pill)
                .disabled(isFull || editingID == Self.newID)
                .help(isFull ? "You can have up to \(CustomShortcutStore.maxCount) shortcuts" : "Create a shortcut")
                .accessibilityLabel("New shortcut")
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 2)

            if editingID == Self.newID {
                CustomShortcutEditor(shortcutID: nil, onClose: { editingID = nil })
                    .transition(.opacity.combined(with: .offset(y: -OverlayMotion.swapDistance)))
            }

            ForEach(custom) { entry in
                if editingID == entry.id {
                    CustomShortcutEditor(shortcutID: entry.id, onClose: { editingID = nil })
                        .transition(.opacity)
                } else {
                    ShortcutRecorderRow(entryID: entry.id, onEdit: { editingID = $0 })
                        .id("shortcut-\(entry.id)")
                }
            }

            if custom.isEmpty && editingID != Self.newID {
                Text("None yet. Tap New — “Shorter” and “Add an example” are one click away.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.settingsSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
        }
        .animation(reduceMotion ? nil : OverlayMotion.surface(OverlayMotion.quick), value: editingID)
        .animation(reduceMotion ? nil : OverlayMotion.surface(OverlayMotion.quick), value: custom.map(\.id))
    }
}

// MARK: - Editor

/// Name and prompt for one custom shortcut. The key is set from the row, with
/// the same recorder as every other shortcut.
private struct CustomShortcutEditor: View {
    /// nil creates a new shortcut.
    let shortcutID: String?
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var name = ""
    @State private var prompt = ""
    @FocusState private var focus: Field?

    private enum Field { case name, prompt }

    /// One tap fills the form, so the first shortcut takes seconds.
    private static let starters: [(name: String, prompt: String)] = [
        ("Shorter", "Make it shorter and keep only the key point."),
        ("Add an example", "Add one concrete example I can say aloud."),
        ("Simpler", "Say it in simpler words for someone who is not technical."),
        ("Clarify", "One question to clarify what they just asked."),
    ]

    private var cleanPrompt: String { prompt.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !cleanPrompt.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if shortcutID == nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Self.starters, id: \.name) { starter in
                            Button(starter.name) {
                                name = starter.name
                                prompt = starter.prompt
                            }
                            .buttonStyle(.pill)
                            .controlSize(.small)
                        }
                    }
                }
            }

            field("Name", text: $name, focus: .name, limit: CustomShortcutStore.maxNameLength)
                .onSubmit { focus = .prompt }

            VStack(alignment: .trailing, spacing: 3) {
                TextField("What should the AI do? e.g. Make it half as long and add one number.",
                          text: $prompt, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .lineLimit(2...5)
                    .focused($focus, equals: .prompt)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(fieldBackground(isFocused: focus == .prompt))
                    .onChange(of: prompt) { _, value in
                        if value.count > CustomShortcutStore.maxPromptLength {
                            prompt = String(value.prefix(CustomShortcutStore.maxPromptLength))
                        }
                    }
                    .accessibilityLabel("Prompt")
                Text("\(prompt.count)/\(CustomShortcutStore.maxPromptLength)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Color.settingsSecondary)
            }

            HStack(spacing: 8) {
                if shortcutID == nil {
                    Text("Then click Set key on its row.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.settingsSecondary)
                }
                Spacer()
                Button("Cancel", action: onClose)
                    .buttonStyle(.pill)
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .buttonStyle(.pillProminent)
                    .disabled(!canSave)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
        )
        .onAppear {
            if let shortcutID, let existing = CustomShortcutStore.shortcut(id: shortcutID) {
                name = existing.name
                prompt = existing.prompt
            }
            focus = shortcutID == nil ? .name : .prompt
        }
    }

    private func field(_ title: String, text: Binding<String>, focus field: Field, limit: Int) -> some View {
        TextField(title, text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .focused($focus, equals: field)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(fieldBackground(isFocused: focus == field))
            .onChange(of: text.wrappedValue) { _, value in
                if value.count > limit { text.wrappedValue = String(value.prefix(limit)) }
            }
            .accessibilityLabel(title)
    }

    private func fieldBackground(isFocused: Bool) -> some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.04))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isFocused ? Color.brandOrange.opacity(0.7) : Color.primary.opacity(0.12),
                                  lineWidth: isFocused ? 1 : 0.5)
            )
    }

    private func save() {
        guard canSave else { return }
        if let shortcutID {
            CustomShortcutStore.update(id: shortcutID, name: name, prompt: prompt)
        } else {
            CustomShortcutStore.add(name: name, prompt: prompt)
        }
        onClose()
    }
}
