import AppKit
import SwiftUI

/// The few settings worth changing mid-meeting, one click from the composer:
/// when to answer, whether the overlay is hidden from screen sharing, how
/// see-through it is and how big its text is. Everything else lives in
/// Settings; showing it all here made a quick change a hunt. The overlay sits
/// right behind the popover, so opacity and text size preview live.
struct QuickSettingsPanel: View {
    @AppStorage(ReplyMode.defaultsKey) private var modeRaw = ReplyMode.questions.rawValue
    @AppStorage("isStealthMode") private var isStealthMode = true
    @AppStorage("overlayOpacity") private var overlayOpacity = OverlaySurface.defaultOpacity
    @AppStorage("transcriptFontSize") private var fontSize = OverlaySurface.defaultFontSize

    private var mode: ReplyMode { ReplyMode(rawValue: modeRaw) ?? .questions }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            section("When to answer") {
                VStack(spacing: 2) {
                    ForEach(ReplyMode.allCases) { option in modeRow(option) }
                }
            }

            Divider()

            section("Overlay") {
                toggleRow("Hidden from screen sharing", icon: "eye.slash", isOn: $isStealthMode,
                          detail: isStealthMode ? "People in the meeting can't see it" : "Visible if you share your screen")
                opacityControl
                fontSizeControl
            }

            Divider()

            Button {
                if let url = URL(string: "meetingflow://settings/Appearance") { NSWorkspace.shared.open(url) }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "gearshape")
                    Text("All settings and shortcuts")
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.statusInfo)
            }
            .buttonStyle(.overlayPress)
        }
        .padding(16)
        .frame(width: 300)
    }

    // MARK: Pieces

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .tracking(0.8)
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func modeRow(_ option: ReplyMode) -> some View {
        let selected = option == mode
        return Button { modeRaw = option.rawValue } label: {
            HStack(alignment: .center, spacing: 9) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? Color.brandOrange : Color.secondary.opacity(0.6))
                Text(option.title)
                    .font(.system(size: 13, weight: selected ? .medium : .regular))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Color.brandOrange.opacity(0.09) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The full explanation is one hover away, and in Settings.
        .help(option.detail)
        .accessibilityLabel(option.title)
        .accessibilityHint(option.detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func toggleRow(_ title: String, icon: String, isOn: Binding<Bool>, detail: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13))
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.mini)
                .accessibilityLabel(title)
        }
    }

    private var opacityControl: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Image(systemName: "circle.lefthalf.filled")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                Text("Opacity")
                    .font(.system(size: 13))
                Spacer()
                Text("\(Int((overlayOpacity * 100).rounded()))%")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
            Slider(value: $overlayOpacity, in: OverlaySurface.opacityRange, step: 0.05)
                .controlSize(.small)
                .accessibilityLabel("Overlay opacity")
                .accessibilityValue("\(Int(overlayOpacity * 100)) percent")
            HStack {
                Text("See-through")
                Spacer()
                Text("Solid")
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
        }
    }

    private var fontSizeControl: some View {
        HStack(spacing: 10) {
            Image(systemName: "textformat.size")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text("Text size")
                .font(.system(size: 13))
            Spacer()
            stepButton("minus", enabled: fontSize > OverlaySurface.fontSizeRange.lowerBound) { fontSize -= 1 }
            Text("\(Int(fontSize)) pt")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .frame(minWidth: 38)
            stepButton("plus", enabled: fontSize < OverlaySurface.fontSizeRange.upperBound) { fontSize += 1 }
        }
    }

    private func stepButton(_ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.primary.opacity(0.08)))
        }
        .buttonStyle(.overlayPress)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(icon == "plus" ? "Larger text" : "Smaller text")
    }
}
