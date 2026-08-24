import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

public struct AppearanceSettingsView: View {
    // Overlay Appearance
    @AppStorage("overlayOpacity")           private var overlayOpacity: Double = 0.95
    @AppStorage("transcriptFontSize")       private var transcriptFontSize: Double = 13.0
    
    // Interaction Modes
    @AppStorage("isStealthMode")            private var isStealthMode: Bool = true
    @AppStorage("isTeleprompterMode")       private var isTeleprompterMode: Bool = false
    @AppStorage("isMetronomeEnabled")       private var isMetronomeEnabled: Bool = true

    // Shortcuts
    @AppStorage(ToggleHotkeyBinding.defaultsKey)
    private var toggleHotkeyRaw: String = ToggleHotkeyBinding.optionSpace.rawValue

    // In-meeting assistance
    @AppStorage("answerReadyChime")         private var answerReadyChime: Bool = false
    @AppStorage("isGlanceMode")             private var isGlanceMode: Bool = false


    public init() {}
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            
            // --- SECTION 0: SHORTCUTS ---
            ModernSettingsSection("Shortcut", icon: "command") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Show / Hide Overlay")
                                .font(.system(size: 13, weight: .medium))
                            Text("If another app uses this shortcut, choose a different one.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 16)
                        Picker("", selection: $toggleHotkeyRaw) {
                            ForEach(ToggleHotkeyBinding.allCases) { binding in
                                Text(binding.displayName).tag(binding.rawValue)
                            }
                        }
                        .labelsHidden()
                        .accessibilityLabel("Show or hide overlay shortcut")
                        .frame(width: 130)
                    }

                    if let note = ToggleHotkeyBinding(rawValue: toggleHotkeyRaw)?.note {
                        Text(note)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: toggleHotkeyRaw) { _, _ in
                    UnifiedWindowController.shared.registerToggleHotkey()
                }
            }

            // --- SECTION 0b: IN-MEETING ASSISTANCE ---
            ModernSettingsSection("During a Meeting", icon: "person.wave.2") {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Glance Mode")
                                .font(.system(size: 13, weight: .medium))
                            Text("Show short key points instead of full answers.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 16)
                        Toggle("", isOn: $isGlanceMode)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .accessibilityLabel("Glance Mode")
                            .accessibilityHint("Show short key points instead of full answers")
                    }

                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Answer Ready Sound")
                                .font(.system(size: 13, weight: .medium))
                            Text("Plays only when the overlay is hidden.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 16)
                        Toggle("", isOn: $answerReadyChime)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .accessibilityLabel("Answer Ready Sound")
                            .accessibilityHint("Play a sound when an answer is ready and the overlay is hidden")
                    }
                }
            }

            // --- SECTION 1: OVERLAY APPEARANCE ---
            ModernSettingsSection("Transcript Panel", icon: "macwindow") {
                VStack(alignment: .leading, spacing: 20) {
                    // Opacity
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Window Opacity")
                                    .font(.system(size: 13, weight: .medium))
                                Text("Adjust how transparent the transcript panel appears.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(Int(overlayOpacity * 100))%")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        Slider(value: $overlayOpacity, in: 0.5...1.0, step: 0.05)
                            .controlSize(.regular)
                            .accessibilityLabel("Transcript panel opacity")
                            .accessibilityValue("\(Int(overlayOpacity * 100)) percent")
                    }

                    // Font Size
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Transcript Font Size")
                                .font(.system(size: 13, weight: .medium))
                            Spacer()
                            Text("\(Int(transcriptFontSize))pt")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        Slider(value: $transcriptFontSize, in: 10...24, step: 1)
                            .controlSize(.regular)
                            .accessibilityLabel("Transcript font size")
                            .accessibilityValue("\(Int(transcriptFontSize)) points")
                    }

                }
            }

            // --- SECTION 2: INTERACTION MODES ---
            ModernSettingsSection("Interaction & Discretion", icon: "eye.slash.fill") {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        ToggleRow(
                            title: "Stealth Mode",
                            description: "Keeps the transcript out of supported macOS window-sharing captures.",
                            isOn: $isStealthMode
                        )
                        StealthProtectionIndicator(isEnabled: isStealthMode)
                    }
                    
                    ToggleRow(title: "Teleprompter Mode", 
                              description: "Auto-scrolls AI responses at natural reading pace.", 
                              isOn: $isTeleprompterMode)
                    
                    ToggleRow(title: "Speaking Metronome", 
                              description: "Visual indicator for your speaking pace.", 
                              isOn: $isMetronomeEnabled)
                    
                }
            }
            
            // --- SECTION 3: OVERLAY MOVEMENT ---
            ModernSettingsSection("Overlay Movement", icon: "keyboard") {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        hotkeyRow(label: "Move transcript panel", keys: ["⌥", "⌘", "Arrows"])
                        Text("You can also click and drag the transcript panel itself.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }

        }
    }

    // MARK: - Components

    private func ToggleRow(title: String, description: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(description)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .accessibilityLabel(title)
                .accessibilityHint(description)
        }
    }

    private func hotkeyRow(label: String, keys: [String]) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 13, weight: .medium))
            Spacer()
            HStack(spacing: 4) {
                ForEach(keys, id: \.self) { key in
                    KeyCapView(label: key)
                    if key != keys.last {
                        Text("+")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
