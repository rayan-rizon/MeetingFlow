import Foundation

// MARK: - TemplateLibrary

/// Pre-loaded interview answer templates for instant offline responses.
/// Loaded from `questions.json` bundle resource at first access.
public final class TemplateLibrary: Sendable {

    // MARK: - Singleton

    public static let shared = TemplateLibrary()

    // MARK: - Template Model

    public struct Template: Codable, Sendable {
        public let id: String
        public let question: String
        public let category: String
        public let answer: String
        public let keywords: [String]
        public let confidence: Float
    }

    // MARK: - Storage

    private let templates: [Template]
    private let keywordIndex: [String: [Template]]   // keyword → matching templates

    // MARK: - Init

    private init() {
        // Load from bundled JSON resource
        guard let url = Bundle.safeModule.url(forResource: "questions", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let loaded = try? JSONDecoder().decode([Template].self, from: data)
        else {
            AppLogger.app.warning("TemplateLibrary: questions.json not found — using empty library")
            templates = []
            keywordIndex = [:]
            return
        }

        templates = loaded

        // Build keyword index for O(k) lookup where k = number of keywords in query
        var index: [String: [Template]] = [:]
        for template in loaded {
            for keyword in template.keywords {
                index[keyword.lowercased(), default: []].append(template)
            }
        }
        keywordIndex = index

        AppLogger.app.info("TemplateLibrary: loaded \(loaded.count, privacy: .public) templates")
    }

    // MARK: - Lookup

    /// Find the best matching template for a given question.
    /// Returns `nil` if no template has a match score above the threshold.
    public func findBestMatch(for question: String) -> Template? {
        let words = question.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { $0.count > 3 }

        var scoredTemplates: [String: (template: Template, score: Int)] = [:]

        for word in words {
            for template in keywordIndex[word] ?? [] {
                scoredTemplates[template.id, default: (template, 0)].score += 1
            }
        }

        return scoredTemplates.values
            .filter { $0.score >= 2 }   // Require at least 2 keyword matches
            .max(by: { $0.score < $1.score })
            .map { $0.template }
    }

    /// Return all templates for a given category.
    public func templates(for category: QuestionCategory) -> [Template] {
        templates.filter { $0.category == category.rawValue }
    }

    /// Total number of loaded templates.
    public var count: Int { templates.count }
}
