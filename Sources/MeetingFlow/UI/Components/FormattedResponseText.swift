import AppKit
import SwiftUI
#if canImport(MeetingFlowCore)
import MeetingFlowCore
#endif

struct FormattedResponseText: View {
    let text: String
    let fontSize: CGFloat
    /// Regular, like any text meant to be read: medium on a translucent
    /// overlay made every answer look bold.
    var weight: Font.Weight = .regular
    /// Tint the line to say first and the example, so a finished answer can be
    /// read at a glance. Off while text streams: highlights must not jump.
    var highlightsKeyLines = false

    var body: some View {
        #if canImport(MeetingFlowCore)
        // A design answer ends with a Mermaid block: the prose is shown as text
        // and the block as a drawn diagram (or a placeholder while it streams).
        let split = text.contains("```") ? splitAnswerDiagram(text: text) : nil
        VStack(alignment: .leading, spacing: 10) {
            prose(split?.prose ?? text)
            if let diagram = split?.diagram {
                AnswerDiagramView(diagram: diagram, fontSize: max(fontSize - 2, 10))
            } else if split?.drawing == true {
                Label("Drawing diagram…", systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: max(fontSize - 2, 10)))
                    .foregroundStyle(.secondary)
            }
        }
        #else
        prose(text)
        #endif
    }

    private func prose(_ text: String) -> some View {
        Group {
            if let attributed = parsedMarkdown(text) {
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

    private func parsedMarkdown(_ text: String) -> AttributedString? {
        Self.attributedAnswer(text, highlightsKeyLines: highlightsKeyLines)
            .map { Self.withEmphasisFonts($0, size: fontSize, weight: weight) }
    }

    /// The opening sentence (what to say first) and the first example
    /// sentence, as ranges in `plain`. Nil when there is nothing worth marking:
    /// a one-sentence answer is all "key line".
    static func keyLineRanges(in plain: String) -> (lead: Range<String.Index>?, example: Range<String.Index>?) {
        let full = NSRange(plain.startIndex..., in: plain)
        var lead: Range<String.Index>?
        let trimmedStart = plain.firstIndex(where: { !$0.isWhitespace }) ?? plain.startIndex
        if !plain[trimmedStart...].hasPrefix("•"),
           let end = try? NSRegularExpression(pattern: #"[.!?](?=\s|$)|\n"#),
           let match = end.firstMatch(in: plain, range: NSRange(trimmedStart..., in: plain)),
           let stop = Range(match.range, in: plain) {
            let upper = plain[stop] == "\n" ? stop.lowerBound : stop.upperBound
            let sentence = trimmedStart..<upper
            let rest = plain[upper...].trimmingCharacters(in: .whitespacesAndNewlines)
            if plain[sentence].count <= 220, rest.count >= 40 { lead = sentence }
        }
        var example: Range<String.Index>?
        let examplePattern = #"(?:^|(?<=[.!?]\s))(?:•\s)?((?:for example|for instance|one example|as an example|a good example|to give an example)\b[^\n]*?[.!?])(?=\s|$)"#
        // The first match that is not the lead: an answer that opens with
        // "One example is…" has its real example further on.
        if let regex = try? NSRegularExpression(pattern: examplePattern, options: [.caseInsensitive, .anchorsMatchLines]) {
            example = regex.matches(in: plain, range: full).lazy
                .compactMap { Range($0.range(at: 1), in: plain) }
                .first { range in plain[range].count <= 320 && (lead.map { !$0.overlaps(range) } ?? true) }
        }
        return (lead, example)
    }

    static func highlightKeyLines(in attributed: inout AttributedString) {
        let plain = String(attributed.characters)
        let ranges = keyLineRanges(in: plain)
        for (range, tone) in [(ranges.lead, KeyLineTone.lead), (ranges.example, KeyLineTone.example)] {
            guard let range,
                  let lower = AttributedString.Index(range.lowerBound, within: attributed),
                  let upper = AttributedString.Index(range.upperBound, within: attributed) else { continue }
            // Tinted text on the faintest wash. A strong fill (0.32) lowered
            // the contrast of the very words it marked, and an underline read
            // as a link and cluttered every line; soft colour alone is enough
            // to find the line at a glance.
            attributed[lower..<upper].foregroundColor = tone.text
            attributed[lower..<upper].backgroundColor = tone.wash
        }
    }

    /// Pale on the dark overlay, deeper on a light one, so the marked line
    /// keeps the same contrast as the rest of the answer.
    enum KeyLineTone {
        case lead, example

        var text: Color {
            switch self {
            case .lead: Self.adaptive(dark: NSColor(red: 0.66, green: 0.84, blue: 1.00, alpha: 1),
                                      light: NSColor(red: 0.07, green: 0.34, blue: 0.68, alpha: 1))
            case .example: Self.adaptive(dark: NSColor(red: 0.66, green: 0.92, blue: 0.76, alpha: 1),
                                         light: NSColor(red: 0.07, green: 0.45, blue: 0.24, alpha: 1))
            }
        }

        var wash: Color {
            switch self {
            case .lead: Color(red: 0.40, green: 0.65, blue: 1.00).opacity(0.08)
            case .example: Color(red: 0.35, green: 0.85, blue: 0.55).opacity(0.08)
            }
        }

        private static func adaptive(dark: NSColor, light: NSColor) -> Color {
            Color(nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            })
        }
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
            // Semibold, not bold: emphasis that still reads as body text.
            var font = Font.system(size: size, weight: strong ? .semibold : weight, design: .default)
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
    static func attributedAnswer(_ text: String, highlightsKeyLines: Bool = false) -> AttributedString? {
        guard var attributed = try? AttributedString(
            markdown: displayLines(text),
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else { return nil }
        emphasizeLeadLine(in: &attributed)
        if highlightsKeyLines { highlightKeyLines(in: &attributed) }
        // Last, so a fill-in cue inside a key line keeps its own warning colour.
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
            // A hyphen bullet run on after a sentence ("…servers. - Each request…").
            .replacingOccurrences(of: #"(?<=[.!?:])[ \t]+[-*][ \t]+(?=[A-Z])"#, with: "\n• ", options: .regularExpression)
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
