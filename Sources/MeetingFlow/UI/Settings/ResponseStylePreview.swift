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

    /// Comfortable speaking pace, words per minute.
    private static let wordsPerMinute = 150.0

    var body: some View {
        let sample = MeetingFlowCore.answerPreferencePreview(profile: profile.toRust())
        let words = sample.answer.split { $0.isWhitespace || $0 == "•" }.count
        let seconds = max(1, Int((Double(words) / Self.wordsPerMinute * 60).rounded()))

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Example")
                    .font(.system(size: 13, weight: .semibold))
                Text("Changes as you adjust the settings")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.settingsSecondary)
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 5) {
                caption("They ask")
                Text(sample.question)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.primary.opacity(0.9))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 5) {
                caption("You'd say")
                FormattedResponseText(text: sample.answer, fontSize: 14, highlightsKeyLines: false)
                    .lineSpacing(4)
                    .help(sample.details)
                    .id(sample.answer)
                    .transition(.opacity)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            Text("\(words) words · about \(seconds) sec to say · an example, not your details")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Color.settingsSecondary)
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

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color.settingsSecondary)
    }
}
