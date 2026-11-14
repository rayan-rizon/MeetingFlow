import AppKit
import SwiftUI

// MARK: - Settings

/// Settings › Overlay & Assistance › When to Answer.
struct ReplyModeSettings: View {
    @AppStorage(ReplyMode.defaultsKey) private var modeRaw = ReplyMode.questions.rawValue
    @AppStorage(ReplyMode.answerAfterPauseKey) private var answerAfterPause = false
    @AppStorage(ReplyMode.pauseSecondsKey) private var pauseSeconds: Double = 3
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var mode: ReplyMode { ReplyMode(rawValue: modeRaw) ?? .questions }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 0) {
                ForEach(Array(ReplyMode.allCases.enumerated()), id: \.element) { index, option in
                    if index > 0 { Divider().padding(.leading, 40) }
                    row(option)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.03))
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
            )

            // Only meaningful for "Questions only", so it exists only then.
            if mode == .questions {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Answer After a Pause")
                            .font(.system(size: 13, weight: .medium))
                        Text("If something was skipped and they stay quiet, answer it anyway.")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.settingsSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    // The delay shows only while the switch is on.
                    if answerAfterPause {
                        PillPicker(
                            options: ReplyMode.pauseChoices,
                            selection: $pauseSeconds,
                            title: { "After \(Int($0)) s" },
                            width: 118,
                            accessibilityName: "Pause length"
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)))
                    }
                    Toggle("", isOn: $answerAfterPause)
                        .toggleStyle(.switch)
                        .tint(Color.brandOrange)
                        .labelsHidden()
                        .accessibilityLabel("Answer after a pause")
                }
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: mode)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: answerAfterPause)
    }

    private func row(_ option: ReplyMode) -> some View {
        let selected = option == mode
        return Button {
            withAnimation(.easeOut(duration: 0.15)) { modeRaw = option.rawValue }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(selected ? Color.brandOrange : Color.primary.opacity(0.45))
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(option.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                        if option == .questions {
                            Text("Recommended")
                                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                .foregroundStyle(Color.brandOrangeSoft)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.brandOrange.opacity(0.14)))
                        }
                    }
                    Text(option.detail)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.settingsSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(selected ? Color.brandOrange.opacity(0.07) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.title)
        .accessibilityHint(option.detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
