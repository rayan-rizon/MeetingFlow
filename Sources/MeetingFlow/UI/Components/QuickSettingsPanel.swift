import AppKit
import SwiftUI

/// The few settings worth changing mid-meeting, one click from the composer:
/// when to answer, which AI model answers, how see-through the overlay is and
/// how big its text is. Hiding it from screen sharing is a Settings choice,
/// not a mid-meeting one. Everything else lives in
/// Settings; showing it all here made a quick change a hunt. The overlay sits
/// right behind the popover, so opacity and text size preview live.
struct QuickSettingsPanel: View {
    @AppStorage(ReplyMode.defaultsKey) private var modeRaw = ReplyMode.questions.rawValue
    @AppStorage("selectedModel") private var selectedModel = AppConfig.primaryAIModel.rawValue
    @ObservedObject private var subscription = SubscriptionService.shared
    @AppStorage("overlayOpacity") private var overlayOpacity = OverlaySurface.defaultOpacity
    @AppStorage("transcriptFontSize") private var fontSize = OverlaySurface.defaultFontSize

    private var mode: ReplyMode { ReplyMode(rawValue: modeRaw) ?? .questions }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            section("When to answer") {
                VStack(spacing: 0) {
                    ForEach(ReplyMode.allCases) { option in modeRow(option) }
                }
            }

            Divider()

            section("AI model") { modelPicker }

            Divider()

            section("Overlay") {
                labelled("Overlay size") { OverlaySizePicker() }
                labelled("Overlay appearance") { OverlayAppearancePicker() }
                opacityControl
                fontSizeControl
            }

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
        .padding(12)
        .frame(width: 280)
    }

    // MARK: Pieces

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .tracking(0.8)
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func labelled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 13))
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
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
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

    /// The same list, labels and plan locks as Settings › AI Intelligence.
    private var modelPicker: some View {
        PillPicker(
            options: AIModel.selectable.map(\.rawValue),
            selection: modelBinding,
            title: { raw in
                guard let model = AIModel.selectable.first(where: { $0.rawValue == raw }) else { return raw }
                return isSelectable(model) ? model.displayName
                    : (model.isPremium ? "\(model.displayName) (Premium)" : "\(model.displayName) (Locked)")
            },
            width: 256,
            accessibilityName: "Answer model",
            isSelectable: { raw in
                guard let model = AIModel.selectable.first(where: { $0.rawValue == raw }) else { return true }
                return isSelectable(model)
            }
        )
    }

    private func isSelectable(_ model: AIModel) -> Bool {
        // Before the plan loads, every option is shown as available.
        subscription.currentPlan == nil || subscription.isModelAllowed(model)
    }

    private var modelBinding: Binding<String> {
        Binding(
            get: { subscription.clampModelRawValue(selectedModel) },
            set: { newValue in
                let clamped = subscription.clampModelRawValue(newValue)
                selectedModel = clamped
                Task { await AdaptiveModelSelector.shared.setUserPreference(subscription.effectiveModel(from: clamped)) }
            }
        )
    }

    /// One row: label, slider, value. The slider's two ends speak for
    /// themselves, so the "See-through / Solid" caption row is gone.
    private var opacityControl: some View {
        HStack(spacing: 10) {
            Image(systemName: "circle.lefthalf.filled")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text("Opacity")
                .font(.system(size: 13))
            Slider(value: $overlayOpacity, in: OverlaySurface.opacityRange, step: 0.05)
                .controlSize(.mini)
                .accessibilityLabel("Overlay opacity")
                .accessibilityValue("\(Int(overlayOpacity * 100)) percent")
            Text("\(Int((overlayOpacity * 100).rounded()))%")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .frame(minWidth: 34, alignment: .trailing)
        }
        .help("Lower is more see-through")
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
