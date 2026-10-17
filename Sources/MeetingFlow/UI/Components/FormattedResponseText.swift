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
        Self.attributedAnswer(text).map { Self.withEmphasisFonts($0, size: fontSize, weight: weight) }
    }

    /// Gives bold and italic runs a font of their own.
    ///
    /// The `.font(...weight:)` applied to the whole `Text` wins over a run's
    /// presentation intent, so **bold** — the model's own and the lead line —
    /// rendered at the body weight. A run-level font is not overridden.
    static func withEmphasisFonts(_ attributed: AttributedString, size: CGFloat, weight: Font.Weight) -> AttributedString {
        var result = attributed
        for run in attributed.runs {
            guard let intent = run.inlinePresentationIntent else { continue }
            let strong = intent.contains(.stronglyEmphasized)
            let italic = intent.contains(.emphasized)
            guard strong || italic else { continue }
            var font = Font.system(size: size, weight: strong ? .bold : weight, design: .default)
            if italic { font = font.italic() }
            result[run.range].font = font
        }
        return result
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
        guard var attributed = try? AttributedString(
            markdown: displayLines(text),
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else { return nil }
        emphasizeLeadLine(in: &attributed)
        highlightFillInCues(in: &attributed)
        return attributed
    }

    /// Bolds a short opening line that stands on its own ("Start with impact
    /// and containment."), so the gist can be read in one glance before the
    /// detail below it.
    ///
    /// Only once the line is finished (a newline follows it): while it streams
    /// it stays regular, so it never flips weight as its length crosses the cap.
    /// A line the model already styled, or a bullet, is left alone.
    static func emphasizeLeadLine(in attributed: inout AttributedString) {
        let plain = String(attributed.characters)
        guard let breakIndex = plain.firstIndex(of: "\n") else { return }
        let lead = plain[..<breakIndex].trimmingCharacters(in: .whitespaces)
        guard !lead.isEmpty, lead.count <= 120, !lead.hasPrefix("•"),
              plain[breakIndex...].contains(where: { !$0.isWhitespace }),
              let upper = AttributedString.Index(breakIndex, within: attributed) else { return }
        let range = attributed.startIndex..<upper
        guard !attributed[range].runs.contains(where: { $0.inlinePresentationIntent != nil }) else { return }
        attributed[range].inlinePresentationIntent = .stronglyEmphasized
    }

    /// A «your name» cue marks a fact the app does not know: the speaker says the
    /// real answer in its place. Colour it so it cannot be read out by mistake.
    static func highlightFillInCues(in attributed: inout AttributedString) {
        let plain = String(attributed.characters)
        guard plain.contains("«"),
              let cue = try? NSRegularExpression(pattern: "«[^»\\n]+»") else { return }
        for match in cue.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
            guard let range = Range(match.range, in: plain),
                  let lower = AttributedString.Index(range.lowerBound, within: attributed),
                  let upper = AttributedString.Index(range.upperBound, within: attributed) else { continue }
            attributed[lower..<upper].foregroundColor = Color.brandOrange
            attributed[lower..<upper].backgroundColor = Color.brandOrange.opacity(0.16)
        }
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
