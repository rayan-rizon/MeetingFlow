import Foundation

struct ResponseCompletedStream {
    let fullText: String
    let finishedCleanly: Bool
}

struct ResponsePreviewText {
    let rawValue: String

    var trimmed: String {
        rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct ResponseStreamingPreviewRequest {
    let text: ResponsePreviewText
    let question: String
    let expectedLanguage: String?
    let policy: AdaptiveResponsePolicy
}

private struct ResponsePreviewLine {
    let rawValue: String

    var indent: Substring {
        rawValue.prefix { $0 == " " || $0 == "\t" }
    }

    var trimmed: String {
        rawValue.trimmingCharacters(in: .whitespaces)
    }
}

enum ResponseStreamingPreviewPolicy {
    nonisolated static func shouldAcceptCompletedStream(_ stream: ResponseCompletedStream) -> Bool {
        let trimmed = stream.fullText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if stream.finishedCleanly { return true }

        let wordCount = trimmed.split(whereSeparator: { $0.isWhitespace }).count
        return wordCount >= 12 && hasTerminalEnding(ResponsePreviewText(rawValue: trimmed))
    }

    nonisolated static func hasTerminalEnding(_ text: ResponsePreviewText) -> Bool {
        let trimmed = text.trimmed
        guard let last = trimmed.last else { return false }
        // "»" closes a drafted-answer mark like a closing quote: ".»" is a finished sentence.
        // Every script's full stop ends a sentence: the danda "।" "॥" (Bengali, Hindi),
        // "。" "！" "？" (Chinese, Japanese) and "؟" "۔" (Arabic, Urdu).
        let terminalCharacters: Set<Character> = [
            ".", "!", "?", ")", "]", "}", "\"", "'", "»", "”", "’",
            "।", "॥", "。", "！", "？", "．", "؟", "۔",
        ]
        return terminalCharacters.contains(last)
    }

    nonisolated static func shouldRenderStreamingPreview(_ text: ResponsePreviewText) -> Bool {
        let trimmed = text.trimmed
        guard !trimmed.isEmpty else { return false }

        let compact = trimmed.replacingOccurrences(of: " ", with: "")
        let knownArtifacts: Set<String> = ["\"\"", "(\"\")", "“”", "('')", "''"]
        if knownArtifacts.contains(compact) {
            return false
        }

        if trimmed.rangeOfCharacter(from: .alphanumerics) != nil {
            return true
        }

        let exclusions: Set<String> = ["...", "---", "==="]
        let meaningfulScalars = trimmed.split(whereSeparator: { $0.isWhitespace })
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
            .filter { $0.count >= 3 && !exclusions.contains($0) }
        return !meaningfulScalars.isEmpty || trimmed.count >= 6
    }

    nonisolated static func shouldDisplayStreamingPreview(_ request: ResponseStreamingPreviewRequest) -> Bool {
        let trimmed = request.text.trimmed
        guard shouldRenderStreamingPreview(request.text) else { return false }

        let wordCount = trimmed.split(whereSeparator: { $0.isWhitespace }).count
        return shouldDisplayMicroPreview(request.text, policy: request.policy) &&
            shouldDisplayRelevantPreview(
                request,
                wordCount: wordCount,
            ) &&
            shouldDisplayShortPreview(request.text, wordCount: wordCount, policy: request.policy)
    }

    private nonisolated static func shouldDisplayMicroPreview(
        _ text: ResponsePreviewText,
        policy: AdaptiveResponsePolicy
    ) -> Bool {
        policy.band != .micro || hasTerminalEnding(text)
    }

    private nonisolated static func shouldDisplayRelevantPreview(
        _ request: ResponseStreamingPreviewRequest,
        wordCount: Int,
    ) -> Bool {
        guard wordCount <= 24 else { return true }
        if ResponseQualityValidator.isLikelyGenericOffTopic(
            request.text.trimmed,
            question: request.question,
            expectedLanguage: request.expectedLanguage
        ) {
            return false
        }
        return !isGenericAcknowledgementPreview(request)
    }

    private nonisolated static func shouldDisplayShortPreview(
        _ text: ResponsePreviewText,
        wordCount: Int,
        policy: AdaptiveResponsePolicy
    ) -> Bool {
        policy.band != .short || hasTerminalEnding(text) || wordCount >= 4
    }

    private nonisolated static func isGenericAcknowledgementPreview(_ request: ResponseStreamingPreviewRequest) -> Bool {
        let trimmed = request.text.trimmed
        let lowered = trimmed.lowercased()
        let genericOpeners = [
            "got it",
            "absolutely",
            "sure",
            "understood",
            "makes sense",
            "thanks",
            "thank you",
        ]
        guard genericOpeners.contains(where: { lowered.hasPrefix($0) }) else {
            return false
        }

        let questionWords = request.question
            .lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
        guard questionWords.count >= 8 else { return false }

        let stopWords: Set<String> = [
            "that", "this", "with", "have", "your", "you", "and", "the", "for", "are", "will",
            "would", "could", "should", "throughout",
        ]
        let promptKeywords = Set(questionWords.filter { $0.count >= 5 && !stopWords.contains($0) })
        guard !promptKeywords.isEmpty else { return true }

        return !promptKeywords.contains { lowered.contains($0) }
    }

    // Compiled once, not per call. `normalizedStreamingPreviewText` runs on
    // every throttled stream flush (~60/second) and again from the timeout
    // monitor twice a second, and `normalizedPreviewLine` runs once per line
    // within each of those. Building an `NSRegularExpression` compiles an ICU
    // pattern every time, which made the cost of rendering a preview scale with
    // the length of the answer — on the main actor, mid-stream.
    //
    // `static let` is lazily initialized exactly once with thread-safe
    // semantics, so these are safe to touch from any executor.

    /// Leading `-`/`•`/`*` bullet markers, preserving indentation via `$1`.
    private nonisolated static let leadingBulletRegex = try? NSRegularExpression(
        pattern: #"(?m)^(\s*)[\-\•\*]\s*(?=[A-Za-z"'“])"#
    )

    /// A `1. ` style ordered-list prefix anchored at the start of a line.
    private nonisolated static let orderedListPrefixRegex = try? NSRegularExpression(
        pattern: #"^[0-9]+\.\s+"#
    )

    nonisolated static func normalizedStreamingPreviewText(
        _ text: ResponsePreviewText, preserveFormatting: Bool = false
    ) -> String {
        guard !preserveFormatting else { return text.rawValue }
        var output = normalizedResponseText(text)

        if let leadingBulletRegex {
            let range = NSRange(output.startIndex..., in: output)
            output = leadingBulletRegex.stringByReplacingMatches(in: output, range: range, withTemplate: "$1")
        }

        output = output
            .components(separatedBy: .newlines)
            .map { normalizedPreviewLine(ResponsePreviewLine(rawValue: $0)) }
            .joined(separator: "\n")

        return output
    }

    private nonisolated static func normalizedPreviewLine(_ line: ResponsePreviewLine) -> String {
        let indent = line.indent
        let trimmed = line.trimmed

        if let strippedBullet = strippedBulletPrefix(from: trimmed) {
            return "\(indent)\(strippedBullet)"
        }

        if let orderedListPrefixRegex,
           let match = orderedListPrefixRegex.firstMatch(
               in: trimmed,
               range: NSRange(trimmed.startIndex..., in: trimmed)
           ),
           let range = Range(match.range, in: trimmed) {
            return "\(indent)\(trimmed[range.upperBound...])"
        }

        return line.rawValue
    }

    private nonisolated static func strippedBulletPrefix(from text: String) -> Substring? {
        let bulletPrefixes = ["- ", "* ", "• "]
        guard bulletPrefixes.contains(where: text.hasPrefix) else { return nil }
        return text.dropFirst(2)
    }

    nonisolated static func normalizedResponseText(
        _ text: ResponsePreviewText, preserveFormatting: Bool = false
    ) -> String {
        guard !preserveFormatting else { return text.rawValue }
        var output = text.rawValue

        let knownPrefixArtifacts = ["(\"\")", "\"\"", "“”", "('')", "''"]
        for artifact in knownPrefixArtifacts where output.hasPrefix(artifact) {
            output.removeFirst(artifact.count)
            while let first = output.first, first.isWhitespace || first.isNewline {
                output.removeFirst()
            }
        }

        output = output.replacingOccurrences(of: "**", with: "")
        output = output.replacingOccurrences(of: "__", with: "")

        return output
    }
}
