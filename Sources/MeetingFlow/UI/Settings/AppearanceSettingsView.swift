import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

public struct AppearanceSettingsView: View {
    // Overlay Appearance
    @AppStorage("overlayOpacity")           private var overlayOpacity: Double = OverlaySurface.defaultOpacity
    @AppStorage("transcriptFontSize")       private var transcriptFontSize: Double = OverlaySurface.defaultFontSize
    
    // Interaction Modes
    @AppStorage("isStealthMode")            private var isStealthMode: Bool = true
    @AppStorage("stealthOnMeetingStart")    private var stealthOnMeetingStart: Bool = true
    @AppStorage("isClickThrough")           private var isClickThrough: Bool = false
    @AppStorage("isTeleprompterMode")       private var isTeleprompterMode: Bool = false
    @AppStorage("isMetronomeEnabled")       private var isMetronomeEnabled: Bool = true


    // In-meeting assistance
    @AppStorage("answerReadyChime")         private var answerReadyChime: Bool = false
    @AppStorage("isGlanceMode")             private var isGlanceMode: Bool = false
    @AppStorage("highlightKeyLines")        private var highlightKeyLines: Bool = true


    @ObservedObject private var reminders = CalendarReminderCenter.shared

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
                        title: "Turn On When a Meeting Starts",
                        description: "Switches Stealth Mode back on at the start of every meeting, even if you turned it off.",
                        isOn: $stealthOnMeetingStart
                    )

                    ToggleRow(
                        title: "Click-Through",
                        description: "Clicks pass through the overlay. Toggle with ⌥⌘P.",
                        isOn: $isClickThrough
                    )
                }
            }

            // --- NOTIFICATIONS ---
            // Drawn inside the overlay, so Stealth Mode hides it from screen
            // shares; a system banner would not be hidden.
            ModernSettingsSection("Notifications", icon: "bell") {
                ToggleRow(
                    title: "Scheduled Meetings",
                    description: "A reminder in the overlay 5 min before a calendar meeting. Hidden from screen shares.",
                    isOn: Binding(
                        get: { reminders.isEnabled },
                        set: { reminders.isEnabled = $0 }
                    )
                )
            }

            // --- WHEN TO ANSWER ---
            ModernSettingsSection("When to Answer", icon: "text.bubble") {
                ReplyModeSettings()
            }

            // --- SECTION 2: IN-MEETING ASSISTANCE ---
            ModernSettingsSection("During a Meeting", icon: "person.wave.2") {
                VStack(alignment: .leading, spacing: 18) {
                    ToggleRow(
                        title: "Glance Mode",
                        description: "Show short key points instead of full answers.",
                        isOn: $isGlanceMode
                    )

                    ToggleRow(
                        title: "Highlight Key Lines",
                        description: "Sets the line to say first in semibold, so it is found at a glance.",
                        isOn: $highlightKeyLines
                    )

                    ToggleRow(
                        title: "Answer Ready Sound",
                        description: "Plays only when the overlay is hidden.",
                        isOn: $answerReadyChime
                    )

                    ToggleRow(title: "Teleprompter Mode",
                              description: "Keeps the newest words in view while an answer streams in.",
                              isOn: $isTeleprompterMode)

                    ToggleRow(title: "Speaking Metronome",
                              description: "Shows a dot when you speak too fast or too slow.",
                              isOn: $isMetronomeEnabled)
                }
            }

            // --- SECTION 3: OVERLAY APPEARANCE ---
            ModernSettingsSection("Transcript Panel", icon: "macwindow") {
                VStack(alignment: .leading, spacing: 20) {
                    // Size and appearance
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Overlay size")
                                .font(.system(size: 13, weight: .medium))
                            Text("The width of the bar and the answer. Compact fits small or low-density screens.")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.settingsSecondary)
                            OverlaySizePicker()
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Overlay appearance")
                                .font(.system(size: 13, weight: .medium))
                            Text("Dark keeps the overlay dark whatever the system setting, so the answer reads the same on any page.")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.settingsSecondary)
                            OverlayAppearancePicker()
                        }
                    }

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

            // --- SECTION 4: SHORTCUTS ---
            // Last on purpose: the meeting and transcript settings above are
            // changed more often, and the shortcut list is long.
            ModernSettingsSection("Shortcuts", icon: "command") {
                ShortcutsSettingsContent()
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
}


// MARK: - Overlay size and appearance pickers

/// "Overlay size": Compact / Standard / Wide. With no saved choice it shows
/// the effective default (Compact on a low-density screen, else Standard).
struct OverlaySizePicker: View {
    @AppStorage(OverlaySizePreset.storageKey) private var stored = ""

    private var selection: Binding<String> {
        Binding(
            get: { OverlaySizePreset.resolve(
                stored: stored.isEmpty ? nil : stored,
                backingScaleFactor: NSScreen.main?.backingScaleFactor
            ).rawValue },
            set: { stored = $0 }
        )
    }

    var body: some View {
        Picker("Overlay size", selection: selection) {
            ForEach(OverlaySizePreset.allCases) { preset in
                Text(preset.title).tag(preset.rawValue)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityLabel("Overlay size")
        .help("Compact \(Int(OverlayWindowLayout.compactWidth)) pt, Standard \(Int(OverlayWindowLayout.standardWidth)) pt, Wide \(Int(OverlayWindowLayout.wideWidth)) pt")
    }
}

/// "Overlay appearance": Dark / Match system.
struct OverlayAppearancePicker: View {
    @AppStorage(OverlayAppearance.storageKey) private var raw = OverlayAppearance.dark.rawValue

    var body: some View {
        Picker("Overlay appearance", selection: $raw) {
            ForEach(OverlayAppearance.allCases) { appearance in
                Text(appearance.title).tag(appearance.rawValue)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityLabel("Overlay appearance")
    }
}
