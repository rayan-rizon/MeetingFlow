import Foundation
import NaturalLanguage

// MARK: - ResponseQualityValidator

/// Lightweight, synchronous post-generation quality validator.
/// Runs pure heuristics on completed response text — no API calls needed.
/// Returns an adjusted confidence score based on detected quality issues.
/// Mid-stream health status for early degenerate output detection.
public enum StreamHealth: Sendable {
    case healthy
    case warning
    case degenerate
}

public struct ResponseQualityScore: Sendable {
    public let baseConfidence: Float
    public let lengthAdherencePenalty: Float
    public let fillerPenalty: Float
    public let placeholderPenalty: Float
    public let questionEchoPenalty: Float
    public let substancePenalty: Float
    public let languageMismatchPenalty: Float
    public let coherencePenalty: Float

    public var totalPenalty: Float {
        lengthAdherencePenalty + fillerPenalty + placeholderPenalty +
        questionEchoPenalty + substancePenalty + languageMismatchPenalty +
        coherencePenalty
    }

    public var adjustedConfidence: Float {
        max(0.0, baseConfidence - totalPenalty)
    }

    /// Whether the response quality is too low and should trigger regeneration or template fallback.
    /// Threshold kept intentionally low (0.25) — only truly degenerate output should fall back.
    public var requiresReplacement: Bool {
        adjustedConfidence < 0.25
    }
}

public enum ResponseQualityValidator {

    // MARK: - Main Validation

    /// Validate a completed AI response and return an adjusted quality score.
    public static func validate(
        _ responseText: String,
        question: String,
        policy: AdaptiveResponsePolicy,
        expectedLanguage: String?,
        baseConfidence: Float = 0.85
    ) -> ResponseQualityScore {
        let trimmed = responseText.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = trimmed.split(whereSeparator: { $0.isWhitespace })
        let wordCount = words.count

        let lengthPenalty = checkLengthAdherence(wordCount: wordCount, policy: policy)
        let fillerPenalty = checkFillerOpening(trimmed)
        let placeholderPenalty = checkPlaceholders(trimmed)
        let echoPenalty = checkQuestionEcho(responseText: trimmed, question: question)
        let substancePenalty = checkMinimumSubstance(wordCount: wordCount, band: policy.band)
        let langPenalty = checkLanguageMismatch(responseText: trimmed, expectedLanguage: expectedLanguage)

        return ResponseQualityScore(
            baseConfidence: baseConfidence,
            lengthAdherencePenalty: lengthPenalty,
            fillerPenalty: fillerPenalty,
            placeholderPenalty: placeholderPenalty,
            questionEchoPenalty: echoPenalty,
            substancePenalty: substancePenalty,
            languageMismatchPenalty: langPenalty,
            coherencePenalty: 0.0
        )
    }

    /// Attempt to auto-fix common quality issues (filler stripping, placeholder removal).
    /// Returns the cleaned text.
    public static func autoFix(_ responseText: String) -> String {
        var text = responseText

        // Strip filler openings
        for filler in fillerPhrases {
            if text.lowercased().hasPrefix(filler.lowercased()) {
                text = String(text.dropFirst(filler.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                // Capitalize the new first character
                if let first = text.first {
                    text = first.uppercased() + text.dropFirst()
                }
                break
            }
        }

        // Remove placeholder brackets
        text = text.replacingOccurrences(
            of: #"\[(?:Company Name|Insert|Your|X|Company|Role|Position|Team|Project|Name|Placeholder).*?\]"#,
            with: "",
            options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        return text
    }

    // MARK: - Individual Checks

    /// Check if word count falls within the policy's min/max range.
    private static func checkLengthAdherence(wordCount: Int, policy: AdaptiveResponsePolicy) -> Float {
        if wordCount < policy.minWords || wordCount > policy.maxWords {
            return 0.05  // Soft signal only — word count ranges are approximate targets
        }
        return 0.0
    }

    /// Check if the response opens with a common filler phrase.
    private static func checkFillerOpening(_ text: String) -> Float {
        let lowered = text.lowercased()
        for filler in fillerPhrases {
            if lowered.hasPrefix(filler.lowercased()) {
                return 0.15
            }
        }
        return 0.0
    }

    /// Check for placeholder brackets like [Company Name], [Insert X], etc.
    private static func checkPlaceholders(_ text: String) -> Float {
        let pattern = #"\[(?:Company|Insert|Your|X|Role|Position|Team|Project|Name|Placeholder).*?\]"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
           regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil {
            return 0.25
        }
        return 0.0
    }

    /// Check if the first sentence of the response echoes the question.
    private static func checkQuestionEcho(responseText: String, question: String) -> Float {
        guard !question.isEmpty else { return 0.0 }

        // Extract first sentence of response
        let firstSentence: String
        if let dotIndex = responseText.firstIndex(of: ".") {
            firstSentence = String(responseText[...dotIndex]).lowercased()
        } else if let questionMark = responseText.firstIndex(of: "?") {
            firstSentence = String(responseText[...questionMark]).lowercased()
        } else {
            // No sentence ender — use first 100 chars
            firstSentence = String(responseText.prefix(100)).lowercased()
        }

        let questionLower = question.lowercased()
        let questionWords = Set(questionLower.split(whereSeparator: { $0.isWhitespace }).map(String.init))
        let responseWords = Set(firstSentence.split(whereSeparator: { $0.isWhitespace }).map(String.init))

        guard !questionWords.isEmpty else { return 0.0 }

        let overlap = Double(questionWords.intersection(responseWords).count) / Double(questionWords.count)
        // If > 70% of question words appear in the first sentence, it's likely an echo
        if overlap > 0.70 {
            return 0.10
        }
        return 0.0
    }

    /// Check minimum substance — very short responses for standard/expanded bands are suspect.
    private static func checkMinimumSubstance(wordCount: Int, band: AdaptiveResponseBand) -> Float {
        switch band {
        case .standard, .expanded:
            if wordCount < 10 { return 0.30 }
        case .short:
            if wordCount < 5 { return 0.20 }
        case .micro:
            break // micro can be very short
        }
        return 0.0
    }

    /// Check if response language matches expected conversation language.
    private static func checkLanguageMismatch(responseText: String, expectedLanguage: String?) -> Float {
        guard let expected = expectedLanguage, !expected.isEmpty, expected != "en" else {
            return 0.0 // Skip check for English or when no expectation
        }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(responseText.prefix(200)))
        guard let detected = recognizer.dominantLanguage else { return 0.0 }

        let detectedCode = detected.rawValue.prefix(2).lowercased()
        let expectedCode = expected.prefix(2).lowercased()

        if detectedCode != expectedCode {
            return 0.20
        }
        return 0.0
    }

    // MARK: - Mid-Stream Health Check

    /// Lightweight checkpoint called during streaming to detect degenerate output early.
    /// Checks for repetition, language mismatch, and off-topic drift.
    public static func streamCheckpoint(
        _ partialText: String,
        question: String,
        expectedLanguage: String?
    ) -> StreamHealth {
        let length = partialText.count
        guard length >= 100 else { return .healthy }

        // Repetition detection: compare trailing windows
        if length >= 100 {
            let threshold = AppConfig.streamRepetitionThreshold
            let windowSize = 50
            let text = partialText
            let endIndex = text.endIndex

            // Get last 50 chars and preceding 50 chars
            let lastStart = text.index(endIndex, offsetBy: -windowSize, limitedBy: text.startIndex) ?? text.startIndex
            let lastWindow = String(text[lastStart..<endIndex])

            let prevEnd = lastStart
            let prevStart = text.index(prevEnd, offsetBy: -windowSize, limitedBy: text.startIndex) ?? text.startIndex
            let prevWindow = String(text[prevStart..<prevEnd])

            if !prevWindow.isEmpty {
                let similarity = jaccardCharSimilarity(prevWindow, lastWindow)
                if similarity > threshold {
                    // Check a third window for confirmation
                    if length >= 150 {
                        let thirdEnd = prevStart
                        let thirdStart = text.index(thirdEnd, offsetBy: -windowSize, limitedBy: text.startIndex) ?? text.startIndex
                        let thirdWindow = String(text[thirdStart..<thirdEnd])
                        if !thirdWindow.isEmpty && jaccardCharSimilarity(thirdWindow, lastWindow) > threshold {
                            return .degenerate
                        }
                    }
                    return .warning
                }
            }
        }

        // Language mismatch detection (after 100+ chars)
        if let expected = expectedLanguage, !expected.isEmpty, expected != "en" {
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(String(partialText.prefix(300)))
            if let detected = recognizer.dominantLanguage {
                let detectedCode = detected.rawValue.prefix(2).lowercased()
                let expectedCode = expected.prefix(2).lowercased()
                if detectedCode != expectedCode {
                    return .degenerate
                }
            }
        }

        // Off-topic detection (after 150+ chars): check if any question keywords appear
        if length >= 150 {
            let questionWords = Set(
                question.lowercased()
                    .split(whereSeparator: { $0.isWhitespace })
                    .map(String.init)
                    .filter { $0.count > 3 } // Skip short words like "the", "is", "a"
            )
            if questionWords.count >= 3 {
                let responseLower = partialText.lowercased()
                let matchCount = questionWords.filter { responseLower.contains($0) }.count
                if matchCount == 0 {
                    return .warning
                }
            }
        }

        return .healthy
    }

    // MARK: - Session Coherence

    /// Check if a new response is too similar to recent previous responses in the session.
    /// Returns a penalty if the AI is repeating near-identical content across different questions.
    /// Uses a high similarity threshold (0.82) because interview responses legitimately share vocabulary.
    public static func checkSessionCoherence(
        newResponse: String,
        previousResponses: [String]
    ) -> Float {
        guard !previousResponses.isEmpty else { return 0.0 }

        // Filter out very common words that inflate false-positive similarity
        let stopWords: Set<String> = ["the", "a", "an", "and", "or", "but", "in", "on", "at", "to", "for",
                                      "of", "with", "it", "is", "i", "my", "was", "are", "be", "have",
                                      "had", "do", "did", "that", "this", "we", "you", "they", "me",
                                      "he", "she", "from", "by", "as", "not", "so", "if",  "can"]

        let newWords = Set(
            newResponse.lowercased()
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
                .filter { $0.count >= 4 && !stopWords.contains($0) }  // Meaningful words only
        )
        guard newWords.count >= 8 else { return 0.0 } // Too short to compare meaningfully

        for previous in previousResponses {
            let prevWords = Set(
                previous.lowercased()
                    .split(whereSeparator: { $0.isWhitespace })
                    .map(String.init)
                    .filter { $0.count >= 4 && !stopWords.contains($0) }
            )
            guard prevWords.count >= 8 else { continue }
            let intersection = newWords.intersection(prevWords).count
            let union = newWords.union(prevWords).count
            guard union > 0 else { continue }
            let similarity = Double(intersection) / Double(union)
            // Only flag near-identical responses (82%+ overlap of meaningful words)
            if similarity > 0.82 {
                return 0.05   // Soft signal only — model will naturally diversify
            }
        }
        return 0.0
    }

    // MARK: - Helpers

    /// Jaccard character n-gram similarity for repetition detection.
    private static func jaccardCharSimilarity(_ a: String, _ b: String) -> Double {
        let aChars = Set(a.lowercased())
        let bChars = Set(b.lowercased())
        guard !aChars.isEmpty || !bChars.isEmpty else { return 0 }
        let intersection = aChars.intersection(bChars).count
        let union = aChars.union(bChars).count
        guard union > 0 else { return 0 }
        return Double(intersection) / Double(union)
    }

    // MARK: - Constants

    private static let fillerPhrases: [String] = [
        "Great question!",
        "Great question.",
        "That's a great question",
        "Certainly!",
        "Certainly,",
        "Absolutely!",
        "Absolutely,",
        "Sure!",
        "Sure,",
        "Of course!",
        "Of course,",
        "That's an excellent question",
        "What a great question",
        "I'm glad you asked",
        "Thanks for asking",
        "Thank you for asking",
        "Well, that's a really good question",
        "So, great question",
    ]
}
