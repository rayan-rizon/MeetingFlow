import Foundation

extension ResponseQualityValidator {
    /// Rejects numeric facts that contradict the user's profile context.
    ///
    /// Profile context is authoritative for exact metrics. Percentages,
    /// multipliers, and duration facts in a response must be grounded in that
    /// context. Metric questions also require at least one matching fact.
    public static func hasProfileFactConflict(
        responseText: String,
        question: String,
        profile: UserProfile
    ) -> Bool {
        // A resume is just as authoritative as the profile's additional notes.
        // Job descriptions describe the target role, not the candidate, so they
        // must never become a source of personal claims.
        let authoritativeContext = [profile.resumeText, profile.extraContext]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")
        let contextPercentages = percentageValues(in: authoritativeContext)
        let contextMultipliers = multiplierValues(in: authoritativeContext)
        let contextNumericFacts = numericFacts(in: authoritativeContext)
        guard !contextPercentages.isEmpty || !contextMultipliers.isEmpty || !contextNumericFacts.isEmpty else {
            return false
        }

        let responsePercentages = percentageValues(in: responseText)
        if responsePercentages.contains(where: { !contextPercentages.contains($0) }) {
            return true
        }

        let responseMultipliers = multiplierValues(in: responseText)
        if responseMultipliers.contains(where: { !contextMultipliers.contains($0) }) {
            return true
        }

        let asksForMetric = metricCueWords.contains { question.lowercased().contains($0) }
        let responseNumericFacts = numericFacts(in: responseText)
        if asksForMetric {
            if responseNumericFacts.contains(where: { !contextNumericFacts.contains($0) }) {
                return true
            }
        }

        let hasMatchingPercentage = responsePercentages.contains(where: contextPercentages.contains)
        let hasMatchingMultiplier = responseMultipliers.contains(where: contextMultipliers.contains)
        let hasMatchingNumericFact = responseNumericFacts.contains(where: contextNumericFacts.contains)
        return asksForMetric && !hasMatchingPercentage && !hasMatchingMultiplier && !hasMatchingNumericFact
    }

    private static let metricCueWords = [
        "quantify", "percentage", "percent", "metric", "metrics", "result", "results",
        "performance", "improvement", "improved", "latency", "impact", "outcome",
        "reduced", "increase", "decrease", "revenue", "conversion"
    ]

    private static func percentageValues(in text: String) -> Set<String> {
        let pattern = #"(?:^|[^A-Za-z0-9])([0-9]+(?:\.[0-9]+)?)\s*%"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)

        return Set(regex.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > 1,
                  let valueRange = Range(match.range(at: 1), in: text),
                  let value = Decimal(string: String(text[valueRange])) else {
                return nil
            }
            return NSDecimalNumber(decimal: value).stringValue
        })
    }

    private static func multiplierValues(in text: String) -> Set<String> {
        let pattern = #"(?:^|[^A-Za-z0-9])([0-9]+(?:\.[0-9]+)?)\s*x\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(text.startIndex..., in: text)

        return Set(regex.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > 1,
                  let valueRange = Range(match.range(at: 1), in: text),
                  let value = Decimal(string: String(text[valueRange])) else {
                return nil
            }
            return NSDecimalNumber(decimal: value).stringValue
        })
    }

    private static func numericFacts(in text: String) -> Set<String> {
        var facts = percentageValues(in: text).map { "\($0)%" }
        facts.append(contentsOf: multiplierValues(in: text).map { "\($0)x" })

        let digitUnitPattern = #"(?:^|[^A-Za-z0-9])([0-9]+(?:\.[0-9]+)?)\s*(milliseconds?|ms|seconds?|minutes?|hours?|days?|weeks?|months?|years?)\b"#
        if let regex = try? NSRegularExpression(pattern: digitUnitPattern, options: [.caseInsensitive]) {
            let range = NSRange(text.startIndex..., in: text)
            facts.append(contentsOf: regex.matches(in: text, range: range).compactMap { match in
                guard match.numberOfRanges > 2,
                      let numberRange = Range(match.range(at: 1), in: text),
                      let unitRange = Range(match.range(at: 2), in: text),
                      let number = Decimal(string: String(text[numberRange])) else {
                    return nil
                }
                return "\(NSDecimalNumber(decimal: number).stringValue) \(canonicalUnit(String(text[unitRange])))"
            })
        }

        let wordUnitPattern = #"(?i)(?:^|[^A-Za-z0-9])(one|two|three|four|five|six|seven|eight|nine|ten)\s+(hours?|days?|weeks?|months?|years?)\b"#
        if let regex = try? NSRegularExpression(pattern: wordUnitPattern, options: []) {
            let range = NSRange(text.startIndex..., in: text)
            facts.append(contentsOf: regex.matches(in: text, range: range).compactMap { match in
                guard match.numberOfRanges > 2,
                      let numberRange = Range(match.range(at: 1), in: text),
                      let unitRange = Range(match.range(at: 2), in: text) else {
                    return nil
                }
                let number = ["one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7", "eight": "8", "nine": "9", "ten": "10"][String(text[numberRange]).lowercased()]!
                return "\(number) \(canonicalUnit(String(text[unitRange])))"
            })
        }

        return Set(facts)
    }

    private static func canonicalUnit(_ rawUnit: String) -> String {
        let unit = rawUnit.lowercased()
        switch unit {
        case "ms", "millisecond", "milliseconds": return "millisecond"
        case "second", "seconds": return "second"
        case "minute", "minutes": return "minute"
        case "hour", "hours": return "hour"
        case "day", "days": return "day"
        case "week", "weeks": return "week"
        case "month", "months": return "month"
        case "year", "years": return "year"
        default: return unit
        }
    }
}
