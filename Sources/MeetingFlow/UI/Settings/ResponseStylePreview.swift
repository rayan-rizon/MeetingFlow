import SwiftUI
import MeetingFlowCore

/// A worked example that changes as Format, Tone, Length and "Sound like a
/// person" change, so each choice is something you can see.
///
/// Laid out as the thing it stands for: someone asks, you say. Two labelled
/// turns, then what the answer costs to say out loud. The earlier version
/// repeated the settings as chips and showed one grey paragraph; nothing said
/// what the box was or what to look at.
struct ResponseStylePreview: View {
    let profile: UserProfile

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let sample = MeetingFlowCore.answerPreferencePreview(profile: profile.toRust())

        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Preview")
                    .font(.system(size: 15, weight: .semibold))
                (Text("Example: ").foregroundStyle(Color.settingsSecondary)
                    + Text("“\(sample.question)”").foregroundStyle(Color.primary.opacity(0.85)))
                    .font(.system(size: 12.5))
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Shown as plain text: the preview answer is a few sentences, and
            // marking only the first one read as half a sentence.
            FormattedResponseText(text: sample.answer, fontSize: 15, highlightsKeyLines: false)
                .lineSpacing(5)
                .help(sample.details)
                .id(sample.answer)
                .transition(.opacity)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(colorScheme == .dark ? Color.black.opacity(0.22) : Color.primary.opacity(0.04))
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: [Color.white.opacity(0.05), .clear],
                                         startPoint: .top, endPoint: .init(x: 0.5, y: 0.4)))
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: sample.answer)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Example answer, not your personal history: \(sample.answer)")
    }
}
