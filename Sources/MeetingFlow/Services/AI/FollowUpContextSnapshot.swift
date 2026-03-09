import Foundation

public struct FollowUpContextSnapshot: Sendable, Hashable {
    public enum Direction: String, Sendable {
        case interviewerLed
        case candidateLed
        case mixed
        case unknown
    }

    public enum Intent: String, Sendable, Hashable {
        case timeline
        case status
        case response
        case planning
        case priority
        case team
        case technical
        case growth
        case general
    }

    public let recentTurns: [ConversationTurn]
    public let focusTurn: ConversationTurn?
    public let previousTurn: ConversationTurn?
    public let direction: Direction
    public let anchorTerms: [String]
    public let intents: Set<Intent>
    public let fingerprint: String

    public var categoryHint: QuestionCategory {
        focusTurn?.questionCategory ?? previousTurn?.questionCategory ?? .unknown
    }

    public var hasCandidateParticipation: Bool {
        recentTurns.contains { $0.speaker == .candidate && $0.isUsable }
    }

    public var isThin: Bool {
        recentTurns.count < 2 && anchorTerms.isEmpty
    }
}

public enum FollowUpContextAnalyzer {
    private static let stopWords: Set<String> = [
        "a", "an", "and", "are", "be", "can", "did", "do", "for", "from", "how",
        "i", "if", "in", "is", "it", "me", "my", "of", "on", "or", "the", "this",
        "to", "we", "what", "when", "where", "who", "why", "with", "would", "you",
        "your", "right", "now", "there", "their", "they", "them", "about"
    ]

    private static let phraseAnchors: [(phrase: String, anchor: String)] = [
        ("right now", "current status"),
        ("current status", "current status"),
        ("next step", "next steps"),
        ("next steps", "next steps"),
        ("not replying", "response"),
        ("no reply", "response"),
        ("follow up", "follow-up"),
        ("follow-up", "follow-up"),
        ("timeline", "timeline"),
        ("tomorrow", "tomorrow"),
        ("today", "today"),
        ("plan", "plan"),
        ("priority", "priority"),
        ("prioritize", "priority"),
        ("reply", "response"),
        ("respond", "response"),
        ("status", "current status"),
        ("team", "team"),
        ("role", "role"),
        ("project", "project"),
        ("deadline", "deadline")
    ]

    public static func snapshot(
        from history: [ConversationTurn],
        maxTurns: Int = AppConfig.followUpContextTurns
    ) -> FollowUpContextSnapshot {
        let recentTurns = Array(
            history
                .filter { $0.speaker != .ai }
                .filter(isUsefulTurn)
                .suffix(maxTurns)
        )

        let focusTurn = recentTurns.last
        let previousTurn = recentTurns.dropLast().last
        let anchorTerms = extractAnchorTerms(from: recentTurns)
        let intents = detectIntents(from: focusTurn?.text ?? "", category: focusTurn?.questionCategory ?? .unknown, anchors: anchorTerms)
        let direction = inferDirection(from: recentTurns)
        let fingerprint = recentTurns
            .map { "\($0.speaker.rawValue):\(normalizedFingerprintText($0.text))" }
            .joined(separator: "|")

        return FollowUpContextSnapshot(
            recentTurns: recentTurns,
            focusTurn: focusTurn,
            previousTurn: previousTurn,
            direction: direction,
            anchorTerms: anchorTerms,
            intents: intents,
            fingerprint: fingerprint
        )
    }

    private static func isUsefulTurn(_ turn: ConversationTurn) -> Bool {
        let trimmed = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count < 8 {
            return false
        }

        let words = trimmed.split(whereSeparator: { $0.isWhitespace || $0.isPunctuation })
        return words.count >= 3 || trimmed.contains("?")
    }

    private static func inferDirection(from turns: [ConversationTurn]) -> FollowUpContextSnapshot.Direction {
        let interviewerCount = turns.filter { $0.speaker == .interviewer }.count
        let candidateCount = turns.filter { $0.speaker == .candidate }.count

        switch (interviewerCount, candidateCount) {
        case (0, 0):
            return .unknown
        case let (i, c) where i > 0 && c > 0:
            return .mixed
        case let (i, _) where i > 0:
            return .interviewerLed
        case let (_, c) where c > 0:
            return .candidateLed
        default:
            return .unknown
        }
    }

    private static func extractAnchorTerms(from turns: [ConversationTurn]) -> [String] {
        let combined = turns.map(\ .text).joined(separator: " ").lowercased()
        var anchors: [String] = []

        for (phrase, anchor) in phraseAnchors where combined.contains(phrase) {
            anchors.append(anchor)
        }

        let focusText = turns.last?.text ?? combined
        let tokens = focusText
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 4 }
            .filter { !stopWords.contains($0) }
        anchors.append(contentsOf: tokens.prefix(4))

        var seen = Set<String>()
        return anchors.filter { seen.insert($0).inserted }
    }

    private static func detectIntents(
        from text: String,
        category: QuestionCategory,
        anchors: [String]
    ) -> Set<FollowUpContextSnapshot.Intent> {
        let lowered = text.lowercased()
        var intents = Set<FollowUpContextSnapshot.Intent>()

        if containsAny(lowered, tokens: ["when", "timeline", "tomorrow", "schedule", "next step", "next steps"]) {
            intents.insert(.timeline)
        }
        if containsAny(lowered, tokens: ["right now", "currently", "status", "doing"]) {
            intents.insert(.status)
        }
        if containsAny(lowered, tokens: ["reply", "respond", "response", "follow up", "follow-up", "not replying"]) {
            intents.insert(.response)
        }
        if containsAny(lowered, tokens: ["plan", "approach", "handle", "work through"]) {
            intents.insert(.planning)
        }
        if containsAny(lowered, tokens: ["priority", "prioritize", "urgent"]) {
            intents.insert(.priority)
        }
        if containsAny(lowered, tokens: ["team", "manager", "collaborat", "stakeholder"]) {
            intents.insert(.team)
        }
        if category == .technical || category == .systemDesign || containsAny(lowered, tokens: ["api", "system", "database", "architecture", "code", "deploy"]) {
            intents.insert(.technical)
        }
        if category == .competency || containsAny(lowered, tokens: ["growth", "career", "role", "success"]) {
            intents.insert(.growth)
        }
        if intents.isEmpty, !anchors.isEmpty {
            intents.insert(.general)
        }

        return intents
    }

    private static func containsAny(_ text: String, tokens: [String]) -> Bool {
        tokens.contains { text.contains($0) }
    }

    private static func normalizedFingerprintText(_ text: String) -> String {
        text
            .lowercased()
            .replacingOccurrences(of: #"[^a-z0-9\s]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
