import SwiftUI
import MeetingFlowCore

// MARK: - InstantText

/// Displays text instantly without animation. Live partial transcripts must
/// reflect the recognizer's latest hypothesis without introducing UI lag.
@MainActor
struct InstantText: View {
    let text: String
    var fontSize: CGFloat = 13
    var weight: Font.Weight = .medium
    var multilineAlignment: TextAlignment = .leading

    var body: some View {
        Text(text)
            .animation(nil, value: text)
            .font(.system(size: fontSize, weight: weight, design: .rounded))
            .textSelection(.enabled)
            .multilineTextAlignment(multilineAlignment)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - StreamingTextView

/// Renders each SSE chunk as soon as it reaches the app. There is deliberately
/// no client-side word throttle: provider/network streaming is the pacing source.
@MainActor
struct StreamingTextView: View {
    let text: String
    let isStreaming: Bool
    var fontSize: CGFloat = 13
    var weight: Font.Weight = .regular

    var body: some View {
        if isStreaming {
            // A design answer ends with a Mermaid block. Streamed as text it
            // showed `flowchart LR A[...] --> B` until the answer finished and
            // the drawn diagram replaced it, so only the prose is streamed and
            // the block is a placeholder until it closes.
            let split = text.contains("`") ? splitAnswerDiagram(text: text) : nil
            VStack(alignment: .leading, spacing: 10) {
                // The caret is concatenated into the same `Text` as the answer, not
                // placed beside it in an HStack. As a sibling it was laid out against
                // the *whole* block's last baseline, so every arriving chunk that
                // rewrapped the paragraph sent it skating around the panel.
                StreamingTextWithCaret(
                    attributed: streamingAttributed(for: split?.prose ?? text),
                    fontSize: fontSize
                )
                if let diagram = split?.diagram {
                    AnswerDiagramView(diagram: diagram, fontSize: max(fontSize - 2, 10))
                } else if split?.drawing == true {
                    Label("Drawing diagram…", systemImage: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: max(fontSize - 2, 10)))
                        .foregroundStyle(.secondary)
                }
            }
            // The finished answer replaces the streamed one in place. A fade
            // here dimmed the whole answer for a moment as it completed.
            .transition(.identity)
        } else {
            FormattedResponseText(text: text, fontSize: fontSize)
                .transition(.identity)
        }
    }

    private func streamingAttributed(for prose: String) -> AttributedString {
        let sanitized = Self.sanitizeStreamingMarkdown(prose)
        let attributed = FormattedResponseText.attributedAnswer(sanitized) ?? AttributedString(prose)
        return FormattedResponseText.withEmphasisFonts(attributed, size: fontSize, weight: .regular)
    }

    /// Closes incomplete Markdown delimiters so partial chunks remain readable.
    static func sanitizeStreamingMarkdown(_ text: String) -> String {
        var result = text

        if result == "-" || result.hasSuffix("\n-") {
            result += " "
        }

        let boldCount = result.components(separatedBy: "**").count - 1
        if boldCount % 2 != 0 {
            result += "**"
        }

        let withoutBold = result.replacingOccurrences(of: "**", with: "")
        let italicCount = withoutBold.filter { $0 == "*" }.count
        if italicCount % 2 != 0 {
            result += "*"
        }

        return result
    }
}

/// Streaming answer text with a terminal-style caret at the end of the last word.
///
/// The blink is driven by `TimelineView`, not by an animation — the same fix
/// already applied to the live transcript caret. `withAnimation(.repeatForever)`
/// opens a transaction that never closes, so SwiftUI interpolates *every*
/// subsequent change in the view with it: here that meant each streamed chunk
/// crossfaded in and the caret drifted continuously instead of blinking in place.
/// A timeline just re-renders; nothing is animated.
private struct StreamingTextWithCaret: View {
    let attributed: AttributedString
    let fontSize: CGFloat

    private static let blinkPeriod: TimeInterval = 1.0

    /// Newly streamed words resolve in (see `TextArrivalTracker`); they are laid
    /// out and readable the frame they arrive.
    @State private var arrivals = TextArrivalTracker()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let segments = arrivals.update(String(attributed.characters))
        let schedule = RevealTimelineSchedule(
            denseUntil: arrivals.revealingUntil,
            idlePeriod: Self.blinkPeriod / 2
        )
        TimelineView(schedule) { context in
            let isCaretVisible = Int(
                context.date.timeIntervalSinceReferenceDate / (Self.blinkPeriod / 2)
            ).isMultiple(of: 2)

            RevealText.render(
                (
                    RevealText.build(attributed, segments: segments)
                        .font(.system(size: fontSize, weight: .regular, design: .default))
                        .foregroundColor(.primary.opacity(0.95))
                    + Text("\u{258C}")
                        .font(.system(size: fontSize - 1, weight: .light))
                        .foregroundColor(Color.statusInfo.opacity(isCaretVisible ? 0.85 : 0))
                ),
                now: context.date,
                reduceMotion: reduceMotion
            )
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
