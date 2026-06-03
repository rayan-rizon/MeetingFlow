import Foundation
#if canImport(MeetingFlowCore)
import MeetingFlowCore   // Shared Rust core (UniFFI) — keyword-index template matcher
#endif

// MARK: - TemplateLibrary

/// Pre-loaded interview answer templates for instant offline responses.
/// Loaded from `questions.json` bundle resource at first access. JSON loading
/// stays native; the keyword-index match logic is delegated to the shared Rust
/// core (the native algorithm is kept as `findBestMatchNative` for #else builds
/// and parity testing).
public final class TemplateLibrary: @unchecked Sendable {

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
    private let keywordIndex: [String: [Template]]   // keyword → matching templates (native matcher)
    #if canImport(MeetingFlowCore)
    private let core: MeetingFlowCore.TemplateMatcher
    #endif

    // MARK: - Init

    private init() {
        let loaded: [Template]
        if let url = Bundle.safeModule.url(forResource: "questions", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([Template].self, from: data) {
            loaded = decoded
            AppLogger.app.info("TemplateLibrary: loaded \(decoded.count, privacy: .public) templates")
        } else {
            AppLogger.app.warning("TemplateLibrary: questions.json not found — using empty library")
            loaded = []
        }
        templates = loaded

        // Native keyword index (used by findBestMatchNative / #else builds).
        var index: [String: [Template]] = [:]
        for template in loaded {
            for keyword in template.keywords {
                index[keyword.lowercased(), default: []].append(template)
            }
        }
        keywordIndex = index

        #if canImport(MeetingFlowCore)
        core = MeetingFlowCore.TemplateMatcher(templates: loaded.map { $0.toRustRecord() })
        #endif
    }

    // MARK: - Lookup

    /// Find the best matching template for a given question.
    /// Returns `nil` if no template has a match score above the threshold.
    public func findBestMatch(for question: String) -> Template? {
        #if canImport(MeetingFlowCore)
        return core.findBestMatch(question: question).map(Template.init(fromRecord:))
        #else
        return findBestMatchNative(for: question)
        #endif
    }

    /// Native keyword-index matcher (source of truth for parity tests).
    func findBestMatchNative(for question: String) -> Template? {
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
            .filter { $0.score >= 2 }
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

#if canImport(MeetingFlowCore)
private extension TemplateLibrary.Template {
    func toRustRecord() -> MeetingFlowCore.TemplateRecord {
        MeetingFlowCore.TemplateRecord(
            id: id, question: question, category: category,
            answer: answer, keywords: keywords, confidence: confidence
        )
    }

    init(fromRecord r: MeetingFlowCore.TemplateRecord) {
        self.init(
            id: r.id, question: r.question, category: r.category,
            answer: r.answer, keywords: r.keywords, confidence: r.confidence
        )
    }
}
#endif
