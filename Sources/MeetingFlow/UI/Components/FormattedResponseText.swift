import AppKit
import SwiftUI
import MeetingFlowCore

struct FormattedResponseText: View {
    let text: String
    let fontSize: CGFloat
    /// Regular, like any text meant to be read: medium on a translucent
    /// overlay made every answer look bold.
    var weight: Font.Weight = .regular
    /// Tint the line to say first and the example, so a finished answer can be
    /// read at a glance. Off while text streams: highlights must not jump.
    var highlightsKeyLines = false
    @AppStorage(OverlayLayoutStyle.defaultsKey) private var layoutRaw = OverlayLayoutStyle.classic.rawValue

    var body: some View {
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
        Self.attributedAnswer(text, highlightsKeyLines: highlightsKeyLines,
                              underlinesLead: OverlayLayoutStyle.resolve(layoutRaw) == .refined)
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
           let end = try? NSRegularExpression(pattern: #"[.!?][»”’"')\]]*(?=\s|$)|\n"#),
           let match = end.firstMatch(in: plain, range: NSRange(trimmedStart..., in: plain)),
           let stop = Range(match.range, in: plain) {
            let upper = plain[stop] == "\n" ? stop.lowerBound : stop.upperBound
            let sentence = trimmedStart..<upper
            let rest = plain[upper...].trimmingCharacters(in: .whitespacesAndNewlines)
            if plain[sentence].count <= 220, rest.count >= 40 { lead = sentence }
        }
        var example: Range<String.Index>?
        let examplePattern = #"(?:^|(?<=[.!?][»”’"')\]]?\s))(?:•\s)?((?:for example|for instance|one example|as an example|a good example|to give an example)\b[^\n]*?[.!?][»”’"')\]]*)(?=\s|$)"#
        // The first match that is not the lead: an answer that opens with
        // "One example is…" has its real example further on.
        if let regex = try? NSRegularExpression(pattern: examplePattern, options: [.caseInsensitive, .anchorsMatchLines]) {
            example = regex.matches(in: plain, range: full).lazy
                .compactMap { Range($0.range(at: 1), in: plain) }
                .first { range in plain[range].count <= 320 && (lead.map { !$0.overlaps(range) } ?? true) }
        }
        return (lead, example)
    }

    static func highlightKeyLines(in attributed: inout AttributedString, underlinesLead: Bool = false) {
        let plain = String(attributed.characters)
        // The line to say first stays at full brightness and the rest steps
        // back one level, like a primary and secondary label. No tint (blue
        // and green on top of the cues read as three colours) and no weight
        // (a semibold sentence made the whole answer look heavy).
        guard let range = keyLineRanges(in: plain).lead,
              let lower = AttributedString.Index(range.lowerBound, within: attributed),
              let upper = AttributedString.Index(range.upperBound, within: attributed) else { return }
        // 0.86, not lower: on a translucent overlay over a busy call window,
        // the body must still read in one glance.
        attributed[attributed.startIndex..<lower].foregroundColor = Color.primary.opacity(0.86)
        attributed[upper..<attributed.endIndex].foregroundColor = Color.primary.opacity(0.86)
        // Refined layout: the line to say first sits in a soft box and is
        // semibold, as in the reference design.
        if underlinesLead {
            attributed[lower..<upper].backgroundColor = Color(red: 0.56, green: 0.70, blue: 1.0).opacity(0.30)
            attributed[lower..<upper].foregroundColor = Color.white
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
        enlargeLeadLine(in: &result, size: size)
        return result
    }

    /// How much larger the bold opening line reads than the body.
    static let leadLineBoost: CGFloat = 2

    /// The bold opening line (see `emphasizeLeadLine`) is the one line to say
    /// first, so it is the largest text on the panel and is read in one glance.
    /// Only a first line that is bold from end to end: a fill-in cue inside it
    /// or a plain paragraph stays at body size.
    static func enlargeLeadLine(in attributed: inout AttributedString, size: CGFloat) {
        let plain = String(attributed.characters)
        guard let lineBreak = plain.firstIndex(of: "\n"),
              lineBreak > plain.startIndex,
              let upper = AttributedString.Index(lineBreak, within: attributed) else { return }
        let range = attributed.startIndex..<upper
        let isBold = attributed[range].runs.allSatisfy {
            $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
        }
        guard isBold else { return }
        attributed[range].font = Font.system(size: size + leadLineBoost, weight: .semibold)
    }

    /// Answer text as styled runs, one bullet per line.
    ///
    /// Parsed inline-only: full Markdown turns "- item" lines into list blocks,
    /// and SwiftUI `Text` renders blocks back to back with no line break and no
    /// marker, so a bulleted answer arrived as one run-on paragraph. Bullets are
    /// therefore kept as literal "•" lines, and a bullet the model wrote in the
    /// middle of a line ("…customers. • Being a role model…") is moved onto its
    /// own line. Bold and italics still render.
    static func attributedAnswer(_ text: String, highlightsKeyLines: Bool = false, underlinesLead: Bool = false) -> AttributedString? {
        guard var attributed = try? AttributedString(
            markdown: displayLines(text),
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else { return nil }
        emphasizeLeadLine(in: &attributed)
        if highlightsKeyLines { highlightKeyLines(in: &attributed, underlinesLead: underlinesLead) }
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
    /// real answer in its place. A soft warm tone at body weight: the guillemets
    /// already say "fill this in", so the colour only has to be noticeable. Vivid
    /// orange on an orange box, and later a dotted underline (read as a spelling
    /// error), both pulled the eye off the words that are actually said.
    /// Strength of the wash behind a fill-in cue: about 1.5:1 against a dark
    /// overlay and 1.4:1 against a light one, with the words still above 10:1.
    /// Windows uses the same value (FormattedResponseText.CueWashAlpha).
    static let cueWashOpacity: Double = 0.30

    static func highlightFillInCues(in attributed: inout AttributedString) {
        let plain = String(attributed.characters)
        guard plain.contains("«"),
              let cue = try? NSRegularExpression(pattern: "«[^»\\n]+»") else { return }
        for match in cue.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
            guard let range = Range(match.range, in: plain),
                  let lower = AttributedString.Index(range.lowerBound, within: attributed),
                  let upper = AttributedString.Index(range.upperBound, within: attributed) else { continue }
            attributed[lower..<upper].inlinePresentationIntent = nil
            // The words stay full-strength answer-coloured: a sentence with three
            // orange phrases read as more colour than text. A warm wash marks the
            // spot, and only the guillemets carry the brand colour. The wash is
            // `cueWashOpacity`: at 0.08 it measured 1.09:1 against the overlay,
            // which is no highlight at all (dark and light alike).
            attributed[lower..<upper].foregroundColor = Color.primary
            attributed[lower..<upper].backgroundColor = Color.brandOrange.opacity(Self.cueWashOpacity)
            let open = attributed.index(afterCharacter: lower)
            let close = attributed.index(beforeCharacter: upper)
            // Full strength and semibold. At 0.7 opacity the thin guillemets
            // rendered a dull tan (measured #B1774D: 5.3:1 against 12.6:1 for
            // the answer text), so the one mark that says "fill this in" was the
            // dimmest thing on the line. Semibold reaches `withEmphasisFonts`.
            for bracket in [lower..<open, close..<upper] {
                attributed[bracket].foregroundColor = Color.brandOrangeSoft
                attributed[bracket].inlinePresentationIntent = .stronglyEmphasized
            }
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
