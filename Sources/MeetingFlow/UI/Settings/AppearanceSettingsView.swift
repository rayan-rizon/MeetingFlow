import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

public struct AppearanceSettingsView: View {
    // Overlay Appearance
    @AppStorage("overlayOpacity")           private var overlayOpacity: Double = OverlaySurface.defaultOpacity
    @AppStorage("transcriptFontSize")       private var transcriptFontSize: Double = OverlaySurface.defaultFontSize
    
    // Interaction Modes
    @AppStorage("isStealthMode")            private var isStealthMode: Bool = true
    @AppStorage("isClickThrough")           private var isClickThrough: Bool = false
    @AppStorage("isTeleprompterMode")       private var isTeleprompterMode: Bool = false
    @AppStorage("isMetronomeEnabled")       private var isMetronomeEnabled: Bool = true

    // Shortcuts
    @AppStorage(ToggleHotkeyBinding.defaultsKey)
    private var toggleHotkeyRaw: String = ToggleHotkeyBinding.optionSpace.rawValue

    // In-meeting assistance
    @AppStorage("answerReadyChime")         private var answerReadyChime: Bool = false
    @AppStorage("isGlanceMode")             private var isGlanceMode: Bool = false
    @AppStorage("highlightKeyLines")        private var highlightKeyLines: Bool = true


    public init() {}
    
    public var body: some View {
        SettingsPageSections(spacing: 32) {
            
            // --- SECTION 1: SCREEN SHARING ---
            // First on the page: whether the overlay shows up in a screen share
            // is the setting with the highest cost when it is wrong.
            ModernSettingsSection("Screen Sharing", icon: "eye.slash.fill") {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        ToggleRow(
                            title: "Stealth Mode",
                            description: "Hides the overlay from screen shares and recordings, in apps that honour macOS window privacy.",
                            isOn: $isStealthMode
                        )
                        StealthProtectionIndicator(isEnabled: isStealthMode)
                    }

                    ToggleRow(
                        title: "Click-Through",
                        description: "Clicks pass through the overlay. Toggle with ⌥⌘P.",
                        isOn: $isClickThrough
                    )
                }
            }

            // --- WHEN TO ANSWER ---
            ModernSettingsSection("When to Answer", icon: "text.bubble") {
                ReplyModeSettings()
            }

            // --- SECTION 2: SHORTCUTS ---
            ModernSettingsSection("Shortcuts", icon: "command") {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Show / Hide Overlay")
                                    .font(.system(size: 13, weight: .medium))
                                Text("Pick another if it clashes with an app.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.settingsSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 16)
                            // The last `Picker` in settings: it had no explicit
                            // `.pickerStyle`, so it was missed by the first sweep and
                            // stayed a 20pt AppKit popup among 28pt pills.
                            PillPicker(
                                options: ToggleHotkeyBinding.allCases.map(\.rawValue),
                                selection: $toggleHotkeyRaw,
                                title: { raw in
                                    guard let binding = ToggleHotkeyBinding(rawValue: raw) else { return raw }
                                    switch binding {
                                    case .optionSpace: return "\(binding.displayName) · default"
                                    case .controlOptionSpace: return "\(binding.displayName) · fewer clashes"
                                    default: return binding.displayName
                                    }
                                },
                                width: 220,
                                accessibilityName: "Show or hide overlay shortcut"
                            )
                        }

                    }

                    // Everything below comes from `ShortcutCatalog`, the same
                    // list the ⌥⌘/ cheat sheet shows, so the two cannot disagree.
                    ForEach(ShortcutScope.allCases) { scope in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(scope.title)
                                .font(.system(size: 13, weight: .semibold))
                            Text(scope.caption)
                                .font(.system(size: 12))
                                .foregroundStyle(Color.settingsSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            ForEach(ShortcutCatalog.entries(in: scope).filter { $0.id != "toggle" }) { entry in
                                if entry.isRebindable {
                                    ShortcutRecorderRow(entryID: entry.id)
                                } else {
                                    hotkeyRow(label: entry.title, keys: entry.keys)
                                }
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        Text("Click any key to change it. Delete in the box restores the default.")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.settingsSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button("Reset all") { ShortcutStore.resetAll() }
                            .buttonStyle(.pill)
                            .accessibilityHint("Puts every shortcut back to its default key")
                    }
                }
                .onChange(of: toggleHotkeyRaw) { _, _ in
                    UnifiedWindowController.shared.registerToggleHotkey()
                }
            }

            // --- SECTION 3: IN-MEETING ASSISTANCE ---
            ModernSettingsSection("During a Meeting", icon: "person.wave.2") {
                VStack(alignment: .leading, spacing: 18) {
                    ToggleRow(
                        title: "Glance Mode",
                        description: "Show short key points instead of full answers.",
                        isOn: $isGlanceMode
                    )

                    ToggleRow(
                        title: "Highlight Key Lines",
                        description: "Tints the line to say first and the example in each answer.",
                        isOn: $highlightKeyLines
                    )

                    ToggleRow(
                        title: "Answer Ready Sound",
                        description: "Plays only when the overlay is hidden.",
                        isOn: $answerReadyChime
                    )

                    ToggleRow(title: "Teleprompter Mode",
                              description: "Auto-scrolls AI answers at a natural reading pace.",
                              isOn: $isTeleprompterMode)

                    ToggleRow(title: "Speaking Metronome",
                              description: "Shows a dot when you speak too fast or too slow.",
                              isOn: $isMetronomeEnabled)
                }
            }

            // --- SECTION 4: OVERLAY APPEARANCE ---
            ModernSettingsSection("Transcript Panel", icon: "macwindow") {
                VStack(alignment: .leading, spacing: 20) {
                    // Opacity
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Window Opacity")
                                    .font(.system(size: 13, weight: .medium))
                                Text("How much of your screen shows through the panel. Text always stays solid. Hold the slider to preview it on the overlay.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.settingsSecondary)
                            }
                            Spacer()
                            Text("\(Int(overlayOpacity * 100))%")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Color.settingsSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        // Holding the slider brings up the real overlay, so the
                        // change is seen on the panel itself, not on a sample.
                        Slider(value: $overlayOpacity, in: OverlaySurface.opacityRange, step: 0.05,
                               onEditingChanged: previewOverlay)
                            .controlSize(.regular)
                            .accessibilityLabel("Transcript panel opacity")
                            .accessibilityValue("\(Int(overlayOpacity * 100)) percent")
                    }

                    // Font Size
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Transcript Font Size")
                                    .font(.system(size: 13, weight: .medium))
                                Text("Hold the slider to preview it on the overlay.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.settingsSecondary)
                            }
                            Spacer()
                            Text("\(Int(transcriptFontSize))pt")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Color.settingsSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        Slider(value: $transcriptFontSize, in: OverlaySurface.fontSizeRange, step: 1,
                               onEditingChanged: previewOverlay)
                            .controlSize(.regular)
                            .accessibilityLabel("Transcript font size")
                            .accessibilityValue("\(Int(transcriptFontSize)) points")
                    }
                }
            }

            
        }
    }

    // MARK: - Components

    private func previewOverlay(_ editing: Bool) {
        if editing {
            AppearancePreviewController.shared.begin()
        } else {
            AppearancePreviewController.shared.end()
        }
    }

    private func ToggleRow(title: String, description: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(description)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.settingsSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .accessibilityLabel(title)
                .accessibilityHint(description)
        }
    }

    private func hotkeyRow(label: String, keys: [String]) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            ShortcutKeys(keys: keys)
        }
    }
}
