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
        do {
            return try AttributedString(markdown: normalizedMarkdown)
        } catch {
            return nil
        }
    }

    private var normalizedMarkdown: String {
        text
            .components(separatedBy: .newlines)
            .map { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("• ") else { return line }

                let indent = line.prefix { $0 == " " || $0 == "\t" }
                return "\(indent)- \(trimmed.dropFirst(2))"
            }
            .joined(separator: "\n")
    }
}