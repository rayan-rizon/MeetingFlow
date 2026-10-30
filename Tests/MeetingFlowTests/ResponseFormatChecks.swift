import Foundation
@testable import MeetingFlow

/// Assertions for test suites: no production path reads these.

extension ResponseQualityValidator {
    /// Check if response uses bullet points when expected.
    public static func checkBulletPointCompliance(
        _ text: String,
        shouldUseBullets: Bool
    ) -> Bool {
        if !shouldUseBullets {
            return true
        }
        return responseContainsBullets(text)
    }

    /// Check markdown formatting compliance: bold, italic, headers.
    public static func checkMarkdownFormatting(_ text: String) -> Bool {
        hasMarkdownStructure(text) || text.count < 100
    }

    /// Advanced substance check: verify response contains specific content types.
    public static func checkResponseSubstance(
        _ text: String,
        expectedElements: [String]
    ) -> (hasElements: [Bool], allPresent: Bool) {
        let results = expectedElements.map { text.lowercased().contains($0.lowercased()) }
        return (results, results.allSatisfy { $0 })
    }

    /// Check if response demonstrates role-specific knowledge indicators.
    public static func checkRoleSpecificKnowledge(
        responseText: String,
        role: String
    ) -> Float {
        guard let roleKeywords = roleKnowledgeIndicators[role] else { return 0.5 }

        let textLower = responseText.lowercased()
        let matchCount = roleKeywords.filter { textLower.contains($0) }.count
        return min(1.0, Float(matchCount) / Float(roleKeywords.count))
    }

    private static func responseContainsBullets(_ text: String) -> Bool {
        let bulletPatterns = ["^\\s*[-•*]", "^\\s*[0-9]+\\."]
        return text.split(separator: "\n").contains { line in
            bulletPatterns.contains { pattern in
                guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
                let lineText = String(line)
                return regex.firstMatch(in: lineText, range: NSRange(lineText.startIndex..., in: lineText)) != nil
            }
        }
    }

    private static func hasMarkdownStructure(_ text: String) -> Bool {
        text.contains("**") ||
            text.contains("_") ||
            text.contains("#") ||
            text.contains("\n-") ||
            text.contains("\n*")
    }

    private static let roleKnowledgeIndicators: [String: [String]] = [
        "Software Engineer": ["architecture", "scalability", "performance", "system", "design", "code", "implement", "algorithm"],
        "Product Manager": ["user", "customer", "roadmap", "metrics", "strategy", "feature", "business", "market"],
        "Designer": ["user", "experience", "accessibility", "design", "interface", "visual", "usability", "research"],
        "Data Engineer": ["data", "pipeline", "performance", "scale", "database", "query", "infrastructure", "processing"],
        "Sales Engineer": ["solution", "client", "value", "roi", "technical", "business", "integration", "benefit"],
        "Business Analyst": ["process", "requirement", "stakeholder", "analysis", "improvement", "workflow", "alignment", "gap"]
    ]
}
