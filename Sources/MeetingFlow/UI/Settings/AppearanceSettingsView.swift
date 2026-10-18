import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

public struct AppearanceSettingsView: View {
    // Overlay Appearance
    @AppStorage("overlayWidth") private var storedOverlayWidth: Double = 0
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
                            description: "Asks macOS to keep the overlay out of screen shares and recordings. Apps that respect macOS window privacy honour it.",
                            isOn: $isStealthMode
                        )
                        StealthProtectionIndicator(isEnabled: isStealthMode)
                    }

                    ToggleRow(
                        title: "Click-Through",
                        description: "Lets clicks pass through the overlay to the app underneath. Toggle live with ⌥⌘P.",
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
                                Text("If another app uses this shortcut, choose a different one.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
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

                    VStack(alignment: .leading, spacing: 6) {
                        hotkeyRow(label: "Move transcript panel", keys: ["⌥", "⌘", "Arrows"])
                        Text("You can also click and drag the transcript panel itself.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        hotkeyRow(label: "Select an area of the screen to ask about", keys: ["⌥", "⌘", "A"])
                        Text("Works any time, in or out of a meeting.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        hotkeyRow(label: "Answer the latest speech now", keys: ["⌥", "⌘", "↩"])
                        hotkeyRow(label: "Refine the answer", keys: ["⌥", "⌘", "1–5"])
                        hotkeyRow(label: "Earlier / newer answer", keys: ["⌥", "⌘", "[ ]"])
                        hotkeyRow(label: "Tell AI what to change, or ask it something", keys: ["⌥", "⌘", "N"])
                        Text("These work only during a meeting, so other apps keep their shortcuts the rest of the time.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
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
                        // Holding the slider brings up the real overlay, so the
                        // change is seen on the panel itself, not on a sample.
                        Slider(value: $overlayOpacity, in: OverlaySurface.opacityRange, step: 0.05,
                               onEditingChanged: previewOverlay)
                            .controlSize(.regular)
                            .accessibilityLabel("Transcript panel opacity")
                            .accessibilityValue("\(Int(overlayOpacity * 100)) percent")
                    }

                    // Width: 880 is the standard; a little larger is allowed.
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Panel Width")
                                    .font(.system(size: 13, weight: .medium))
                                Text("Standard fits both panels side by side. Make it a little larger if you like; you can also drag the overlay's side edge.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            if panelWidth > OverlayWindowLayout.defaultWidth + 1 {
                                Button("Standard") { setPanelWidth(OverlayWindowLayout.defaultWidth) }
                                    .buttonStyle(.pill)
                                    .controlSize(.small)
                            }
                            Text("\(Int(panelWidth)) pt")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        Slider(value: Binding(get: { panelWidth }, set: { setPanelWidth($0) }),
                               in: OverlayWindowLayout.minWidth...OverlayWindowLayout.maxWidth, step: 20)
                            .controlSize(.regular)
                            .accessibilityLabel("Panel width")
                            .accessibilityValue("\(Int(panelWidth)) points")
                        HStack {
                            Text("Standard")
                            Spacer()
                            Text("Larger")
                        }
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    }

                    // Font Size
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Transcript Font Size")
                                    .font(.system(size: 13, weight: .medium))
                                Text("Hold the slider to preview it on the overlay.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(Int(transcriptFontSize))pt")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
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

    private var panelWidth: CGFloat {
        OverlayWindowLayout.preferredWidth(saved: storedOverlayWidth)
    }

    private func setPanelWidth(_ width: CGFloat) {
        storedOverlayWidth = Double(width)
        NotificationCenter.default.post(name: .overlayWidthSettingChanged, object: nil)
    }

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
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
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

