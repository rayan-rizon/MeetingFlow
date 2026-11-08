import Foundation
import MeetingFlowCore

// MARK: - ReportQuestion

/// One question the speaker asked, kept for post-session review.
public struct ReportQuestion: Codable, Identifiable, Sendable, Hashable {
    public let id: UUID
    public let text: String
    public let category: String      // QuestionCategory.rawValue
    public let askedAt: Date
    /// Words in the candidate's reply to this question, or nil if never answered.
    public let answerWordCount: Int?
    /// Words in the AI assist generated for this question, kept separate from
    /// the candidate's own speaking performance.
    public let aiAnswerWordCount: Int?

    public init(
        id: UUID = UUID(),
        text: String,
        category: String,
        askedAt: Date,
        answerWordCount: Int?,
        aiAnswerWordCount: Int? = nil
    ) {
        self.id = id
        self.text = text
        self.category = category
        self.askedAt = askedAt
        self.answerWordCount = answerWordCount
        self.aiAnswerWordCount = aiAnswerWordCount
    }
}

// MARK: - ReportCapture

/// One screen capture analysed during a session, with the solution it produced.
///
/// Captures used to be discarded entirely when a meeting ended — and a session
/// with captures but no speech produced no report at all, throwing away work
/// that never depended on speech in the first place.
public struct ReportCapture: Codable, Identifiable, Sendable, Hashable {
    public let id: UUID
    public let capturedAt: Date
    /// Short description of what was on screen, as written by the analysis pass.
    public let screenContext: String
    /// `CodeProblemType.displayName`, e.g. "Algorithm".
    public let problemType: String
    /// Detected source language, empty when the capture held no code.
    public let language: String
    public let problemText: String
    public let containsCode: Bool
    public let solutionApproach: String?
    public let solutionCode: String?

    public init(
        id: UUID = UUID(),
        capturedAt: Date,
        screenContext: String,
        problemType: String,
        language: String,
        problemText: String,
        containsCode: Bool,
        solutionApproach: String? = nil,
        solutionCode: String? = nil
    ) {
        self.id = id
        self.capturedAt = capturedAt
        self.screenContext = screenContext
        self.problemType = problemType
        self.language = language
        self.problemText = problemText
        self.containsCode = containsCode
        self.solutionApproach = solutionApproach
        self.solutionCode = solutionCode
    }
}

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

    /// Total words spoken by each side. Turn counts alone are misleading — an
    /// interviewer asks in ten words what takes two minutes to answer — so the
    /// talk balance is measured in words, not turns.
    public let candidateWordTotal: Int
    public let speakerWordTotal: Int

    /// Speaking pace in words per minute, computed over the candidate's own
    /// speaking time. 140–160 is the usual comfortable interview range.
    public let candidateWordsPerMinute: Int

    /// Longest and shortest candidate answer, in words. Surfaces rambling and
    /// one-word answers, which is what people actually want to fix.
    public let longestAnswerWords: Int
    public let shortestAnswerWords: Int

    /// Every question the speaker asked, in order. The single most useful
    /// artifact for reviewing a session, and free to compute.
    public let questionsAsked: [ReportQuestion]

    /// Screen captures analysed during the session, oldest first. Optional so
    /// reports persisted before this field existed still decode.
    public var captures: [ReportCapture]?

    // Optional AI-generated insights (paid users only)
    public var aiInsights: String?
    public var recap: MeetingRecap? = nil
    public var meetingType: MeetingType? = nil
    public var answerLanguage: String? = nil
    /// «your …» cues the answers had to leave blank ("your notice period"). Shown
    /// after the meeting so the user fills Quick facts once, not mid-conversation.
    public var fillInCues: [String]? = nil

    /// Whether the session produced anything worth showing. A capture-only
    /// session is a real session; only a session with neither speech nor
    /// captures is empty.
    public var hasContent: Bool {
        totalTurns > 0 || !(captures ?? []).isEmpty
    }

    /// Share of spoken words contributed by the candidate (0.0–1.0).
    public var candidateTalkRatio: Double {
        let total = candidateWordTotal + speakerWordTotal
        guard total > 0 else { return 0 }
        return Double(candidateWordTotal) / Double(total)
    }

    /// Plain-language read on pace, or nil when there isn't enough speech to judge.
    public var paceAssessment: (label: String, isIdeal: Bool)? {
        guard candidateWordsPerMinute > 0, candidateWordTotal >= 40 else { return nil }
        switch candidateWordsPerMinute {
        case ..<110:    return ("Slow", false)
        case 110..<170: return ("Natural", true)
        default:        return ("Rushed", false)
        }
    }

    // MARK: - Convenience

    /// Human-readable duration string.
    public var formattedDuration: String {
        let minutes = Int(durationSeconds) / 60
        let seconds = Int(durationSeconds) % 60
        if minutes >= 60 {
            return "\(minutes / 60)h \(minutes % 60)m"
        }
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
        captures: [ReportCapture] = [],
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
        } else if let first = captures.first?.capturedAt, let last = captures.last?.capturedAt {
            // A capture-only session still has a real span.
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
        let candidateWordCounts = candidateTurns.map { wordCount(of: $0.text) }
        let totalCandidateWords = candidateWordCounts.reduce(0, +)
        let avgWords = candidateTurns.isEmpty ? 0 : totalCandidateWords / candidateTurns.count
        let speakerWords = interviewerTurns.map { wordCount(of: $0.text) }.reduce(0, +)

        // Pace is measured against the candidate's own speaking time, not the
        // wall-clock session length — silence and the interviewer's questions
        // would otherwise drag the figure down to something meaningless.
        let candidateSpeakingSeconds = estimatedSpeakingSeconds(for: candidateTurns, sessionDuration: duration)
        let wpm = candidateSpeakingSeconds > 0
            ? Int((Double(totalCandidateWords) / candidateSpeakingSeconds) * 60.0)
            : 0

        let questions = buildQuestionList(turns: turns, responses: responses)

        var report = MeetingReport(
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
            candidateWordTotal: totalCandidateWords,
            speakerWordTotal: speakerWords,
            candidateWordsPerMinute: wpm,
            longestAnswerWords: candidateWordCounts.max() ?? 0,
            shortestAnswerWords: candidateWordCounts.min() ?? 0,
            questionsAsked: questions,
            captures: captures,
            aiInsights: nil
        )
        let cues = MeetingFlowCore.fillInCues(texts: validResponses.map(\.text))
        report.fillInCues = cues.isEmpty ? nil : cues
        return report
    }

    // MARK: - Builder helpers

    private static func wordCount(of text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    /// Pairs each speaker question with the candidate's next reply and the
    /// authoritative AI response for the same question. The two counts remain
    /// separate so AI help never inflates candidate speaking metrics.
    private static func buildQuestionList(
        turns: [ConversationTurn],
        responses: [AIResponse]
    ) -> [ReportQuestion] {
        var questions: [ReportQuestion] = []
        let assistByQuestion = responses.reduce(into: [String: AIResponse]()) { result, response in
            guard !response.isTemplate,
                  response.confidence > 0,
                  let questionText = response.questionText else { return }
            result[normalizedQuestion(questionText)] = response
        }

        for (index, turn) in turns.enumerated() where turn.speaker == .interviewer {
            let trimmed = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            // The candidate's reply is the next candidate turn before any further
            // speaker turn — anything later belongs to a different question.
            var answerWords: Int?
            for next in turns[(index + 1)...] {
                if next.speaker == .interviewer { break }
                if next.speaker == .candidate {
                    answerWords = (answerWords ?? 0) + wordCount(of: next.text)
                }
            }

            let aiAnswerWords = assistByQuestion[normalizedQuestion(trimmed)].map {
                wordCount(of: $0.text)
            }

            questions.append(ReportQuestion(
                text: trimmed,
                category: turn.questionCategory.rawValue,
                askedAt: turn.timestamp,
                answerWordCount: answerWords,
                aiAnswerWordCount: aiAnswerWords
            ))
        }

        return questions
    }

    private static func normalizedQuestion(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .joined(separator: " ")
            .lowercased()
    }

    /// Approximates how long the candidate actually spoke. Each turn is measured
    /// to the start of the following turn, capped so a long pause after an answer
    /// is not counted as speech.
    private static func estimatedSpeakingSeconds(
        for candidateTurns: [ConversationTurn],
        sessionDuration: TimeInterval
    ) -> Double {
        guard !candidateTurns.isEmpty else { return 0 }

        // ~2.5 words/second is normal speech; used to bound each turn so the
        // estimate stays sane when timestamps are sparse.
        var total: Double = 0
        for turn in candidateTurns {
            let words = Double(wordCount(of: turn.text))
            total += max(1.0, words / 2.5)
        }

        // Never claim more speaking time than the session lasted.
        guard sessionDuration > 0 else { return total }
        return min(total, sessionDuration)
    }
}
