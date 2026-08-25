import Foundation

/// A short, deterministic answer framework for the live overlay. It deliberately
/// works only from text the app already has, so it adds neither model latency nor
/// provider credits while the candidate is speaking.
public struct AnswerCoverageState: Equatable {
    public struct Item: Identifiable, Equatable {
        public let id: String
        public let text: String
        public let isCovered: Bool
    }

    public let label: String
    public let items: [Item]

    public var completedCount: Int { items.filter(\.isCovered).count }
    public var nextUncoveredItem: Item? { items.first(where: { !$0.isCovered }) }

    init?(question: String, category: QuestionCategory, candidateSpeech: String) {
        guard !candidateSpeech.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let framework = AnswerFramework(category: category, question: question) else {
            return nil
        }

        let normalizedSpeech = candidateSpeech.lowercased()
        let items = framework.components.map { component in
            Item(
                id: component.id,
                text: component.label,
                isCovered: component.keywords.contains { normalizedSpeech.contains($0) }
            )
        }
        self.label = framework.label
        self.items = items
    }
}

/// A clarification or assumption cue. This is advice for the candidate, never a
/// hidden AI request and never a statement about the interviewer's intent.
public struct ClarificationGuidance: Equatable {
    public enum Kind: Equatable {
        case clarify
        case stateAssumption
    }

    public let kind: Kind
    public let prompt: String

    init?(question: String, category: QuestionCategory, candidateSpeech: String) {
        guard candidateSpeech.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        let normalized = question.lowercased()
        // The shared classifier intentionally keeps a conservative vocabulary,
        // so also recognize the common "design a notification system" form for
        // this local coaching cue. It never changes response routing.
        let isSystemDesign = category == .systemDesign ||
            (normalized.contains("design") && ["system", "service", "platform", "architecture", "api", "database"].contains { normalized.contains($0) })
        if isSystemDesign {
            let hasScale = normalized.contains("user") || normalized.contains("request") ||
                normalized.contains("traffic") || normalized.range(of: #"\b\d+[km]?\b"#, options: .regularExpression) != nil
            if !hasScale {
                self.kind = .stateAssumption
                self.prompt = "State scale before the design"
                return
            }
            guard !normalized.contains("requirement") else { return nil }
            self.kind = .clarify
            self.prompt = "Clarify the key requirement"
            return
        }

        let broadProductCue = ["improve", "better", "optimize", "strategy", "approach"]
            .contains { normalized.contains($0) }
        if category == .caseStudy || broadProductCue {
            self.kind = .clarify
            self.prompt = "Clarify the success metric"
            return
        }

        return nil
    }
}

/// One low-pressure delivery cue at a time. It is suppressed until there is
/// enough speech to make a useful observation.
public struct AnswerDeliveryGuidance: Equatable {
    public let prompt: String

    init?(
        category: QuestionCategory,
        candidateSpeech: String,
        coverage: AnswerCoverageState?
    ) {
        let words = Self.words(in: candidateSpeech)
        guard words.count >= Self.minimumWords(for: category) else { return nil }

        if let repeated = Self.repeatedSignalWord(in: words) {
            self.prompt = "Move past \(repeated)"
            return
        }

        let expectedMaximum = Self.expectedMaximumWords(for: category)
        if words.count >= expectedMaximum {
            self.prompt = coverage?.nextUncoveredItem.map { "Get to \($0.text.lowercased())" } ?? "Wrap up"
            return
        }

        guard let coverage,
              coverage.completedCount > 0,
              let next = coverage.nextUncoveredItem else {
            return nil
        }
        self.prompt = "Get to \(next.text.lowercased())"
    }

    private static func minimumWords(for category: QuestionCategory) -> Int {
        switch category {
        case .behavioral, .cultureFit, .competency: return 55
        case .systemDesign, .caseStudy: return 85
        case .technical, .situational, .roleplay: return 45
        case .smallTalk, .unknown: return 70
        }
    }

    private static func expectedMaximumWords(for category: QuestionCategory) -> Int {
        switch category {
        case .behavioral, .cultureFit, .competency: return 190
        case .systemDesign, .caseStudy: return 380
        case .technical, .situational, .roleplay: return 140
        case .smallTalk, .unknown: return 160
        }
    }

    private static func words(in text: String) -> [String] {
        text.lowercased()
            .split { !$0.isLetter }
            .map(String.init)
    }

    private static func repeatedSignalWord(in words: [String]) -> String? {
        let ignored: Set<String> = [
            "that", "this", "with", "from", "have", "would", "about", "because", "there",
            "their", "they", "were", "then", "when", "what", "into", "also", "really"
        ]
        let counts = words.reduce(into: [String: Int]()) { counts, word in
            guard word.count >= 5, !ignored.contains(word) else { return }
            counts[word, default: 0] += 1
        }
        return counts.first(where: { $0.value >= 3 })?.key
    }
}

private enum AnswerFramework {
    struct Component {
        let id: String
        let label: String
        let keywords: [String]
    }

    case behavioral
    case technical
    case systemDesign
    case caseStudy
    case leadership

    init?(category: QuestionCategory, question: String) {
        switch category {
        case .behavioral, .competency, .cultureFit:
            self = .behavioral
        case .technical:
            self = .technical
        case .systemDesign:
            self = .systemDesign
        case .caseStudy:
            self = .caseStudy
        case .situational, .roleplay:
            self = .leadership
        case .smallTalk, .unknown:
            return nil
        }
    }

    var label: String {
        switch self {
        case .behavioral: return "ANSWER"
        case .technical: return "TECHNICAL"
        case .systemDesign: return "SYSTEM DESIGN"
        case .caseStudy: return "CASE"
        case .leadership: return "RESPONSE"
        }
    }

    var components: [Component] {
        switch self {
        case .behavioral:
            return [
                .init(id: "context", label: "Context", keywords: ["situation", "when ", "at my", "on my team"]),
                .init(id: "action", label: "Action", keywords: ["i led", "i built", "i worked", "i decided", "i created", "i coordinated"]),
                .init(id: "result", label: "Result", keywords: ["result", "impact", "improved", "reduced", "increased", "outcome", "delivered"])
            ]
        case .technical:
            return [
                .init(id: "approach", label: "Approach", keywords: ["approach", "i would", "first", "use "]),
                .init(id: "example", label: "Example", keywords: ["for example", "for instance", "such as"]),
                .init(id: "tradeoff", label: "Trade-off", keywords: ["trade-off", "tradeoff", "however", "cost", "latency", "consistency"])
            ]
        case .systemDesign:
            return [
                .init(id: "requirements", label: "Requirements", keywords: ["requirement", "assume", "users", "traffic", "scale"]),
                .init(id: "architecture", label: "Architecture", keywords: ["architecture", "service", "component", "load balancer", "queue"]),
                .init(id: "data", label: "Data", keywords: ["database", "storage", "cache", "schema"]),
                .init(id: "reliability", label: "Reliability", keywords: ["failure", "retry", "monitor", "availability", "reliable"]),
                .init(id: "tradeoffs", label: "Trade-offs", keywords: ["trade-off", "tradeoff", "versus", "cost", "consistency"])
            ]
        case .caseStudy:
            return [
                .init(id: "objective", label: "Objective", keywords: ["goal", "objective", "metric", "success"]),
                .init(id: "analysis", label: "Analysis", keywords: ["analyze", "data", "segment", "hypothesis"]),
                .init(id: "recommendation", label: "Recommendation", keywords: ["recommend", "i would", "priority", "choose"]),
                .init(id: "risk", label: "Risks", keywords: ["risk", "mitigate", "downside", "experiment"])
            ]
        case .leadership:
            return [
                .init(id: "context", label: "Context", keywords: ["situation", "team", "context"]),
                .init(id: "decision", label: "Decision", keywords: ["decided", "priority", "approach"]),
                .init(id: "people", label: "People", keywords: ["stakeholder", "team", "customer", "partner"]),
                .init(id: "outcome", label: "Outcome", keywords: ["result", "impact", "outcome", "improved"])
            ]
        }
    }
}
