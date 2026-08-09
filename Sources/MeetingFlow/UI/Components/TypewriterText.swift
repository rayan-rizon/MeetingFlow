import SwiftUI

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
            HStack(alignment: .lastTextBaseline, spacing: 0) {
                streamingMarkdownText
                    .font(.system(size: fontSize, weight: .medium, design: .default))
                    .foregroundStyle(.primary.opacity(0.95))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)

                BlinkingCursor(fontSize: fontSize)
            }
            .transition(.opacity)
        } else {
            FormattedResponseText(text: text, fontSize: fontSize, weight: .medium)
                .transition(.opacity)
        }
    }

    private var streamingMarkdownText: Text {
        let sanitized = Self.sanitizeStreamingMarkdown(text)
        if let attributed = try? AttributedString(markdown: sanitized) {
            return Text(attributed)
        }
        return Text(text)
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

private struct BlinkingCursor: View {
    let fontSize: CGFloat
    @State private var visible = true

    var body: some View {
        Text("\u{258C}")
            .font(.system(size: fontSize - 1, weight: .light))
            .foregroundStyle(Color.blue.opacity(visible ? 0.85 : 0))
            .onAppear {
                withAnimation(
                    .easeInOut(duration: 0.5)
                        .repeatForever(autoreverses: true)
                ) {
                    visible = false
                }
            }
    }
}
