import Foundation

struct FallbackAnswerPlan {
    let context: ResponseFallbackContext
    let topic: TopicSummary

    init(context: ResponseFallbackContext) {
        self.context = context
        topic = TopicSummary(question: context.turn.text)
    }

    var sections: [String] {
        var result = [opening]
        if let toneFrame {
            result.append(toneFrame)
        }
        result.append(approach)
        result.append(contentsOf: depthSections)
        result.append(closing)
        return result
    }

    private var opening: String {
        switch context.profile.meetingType {
        case .clientCall:
            return "For your situation around \(topic.shortPhrase), the priority is a practical answer that reduces risk and makes the next step clear."
        case .presentation:
            return "For \(topic.shortPhrase), I would structure the answer as a clear narrative: context, decision, trade-off, and measurable result."
        case .brainstorming:
            return "For \(topic.shortPhrase), I would open with a few options instead of locking onto one answer too early."
        case .casual:
            return "For \(topic.shortPhrase), I would keep it simple and practical."
        case .meeting:
            return "For \(topic.shortPhrase), I would focus on the decision, owner, and success signal."
        case .interview, .unknown:
            return "For \(topic.shortPhrase), I would answer with a specific example, the decision I made, and the result."
        }
    }

    private var approach: String {
        switch context.turn.questionCategory {
        case .systemDesign:
            return "I would clarify scale, traffic patterns, data ownership, reliability targets, and failure modes before choosing the architecture."
        case .technical:
            return "I would explain the core mechanism, name the trade-offs, and show how I would validate the approach with observable metrics."
        case .behavioral, .situational, .competency, .cultureFit:
            return "I would use a situation-action-result structure, keep the story concrete, and connect the lesson back to the role."
        case .caseStudy:
            return "I would identify the customer problem, define the constraint, compare two options, and recommend the option with the clearest measurable upside."
        case .roleplay:
            return "I would stay calm, acknowledge the concern, ask for missing context, and move toward a concrete resolution."
        case .smallTalk, .unknown:
            return "I would keep the answer grounded in the prompt and avoid drifting into a generic response."
        }
    }

    private var toneFrame: String? {
        switch context.profile.tone {
        case .formal:
            return "I would keep the language structured, precise, and focused on accountability."
        case .casual:
            return "I would keep the tone conversational and make the answer feel easy to follow."
        case .technical:
            return "I would include the technical constraint, implementation trade-off, and validation signal."
        case .executive:
            return "I would connect the example to business impact, risk reduction, and prioritization."
        case .balanced:
            return nil
        }
    }

    private var depthSections: [String] {
        let target = WordTarget(profile: context.profile)
        var sections: [String] = []

        if target.includesRoleDepth {
            sections.append(roleDepth)
        }
        if target.includesExecutionDepth {
            sections.append(executionDepth)
        }
        if target.includesStrategicDepth {
            sections.append(strategicDepth)
        }

        return sections
    }

    private var roleDepth: String {
        "In a \(context.profile.role) context, I would make the reasoning explicit: what I optimized for, what I intentionally deferred, and how I kept teammates aligned while the work moved forward."
    }

    private var executionDepth: String {
        "At the execution level, I would break the work into a small validation step, a clear delivery plan, and a feedback loop. For \(topic.shortPhrase), that means tracking quality signals such as reliability, response time, adoption, defects, or stakeholder confidence instead of relying only on opinion."
    }

    private var strategicDepth: String {
        "At a more senior level, I would also look at second-order effects: operational load, cost, maintainability, handoff risk, and whether the decision still works as usage grows. I would document the trade-off, align the decision makers, and revisit the outcome with data after release."
    }

    private var closing: String {
        switch context.profile.meetingType {
        case .brainstorming:
            return "A good next question would be: which option gives us the fastest learning with the least irreversible risk?"
        case .clientCall:
            return "That gives the client a clear path: confirm the priority, choose the smallest reliable next step, and agree on how success will be measured."
        case .casual:
            return "That is the practical version I would start with."
        default:
            return "That keeps the answer specific, measurable, and tied back to \(topic.shortPhrase)."
        }
    }
}

private struct WordTarget {
    let profile: UserProfile

    var includesRoleDepth: Bool {
        true
    }

    var includesExecutionDepth: Bool {
        if profile.meetingType == .presentation {
            return true
        }
        if profile.experienceLevel == "Junior" {
            return false
        }
        return profile.length != .concise
    }

    var includesStrategicDepth: Bool {
        profile.length == .comprehensive ||
            profile.experienceLevel == "Senior" ||
            profile.meetingType == .presentation
    }
}

struct TopicSummary {
    private let keywords: [String]

    init(question: String) {
        keywords = Self.extractKeywords(from: question)
    }

    var shortPhrase: String {
        guard !keywords.isEmpty else { return "the topic" }
        return keywords.joined(separator: " ")
    }

    func contains(_ term: String) -> Bool {
        keywords.contains(term)
    }

    private static func extractKeywords(from question: String) -> [String] {
        question
            .lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter(isUsefulKeyword)
            .prefix(5)
            .map { $0 }
    }

    private static func isUsefulKeyword(_ word: String) -> Bool {
        word.count >= 4 && !excludedWords.contains(word)
    }

    private static let excludedWords: Set<String> = [
        "about", "with", "that", "this", "there", "their", "would", "could", "should",
        "what", "when", "where", "which", "your", "you", "tell", "walk", "through",
        "time", "thing", "things", "question", "answer", "approach", "experience"
    ]
}
