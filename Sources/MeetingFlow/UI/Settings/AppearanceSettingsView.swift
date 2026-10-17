import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

public struct AppearanceSettingsView: View {
    // Overlay Appearance
    @AppStorage("overlayOpacity")           private var overlayOpacity: Double = 0.95
    @AppStorage("transcriptFontSize")       private var transcriptFontSize: Double = 13.0
    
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
                                Text("How much of your screen shows through the panel. Text always stays solid.")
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

                    // Both sliders change something you can't see from here;
                    // this sample shows the result as you drag.
                    OverlayAppearancePreview(opacity: overlayOpacity, fontSize: transcriptFontSize)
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


/// A transcript line and an answer line over a busy backdrop, drawn at the
/// chosen panel opacity and font size.
private struct OverlayAppearancePreview: View {
    let opacity: Double
    let fontSize: Double
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Stand-in for whatever sits behind the overlay.
            LinearGradient(
                colors: [Color(red: 0.20, green: 0.45, blue: 0.85), Color(red: 0.85, green: 0.35, blue: 0.25)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .overlay(alignment: .bottomTrailing) {
                Text("Your desktop")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(8)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "person.fill").font(.system(size: 9, weight: .bold))
                    Text("Speaker").font(.system(size: 11, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(Color(red: 0.45, green: 0.68, blue: 1.0))
                Text("How would you handle a production outage?")
                    .font(.system(size: fontSize, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill((colorScheme == .dark ? Color.black : Color.white).opacity(opacity))
            )
            .padding(14)
        }
        .frame(height: 96 + max(0, fontSize - 13) * 2)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview at \(Int(opacity * 100)) percent opacity and \(Int(fontSize)) point text")
    }
}
