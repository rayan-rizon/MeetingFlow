import SwiftUI

struct FormattedResponseText: View {
    let text: String
    let fontSize: CGFloat
    var weight: Font.Weight = .medium

    var body: some View {
        Group {
            if let attributed = parsedMarkdown {
                Text(attributed)
            } else {
                Text(text)
            }
        }
        .font(.system(size: fontSize, weight: weight, design: .default))
        .foregroundStyle(.primary.opacity(0.95))
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var parsedMarkdown: AttributedString? {
        Self.attributedAnswer(text)
    }

    /// Answer text as styled runs, one bullet per line.
    ///
    /// Parsed inline-only: full Markdown turns "- item" lines into list blocks,
    /// and SwiftUI `Text` renders blocks back to back with no line break and no
    /// marker, so a bulleted answer arrived as one run-on paragraph. Bullets are
    /// therefore kept as literal "•" lines, and a bullet the model wrote in the
    /// middle of a line ("…customers. • Being a role model…") is moved onto its
    /// own line. Bold and italics still render.
    static func attributedAnswer(_ text: String) -> AttributedString? {
        try? AttributedString(
            markdown: displayLines(text),
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )
    }

    static func displayLines(_ text: String) -> String {
        text
            .replacingOccurrences(of: #"[ \t]+•[ \t]+"#, with: "\n• ", options: .regularExpression)
            .components(separatedBy: .newlines)
            .map { line in
                let indent = line.prefix { $0 == " " || $0 == "\t" }
                let trimmed = line.drop { $0 == " " || $0 == "\t" }
                for marker in ["• ", "- ", "* ", "•"] where trimmed.hasPrefix(marker) {
                    let item = trimmed.dropFirst(marker.count).drop { $0 == " " }
                    return "\(indent)• \(item)"
                }
                return line
            }
            .joined(separator: "\n")
    }
}
