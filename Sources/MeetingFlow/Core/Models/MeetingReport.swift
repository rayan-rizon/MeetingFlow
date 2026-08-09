import Foundation

// MARK: - MeetingReport

/// A locally-computed post-meeting report generated from in-memory session data.
/// All fields except `aiInsights` are derived with zero API cost.
public struct MeetingReport: Codable, Identifiable, Sendable, Hashable {
    // Hashable by ID only (avoids hashing all fields)
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
    public static func == (lhs: MeetingReport, rhs: MeetingReport) -> Bool { lhs.id == rhs.id }
    public let id: UUID
    public let sessionId: UUID
    public let date: Date
    public let profileName: String

    // Session Statistics
    public let durationSeconds: TimeInterval
    public let totalTurns: Int
    public let interviewerQuestions: Int
    public let candidateResponses: Int
    public let aiResponsesGenerated: Int

    // Question Analysis
    public let categoryBreakdown: [String: Int]   // QuestionCategory.rawValue → count
    public let topCategory: String                 // QuestionCategory.rawValue

    // Performance Metrics
    public let avgResponseLatencyMs: Int
    public let avgConfidence: Float
    public let totalInputTokens: Int
    public let totalOutputTokens: Int
    public let estimatedCost: Double

    // Engagement
    /// Average word count per candidate answer (0 if no candidate turns).
    public let avgCandidateWordCount: Int

    // Optional AI-generated insights (paid users only)
    public var aiInsights: String?

    // MARK: - Convenience

    /// Human-readable duration string.
    public var formattedDuration: String {
        let minutes = Int(durationSeconds) / 60
        let seconds = Int(durationSeconds) % 60
        if minutes > 0 {
            return "\(minutes)m \(seconds)s"
        }
        return "\(seconds)s"
    }

    /// Sorted category breakdown: (displayName, rawValue, count) in descending order.
    public var sortedCategories: [(displayName: String, rawValue: String, count: Int)] {
        categoryBreakdown
            .sorted { $0.value > $1.value }
            .map { (displayName: categoryDisplayName($0.key), rawValue: $0.key, count: $0.value) }
    }

    /// Bar chart fraction (0.0–1.0) for a category count relative to the max.
    public func categoryFraction(count: Int) -> Double {
        guard let maxCount = categoryBreakdown.values.max(), maxCount > 0 else { return 0 }
        return Double(count) / Double(maxCount)
    }

    private func categoryDisplayName(_ rawValue: String) -> String {
        switch rawValue {
        case "behavioral":    return "Behavioral"
        case "technical":     return "Technical"
        case "situational":   return "Situational"
        case "competency":    return "Competency"
        case "roleplay":      return "Role-play"
        case "small_talk":    return "Small Talk"
        case "case_study":    return "Case Study"
        case "system_design": return "System Design"
        case "culture_fit":   return "Culture Fit"
        default:              return "General"
        }
    }

    // MARK: - Builder

    /// Build a report from local in-memory session data (zero API cost).
    public static func build(
        turns: [ConversationTurn],
        responses: [AIResponse],
        profileName: String,
        sessionCost: Double,
        inputTokens: Int,
        outputTokens: Int,
        sessionStartedAt: Date? = nil,
        generatedAt: Date = Date()
    ) -> MeetingReport {
        let sessionId = UUID()
        let interviewerTurns = turns.filter { $0.speaker == .interviewer }
        let candidateTurns = turns.filter { $0.speaker == .candidate }
        let aiTurns = turns.filter { $0.speaker == .ai }

        // Duration
        let duration: TimeInterval
        if let sessionStartedAt {
            duration = max(0, generatedAt.timeIntervalSince(sessionStartedAt))
        } else if let first = turns.first?.timestamp, let last = turns.last?.timestamp {
            duration = max(0, last.timeIntervalSince(first))
        } else {
            duration = 0
        }

        // Category breakdown from interviewer questions
        var categories: [String: Int] = [:]
        for turn in interviewerTurns {
            let key = turn.questionCategory.rawValue
            categories[key, default: 0] += 1
        }

        let topCat = categories.max(by: { $0.value < $1.value })?.key ?? QuestionCategory.unknown.rawValue

        // Response metrics
        let validResponses = responses.filter { !$0.isTemplate && $0.confidence > 0 }
        let avgLatency = validResponses.isEmpty
            ? 0
            : validResponses.map(\.latencyMs).reduce(0, +) / validResponses.count
        let avgConf = validResponses.isEmpty
            ? Float(0)
            : validResponses.map(\.confidence).reduce(0, +) / Float(validResponses.count)

        // Candidate engagement
        let totalCandidateWords = candidateTurns
            .map { $0.text.split(separator: " ").count }
            .reduce(0, +)
        let avgWords = candidateTurns.isEmpty ? 0 : totalCandidateWords / candidateTurns.count

        return MeetingReport(
            id: UUID(),
            sessionId: sessionId,
            date: generatedAt,
            profileName: profileName,
            durationSeconds: duration,
            totalTurns: turns.count,
            interviewerQuestions: interviewerTurns.count,
            candidateResponses: candidateTurns.count,
            aiResponsesGenerated: aiTurns.count > 0 ? aiTurns.count : validResponses.count,
            categoryBreakdown: categories,
            topCategory: topCat,
            avgResponseLatencyMs: avgLatency,
            avgConfidence: avgConf,
            totalInputTokens: inputTokens,
            totalOutputTokens: outputTokens,
            estimatedCost: sessionCost,
            avgCandidateWordCount: avgWords,
            aiInsights: nil
        )
    }
}
