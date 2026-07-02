import Foundation

struct ResponseAlternativeParser {
    let response: String
    var minimumLength = 20

    func validated() -> [String] {
        parse().reduce(into: [String]()) { validated, alternative in
            guard alternative.count >= minimumLength else { return }
            let isDuplicate = validated.contains { existing in
                overlapRatio(between: existing, and: alternative) > 0.90
            }
            if !isDuplicate {
                validated.append(alternative)
            }
        }
    }

    func parse() -> [String] {
        let separated = dashSeparatedAlternatives()
        if separated.count >= 2 { return separated }

        let legacy = legacyAlternatives()
        if !legacy.isEmpty { return legacy }

        let trimmed = response.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? [] : [trimmed]
    }

    private func dashSeparatedAlternatives() -> [String] {
        var sawSeparator = false
        var results: [String] = []
        var currentChunk: [String] = []

        for line in response.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces) == "---" {
                sawSeparator = true
                appendCurrentChunk(&currentChunk, to: &results)
            } else {
                currentChunk.append(line)
            }
        }

        appendCurrentChunk(&currentChunk, to: &results)
        return sawSeparator ? results : []
    }

    private func legacyAlternatives() -> [String] {
        var results: [String] = []
        var currentAnswer = ""

        for line in response.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("A1:") || trimmed.hasPrefix("A2:") {
                appendAnswer(&currentAnswer, to: &results)
                currentAnswer = String(trimmed.dropFirst(3))
            } else if !currentAnswer.isEmpty {
                currentAnswer += "\n" + line
            }
        }

        appendAnswer(&currentAnswer, to: &results)
        return results
    }

    private func appendCurrentChunk(_ chunk: inout [String], to results: inout [String]) {
        let text = chunk.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            results.append(text)
        }
        chunk = []
    }

    private func appendAnswer(_ answer: inout String, to results: inout [String]) {
        let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            results.append(text)
        }
        answer = ""
    }

    private func overlapRatio(between first: String, and second: String) -> Double {
        let shorter = min(first.count, second.count)
        let longer = max(first.count, second.count)
        guard longer > 0 else { return 1.0 }

        let commonPrefix = first.commonPrefix(with: second).count
        let commonSuffix = String(first.reversed()).commonPrefix(with: String(second.reversed())).count
        let overlap = min(commonPrefix + commonSuffix, shorter)
        return Double(overlap) / Double(longer)
    }
}
