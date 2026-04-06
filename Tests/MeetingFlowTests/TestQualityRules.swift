import Foundation
@testable import MeetingFlow

enum TestHardDefect: String, Codable {
    case rawErrorLeak = "Raw error text exposed"
    case truncation = "Truncated or cut-off response"
    case replacementRequired = "Quality validator requires replacement"
    case lowRelevance = "Low answer relevance"
    case formalContractions = "Formal tone used contractions"
    case clientCallJargon = "Client call used unexplained jargon"
    case textIntegrity = "Merged or corrupted text formatting"
}

enum TestQualityRules {
    private static let stopWords: Set<String> = [
        "the", "a", "an", "and", "or", "but", "in", "on", "at", "to", "for", "of", "with", "it", "is",
        "are", "was", "were", "be", "been", "being", "this", "that", "these", "those", "you", "your", "i",
        "me", "my", "we", "our", "they", "their", "he", "she", "them", "from", "into", "about", "what",
        "which", "when", "where", "who", "how", "why", "tell", "walk", "through", "would", "could", "should"
    ]

    private static let genericPromptWords: Set<String> = [
        "difference", "experience", "approach", "question", "answer", "elaborate", "expand", "followup",
        "specific", "example", "describe", "explain", "share", "talk", "more"
    ]

    private static let contractions = [
        "i'm", "i've", "i'd", "i'll", "we're", "we've", "we'd", "we'll",
        "it's", "that's", "there's", "what's", "who's", "let's", "can't",
        "won't", "don't", "didn't", "isn't", "aren't", "wasn't", "weren't"
    ]

    private static let knownMergedFragments = [
        "themost", "forthat", "andthe", "criticalincidents", "deploymenttechniques",
        "focusedworking", "directlydrive", "thequery", "apidesigns"
    ]

    static func assessRelevance(
        responseText: String,
        question: String,
        questionCategory: QuestionCategory,
        utteranceIntent: UtteranceIntent,
        expectedLanguage: String?,
        priorAnswer: String?
    ) -> ResponseTestResult.RelevanceSnapshot {
        let trimmedResponse = responseText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedQuestion = question.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedResponse.isEmpty else {
            return .init(score: 0, verdict: "fail", notes: ["No response text was produced."])
        }

        if trimmedResponse.hasPrefix("ERROR:") {
            return .init(score: 0, verdict: "fail", notes: ["Raw error text was returned instead of an answer."])
        }

        if ResponseQualityValidator.isLikelyCutOff(trimmedResponse, minimumWordsForSignal: 4) {
            return .init(score: 0.1, verdict: "fail", notes: ["Response appears truncated or cut off."])
        }

        var score: Float = 1.0
        var notes: [String] = []
        let responseWords = trimmedResponse.split(whereSeparator: { $0.isWhitespace }).count

        switch utteranceIntent {
        case .acknowledgement, .statement, .instruction, .scheduling, .checkIn:
            if responseWords > 24 {
                score -= 0.25
                notes.append("Conversational reply is too long for the intent.")
            }

            if let priorAnswer,
               !priorAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               responseWords > 4 {
                let priorOverlap = keywordOverlap(
                    source: meaningfulKeywords(from: priorAnswer),
                    response: meaningfulKeywords(from: trimmedResponse)
                )
                if priorOverlap == 0 && utteranceIntent == .acknowledgement {
                    score -= 0.35
                    notes.append("Acknowledgement does not reference the immediately prior answer.")
                }
            }

        case .question, .filler, .unknown:
            if questionCategory == .smallTalk {
                if responseWords > 40 {
                    score -= 0.20
                    notes.append("Small-talk response is longer than expected.")
                } else if responseWords >= 2 {
                    notes.append("Response fits the small-talk prompt naturally.")
                }
                break
            }

            let questionKeywords = meaningfulKeywords(from: trimmedQuestion, excluding: genericPromptWords)
            let responseKeywords = meaningfulKeywords(from: trimmedResponse)
            let isStoryLikeCategory: Bool = [.behavioral, .situational, .competency, .cultureFit].contains(questionCategory)
            let metricFocusedPrompt = isMetricFocusedPrompt(trimmedQuestion)

            if metricFocusedPrompt && hasConcreteMetricSignal(trimmedResponse) {
                notes.append("Metric-focused follow-up includes concrete success indicators.")
            } else if questionKeywords.count >= 2 {
                let overlap = keywordOverlap(source: questionKeywords, response: responseKeywords)
                let overlapRatio = Float(overlap) / Float(max(questionKeywords.count, 1))
                if overlap == 0 {
                    if isStoryLikeCategory && responseWords >= 40 {
                        score -= 0.15
                        notes.append("Behavioral answer uses different wording than the prompt but stays story-like.")
                    } else {
                        score -= 0.45
                        notes.append("Response is not grounded in the question keywords.")
                    }
                } else if overlapRatio < 0.25 {
                    score -= 0.20
                    notes.append("Response only weakly addresses the question keywords.")
                }
            }

            if ResponseQualityValidator.isLikelyGenericOffTopic(
                trimmedResponse,
                question: trimmedQuestion,
                expectedLanguage: expectedLanguage
            ) {
                score -= 0.45
                notes.append("Response looks generic or off-topic for the question.")
            }

            if isExplicitFollowUpPrompt(trimmedQuestion), let priorAnswer {
                let priorKeywords = meaningfulKeywords(from: priorAnswer)
                let overlap = keywordOverlap(source: priorKeywords, response: responseKeywords)
                if priorKeywords.count >= 2 && overlap == 0 {
                    score -= 0.40
                    notes.append("Follow-up answer does not build on the last substantive answer.")
                }
            }
        }

        score = max(0, min(1, score))
        let verdict: String
        switch score {
        case 0.75...:
            verdict = "pass"
        case 0.45..<0.75:
            verdict = "partial"
        default:
            verdict = "fail"
        }

        if notes.isEmpty {
            notes.append("Response is relevant to the prompt and intent.")
        }

        return .init(score: score, verdict: verdict, notes: notes)
    }

    static func hardDefects(for result: ResponseTestResult) -> [TestHardDefect] {
        var defects: [TestHardDefect] = []
        let response = result.response.trimmingCharacters(in: .whitespacesAndNewlines)

        if response.hasPrefix("ERROR:") {
            defects.append(.rawErrorLeak)
        }
        if ResponseQualityValidator.isLikelyCutOff(response, minimumWordsForSignal: 4) {
            defects.append(.truncation)
        }
        if result.qualityScore?.requiresReplacement == true {
            defects.append(.replacementRequired)
        }
        if result.relevance?.verdict == "fail" {
            defects.append(.lowRelevance)
        }
        if result.metadata.profileTone == ResponseTone.formal.displayName && hasFormalContractions(response) {
            defects.append(.formalContractions)
        }
        if result.metadata.profileMeetingType == MeetingType.clientCall.displayName &&
            ResponseQualityValidator.hasUnpromptedClientCallJargon(responseText: response, question: result.metadata.question) {
            defects.append(.clientCallJargon)
        }
        if hasTextIntegrityIssues(response) {
            defects.append(.textIntegrity)
        }

        return defects
    }

    static func hardDefectNotes(for result: ResponseTestResult) -> [String] {
        hardDefects(for: result).map(\.rawValue)
    }

    static func duplicateNormalizedReplyIssues(in results: [ResponseTestResult]) -> [String] {
        var seen: [String: Int] = [:]
        var duplicates: [String] = []

        for result in results {
            let normalized = normalizedMicroReply(result.response)
            guard !normalized.isEmpty else { continue }
            // Don't penalize thoughtful closing-question answers together with
            // transition/instruction micro-replies in the same bucket.
            if result.metadata.question.contains("Do you have any questions for us?"),
               wordCount(result.response) > 20 {
                continue
            }
            seen[normalized, default: 0] += 1
        }

        for (reply, count) in seen where count > 1 {
            duplicates.append("Repeated conversational reply \(count)x: \"\(reply)\"")
        }

        return duplicates.sorted()
    }

    static func lengthScalingIssues(in results: [ResponseTestResult]) -> [String] {
        let byLength = Dictionary(uniqueKeysWithValues: results.map { ($0.metadata.profileLength, wordCount($0.response)) })
        guard
            let concise = byLength[ResponseLength.concise.displayName],
            let detailed = byLength[ResponseLength.detailed.displayName],
            let comprehensive = byLength[ResponseLength.comprehensive.displayName]
        else {
            return ["Missing one or more length-tier responses."]
        }

        var issues: [String] = []
        if !(concise < detailed && detailed < comprehensive) {
            issues.append("Length scaling must be strictly increasing: concise < detailed < comprehensive.")
        }
        if comprehensive < 220 {
            issues.append("Comprehensive response should be at least 220 words.")
        }
        if detailed > 0 && Double(comprehensive) < Double(detailed) * 1.35 {
            issues.append("Comprehensive response should be meaningfully longer than detailed (>= 1.35x).")
        }
        return issues
    }

    static func experienceScalingIssues(in results: [ResponseTestResult]) -> [String] {
        let order = ["Junior", "Mid-Level", "Senior"]
        let byLevel = Dictionary(uniqueKeysWithValues: results.map { ($0.metadata.profileExperienceLevel, wordCount($0.response)) })
        guard order.allSatisfy({ byLevel[$0] != nil }) else {
            return ["Missing one or more experience-level responses."]
        }

        let junior = byLevel["Junior"] ?? 0
        let mid = byLevel["Mid-Level"] ?? 0
        let senior = byLevel["Senior"] ?? 0
        var issues: [String] = []
        if !(junior < mid && mid < senior) {
            issues.append("Experience responses must scale: Junior < Mid-Level < Senior.")
        }
        if senior - junior < 35 {
            issues.append("Senior response must be clearly deeper than Junior (at least +35 words).")
        }
        return issues
    }

    static func meetingTypeFootprintIssues(in results: [ResponseTestResult]) -> [String] {
        let byMeetingType = Dictionary(uniqueKeysWithValues: results.map { ($0.metadata.profileMeetingType, $0) })
        var issues: [String] = []

        if let interview = byMeetingType[MeetingType.interview.displayName], wordCount(interview.response) < 55 {
            issues.append("Interview response is too short to have a distinct interview footprint.")
        }
        if let casual = byMeetingType[MeetingType.casual.displayName], wordCount(casual.response) > 80 {
            issues.append("Casual conversation response should stay under 80 words.")
        }
        if let presentation = byMeetingType[MeetingType.presentation.displayName], wordCount(presentation.response) < 80 {
            issues.append("Presentation / Workshop response should be more developed than a normal answer.")
        }
        if let brainstorming = byMeetingType[MeetingType.brainstorming.displayName],
           !brainstorming.response.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") {
            issues.append("Brainstorming response should end with an open question.")
        }
        if let client = byMeetingType[MeetingType.clientCall.displayName],
           ResponseQualityValidator.hasUnpromptedClientCallJargon(
               responseText: client.response,
               question: client.metadata.question
           ) {
            issues.append("Client / Support Call response should avoid unexplained jargon.")
        }
        if let client = byMeetingType[MeetingType.clientCall.displayName],
           ResponseQualityValidator.hasSelfFocusedClientCallOpening(client.response) {
            issues.append("Client / Support Call response should open by addressing the client, not the speaker's credentials.")
        }

        let wordCounts = Set(results.map { wordCount($0.response) })
        if wordCounts.count < 4 {
            issues.append("Meeting types do not have sufficiently distinct response footprints.")
        }

        return issues
    }

    static func hasFormalContractions(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return contractions.contains { lowered.contains($0) }
    }

    static func hasTextIntegrityIssues(_ text: String) -> Bool {
        let lowered = text.lowercased()
        if knownMergedFragments.contains(where: { lowered.contains($0) }) {
            return true
        }

        if text.range(of: #"(^|\n)[\-•\*][A-Za-z]"#, options: .regularExpression) != nil {
            return true
        }

        if text.range(of: #"[a-z][A-Z][a-z]"#, options: .regularExpression) != nil {
            return true
        }

        return false
    }

    static func normalizedMicroReply(_ text: String) -> String {
        let lowered = text.lowercased()
        let normalized = lowered
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized
    }

    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }

    static func meaningfulKeywords(from text: String, excluding extraExclusions: Set<String> = []) -> Set<String> {
        let exclusions = stopWords.union(extraExclusions)
        let tokens = text
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
            .filter { $0.count >= 4 && !exclusions.contains($0) }
        return Set(tokens)
    }

    private static func keywordOverlap(source: Set<String>, response: Set<String>) -> Int {
        source.intersection(response).count
    }

    private static func isMetricFocusedPrompt(_ question: String) -> Bool {
        let lowered = question.lowercased()
        return lowered.contains("metric") || lowered.contains("measure success") || lowered.contains("measure impact")
    }

    private static func hasConcreteMetricSignal(_ response: String) -> Bool {
        let lowered = response.lowercased()
        let metricTerms = [
            "latency", "uptime", "throughput", "adoption", "retention", "conversion",
            "incident", "incidents", "error rate", "revenue", "cost", "volume",
            "performance", "stability", "availability", "response time", "nps"
        ]

        if metricTerms.contains(where: { lowered.contains($0) }) {
            return true
        }

        return lowered.range(of: #"\b\d+(\.\d+)?(%|x|ms|s|sec|seconds|minutes|hours|days|\$)\b"#, options: .regularExpression) != nil
    }

    static func isExplicitFollowUpPrompt(_ question: String) -> Bool {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalized = trimmed
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "  ", with: " ")

        let exactFollowUps: Set<String> = [
            "and?", "so?", "really?", "can you elaborate on that?",
            "tell me more", "expand on that", "what metrics did you use to measure success?"
        ]
        if exactFollowUps.contains(normalized) {
            return true
        }

        let phraseMarkers = [
            "elaborate", "expand on", "tell me more", "what specifically",
            "what metrics", "what did you use", "what would you do differently",
            "what about the other thing"
        ]

        return phraseMarkers.contains { normalized.contains($0) }
    }

    // MARK: - New Validation Rules (2026-04-05)

    /// Detects verbatim phrase repetition across multiple responses.
    /// Returns list of duplicated phrases with occurrence count.
    static func verbatimDuplicates(in results: [ResponseTestResult]) -> [String] {
        var phraseOccurrences: [String: Int] = [:]
        var duplicates: [String] = []
        
        // Track all sentences/phrases from each response
        for result in results {
            let sentences = result.response
                .components(separatedBy: CharacterSet(charactersIn: ".!?\n"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.count > 10 } // Only track substantive phrases (10+ chars)
            
            for sentence in sentences {
                let normalized = sentence.lowercased()
                phraseOccurrences[normalized, default: 0] += 1
            }
        }
        
        // Flag any phrase that appears 2+ times
        for (phrase, count) in phraseOccurrences where count >= 2 {
            duplicates.append("Verbatim phrase repeated \(count)x: \"\(phrase.prefix(60))...\"")
        }
        
        return duplicates.sorted()
    }
    
    /// Validates that experience level responses meet minimum word count requirements.
    /// Junior: 60-140 | Mid: 90-200 | Senior: 130-320
    static func experienceLevelWordCountIssues(in results: [ResponseTestResult]) -> [String] {
        var issues: [String] = []

        for result in results {
            let level = result.metadata.profileExperienceLevel
            let words = wordCount(result.response)

            switch level {
            case "Junior":
                if words < 60 {
                    issues.append("Junior response too short: \(words) words (min: 60)")
                } else if words > 140 {
                    issues.append("Junior response too long: \(words) words (max: 140) — junior answers must be tight and focused")
                }
            case "Mid-Level":
                if words < 90 {
                    issues.append("Mid-Level response too short: \(words) words (min: 90)")
                } else if words > 200 {
                    issues.append("Mid-Level response too long: \(words) words (max: 200) — should be less comprehensive than Senior")
                }
            case "Senior":
                if words < 130 {
                    issues.append("Senior response too short: \(words) words (min: 130) — not showing senior depth")
                } else if words > 320 {
                    issues.append("Senior response too long: \(words) words (max: 320)")
                }
            default:
                break
            }
        }

        return issues
    }
    
    /// Validates meeting type responses meet target word counts.
    static func meetingTypeWordCountIssues(in results: [ResponseTestResult]) -> [String] {
        var issues: [String] = []
        
        for result in results {
            let type = result.metadata.profileMeetingType
            let words = wordCount(result.response)
            
            switch type {
            case "Business Meeting":
                if words > 90 {
                    issues.append("Business Meeting response too long: \(words) words (target: 50-80 for experience questions)")
                }
            case "Casual Conversation":
                if words > 90 {
                    issues.append("Casual Conversation response too long: \(words) words (target: under 80)")
                }
            case "Client / Support Call":
                // Check if response starts with credentials instead of client needs
                let firstSentence = result.response
                    .components(separatedBy: CharacterSet(charactersIn: ".!?\n"))
                    .first?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let startsWithSelf = firstSentence.lowercased().hasPrefix("i") ||
                                    firstSentence.lowercased().contains("my experience") ||
                                    firstSentence.lowercased().contains("i've worked")
                if startsWithSelf {
                    issues.append("Client Call starts with credentials instead of client needs: \"\(firstSentence.prefix(50))...\"")
                }
            default:
                break
            }
        }
        
        return issues
    }
    
    /// Detects if non-question responses all use the same few words (robotic repetition).
    static func roboticNonQuestionResponses(in results: [ResponseTestResult]) -> [String] {
        let nonQuestionResults = results.filter {
            $0.metadata.questionCategory == "General" || 
            $0.metadata.questionCategory == "Small Talk" ||
            $0.metadata.question.count < 15 // Very short inputs
        }
        
        guard nonQuestionResults.count >= 3 else { return [] }
        
        var responseCounts: [String: Int] = [:]
        for result in nonQuestionResults {
            let normalized = result.response
                .lowercased()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            responseCounts[normalized, default: 0] += 1
        }
        
        // If 90%+ of non-question responses are the same 2 phrases, flag it
        let mostCommonCount = responseCounts.values.max() ?? 0
        let totalCount = nonQuestionResults.count
        if Double(mostCommonCount) / Double(totalCount) >= 0.5 {
            let mostCommonPhrase = responseCounts.max(by: { $0.value < $1.value })?.key ?? ""
            return ["Robotic repetition: 50%+ of non-question responses use: \"\(mostCommonPhrase)\""]
        }
        
        return []
    }

    // MARK: - Buzzword / Phrase Policy Enforcement

    private static let bannedBuzzwords: [String] = [
        "fire away",
        "move the needle",
        "boil the ocean",
        "synergize",
        "synergies",
        "circle back",
        "deep dive",       // As standalone, not in "deep dive into" context
        "stakeholder alignment",
        "leverage our",
        "leverage the",
        "leverage their",
        "leverage this",
        "leverage that",
    ]

    /// Scans all responses for banned corporate buzzwords and permanently banned phrases.
    /// Returns a list of violations with the response excerpt for context.
    static func buzzwordIssues(in results: [ResponseTestResult]) -> [String] {
        var issues: [String] = []
        for result in results {
            let lowered = result.response.lowercased()
            for phrase in bannedBuzzwords {
                if lowered.contains(phrase) {
                    let excerpt = String(result.response.prefix(80))
                    issues.append("Banned phrase '\(phrase)' found in response: \"\(excerpt)...\"")
                }
            }
        }
        return issues
    }

    /// Specifically checks that the phrase "Fire away" never appears in any response.
    /// This is a hard ban — the phrase is forbidden at all times.
    static func fireAwayViolations(in results: [ResponseTestResult]) -> [String] {
        var violations: [String] = []
        for result in results {
            if result.response.lowercased().contains("fire away") {
                violations.append(
                    "CRITICAL: 'Fire away' used in response to: \"\(result.metadata.question.prefix(60))\"\n  → \(result.response.prefix(100))"
                )
            }
        }
        return violations
    }
}
