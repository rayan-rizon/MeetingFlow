import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

public struct AppearanceSettingsView: View {
    // Overlay Appearance
    @AppStorage("overlayOpacity")           private var overlayOpacity: Double = 0.95
    @AppStorage("autoSuggest")              private var autoSuggest: Bool = true
    @AppStorage("transcriptFontSize")       private var transcriptFontSize: Double = 13.0
    
    // Interaction Modes
    @AppStorage("isStealthMode")            private var isStealthMode: Bool = true
    @AppStorage("isTeleprompterMode")       private var isTeleprompterMode: Bool = false
    @AppStorage("isMetronomeEnabled")       private var isMetronomeEnabled: Bool = true
    @AppStorage("enableProcessDisguise")    private var enableProcessDisguise: Bool = false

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
                            Text("macOS lets several apps claim the same global shortcut, and every one of them receives it. If pressing this also triggers another app, choose a different combination.")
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
                            Text("Show answers as a few key points instead of full prose. Easier to read while you are the one speaking; the full text is one tap away.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 16)
                        Toggle("", isOn: $isGlanceMode)
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }

                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Play a Sound When an Answer Is Ready")
                                .font(.system(size: 13, weight: .medium))
                            Text("Only while the overlay is hidden. Off by default — the sound plays through your output device, which is not always headphones.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 16)
                        Toggle("", isOn: $answerReadyChime)
                            .labelsHidden()
                            .toggleStyle(.switch)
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
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Pop-up on New Hints")
                                .font(.system(size: 13, weight: .medium))
                            Text("Automatically bring the transcript panel to front when ready.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $autoSuggest)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .controlSize(.small)
                    }
                }
            }

            // --- SECTION 2: INTERACTION MODES ---
            ModernSettingsSection("Interaction & Discretion", icon: "eye.slash.fill") {
                VStack(alignment: .leading, spacing: 20) {
                    ToggleRow(title: "Stealth Mode (Shielded)", 
                              description: "Hides the transcript panel from screen sharing and recordings.",
                              isOn: $isStealthMode)
                    
                    ToggleRow(title: "Teleprompter Mode", 
                              description: "Auto-scrolls AI responses at natural reading pace.", 
                              isOn: $isTeleprompterMode)
                    
                    ToggleRow(title: "Speaking Metronome", 
                              description: "Visual indicator for your speaking pace.", 
                              isOn: $isMetronomeEnabled)
                    
                    ToggleRow(title: "Process Disguise", 
                              description: "Renames app in Activity Monitor. Effect on next launch.", 
                              isOn: $enableProcessDisguise)
                }
            }
            
            // --- SECTION 3: HOTKEYS ---
            ModernSettingsSection("Hotkeys", icon: "keyboard") {
                VStack(alignment: .leading, spacing: 14) {
                    hotkeyRow(label: "Show/hide transcript", keys: ["⌥", "Space"])
                    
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
