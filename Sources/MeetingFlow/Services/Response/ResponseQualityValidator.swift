import Foundation
import NaturalLanguage
#if canImport(MeetingFlowCore)
import MeetingFlowCore   // Shared Rust core (UniFFI) — pure quality heuristics
#endif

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
    public let truncationPenalty: Float

    public var totalPenalty: Float {
        lengthAdherencePenalty + fillerPenalty + placeholderPenalty +
        questionEchoPenalty + substancePenalty + languageMismatchPenalty +
        coherencePenalty + truncationPenalty
    }

    public var adjustedConfidence: Float {
        max(0.0, baseConfidence - totalPenalty)
    }

    /// Whether the response quality is too low and should trigger regeneration or template fallback.
    /// Threshold kept intentionally low (0.25) — only truly degenerate output should fall back.
    public var requiresReplacement: Bool {
        adjustedConfidence < 0.25 || truncationPenalty >= 0.35
    }
}

public enum ResponseQualityValidator {

    private static let clientCallJargonTerms: [String] = [
        "kafka", "kubernetes", "redis", "cassandra", "graphql", "microservices",
        "event-driven", "latency", "throughput", "sharding", "cqrs", "saga",
        "distributed tracing", "grpc", "terraform", "helm", "istio"
    ]

    private static let clientCallSelfFocusedPrefixes: [String] = [
        "i have experience with",
        "i have a lot of experience",
        "my experience with",
        "my background in",
        "in my experience,",
        "i've spent years",
        "i've worked extensively",
        "i've been doing this",
        "i spent several years",
        "i led the",
        "i built the",
        "i managed the",
        "at my previous company",
        "at my last company"
    ]
    private static let clientCallPreferredOpeners: [String] = [
        "absolutely", "happy to help", "it sounds like", "from your perspective",
        "for your situation", "the key thing for you", "that makes sense"
    ]

    private static let knownMergedFragments: [String] = [
        "thekey", "themost", "focuson", "goingwell", "digginginto", "directlytranslates",
        "toreproduce", "confirmthe", "meantthat", "duringpeak", "wherethe",
        "increasedoperational", "latencyona", "stabledelivery", "criticalincidents",
        "apidesigns", "directlydrive", "thismeant", "thisallowed", "myapproach",
        "asituation", "irecall", "forthat", "andthe"
    ]

    // MARK: - Relevance Guard

    /// Detect short, generic acknowledgements that fail to answer the actual question.
    public static func isLikelyGenericOffTopic(
        _ responseText: String,
        question: String,
        expectedLanguage: String?
    ) -> Bool {
        let response = responseText.trimmingCharacters(in: .whitespacesAndNewlines)
        let questionTrimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !response.isEmpty, !questionTrimmed.isEmpty else { return false }

        // Only run this strict check for English-like content for now.
        if let expectedLanguage, !expectedLanguage.isEmpty, expectedLanguage != "en" {
            return false
        }

        let responseLower = response.lowercased()
        let responseWords = responseLower.split(whereSeparator: { $0.isWhitespace }).count

        let genericOpeners = [
            "that sounds like",
            "sounds like a great",
            "great plan",
            "that's a great",
            "good plan",
            "excellent plan"
        ]
        let hasGenericOpening = genericOpeners.contains { responseLower.contains($0) }

        let stopWords: Set<String> = [
            "the", "a", "an", "and", "or", "but", "in", "on", "at", "to", "for", "of", "with", "it", "is",
            "are", "was", "were", "be", "been", "being", "this", "that", "these", "those", "you", "your", "i"
        ]
        let questionKeywords = Set(
            questionTrimmed
                .lowercased()
                .split(whereSeparator: { $0.isWhitespace })
                .map { $0.trimmingCharacters(in: .punctuationCharacters) }
                .filter { $0.count > 3 && !stopWords.contains($0) }
        )

        guard questionKeywords.count >= 3 else { return false }

        let keywordMatches = questionKeywords.filter { responseLower.contains($0) }.count

        // Very short responses with no keyword grounding are likely off-topic,
        // EXCEPT if they are complete sentences that don't match generic acknowledgement patterns.
        let isCompleteSentence = responseLower.contains(".") || responseLower.contains("!") || responseLower.contains("?")
        
        if keywordMatches == 0 && responseWords <= 14 && !isCompleteSentence {
            return true
        }

        // Generic acknowledgement-style openings should be rejected only when they
        // are both short AND fully detached from question keywords AND not a complete thought.
        if hasGenericOpening && responseWords <= 24 && keywordMatches == 0 && !isCompleteSentence {
            return true
        }

        return false
    }

    // MARK: - Client Call Guard

    public static func hasUnpromptedClientCallJargon(
        responseText: String,
        question: String
    ) -> Bool {
        let response = responseText.lowercased()
        let prompt = question.lowercased()

        return clientCallJargonTerms.contains { jargon in
            response.contains(jargon) && !prompt.contains(jargon)
        }
    }

    public static func hasSelfFocusedClientCallOpening(_ responseText: String) -> Bool {
        let opening = responseText
            .split(whereSeparator: { ".!?".contains($0) })
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""

        guard !opening.isEmpty else { return false }
        if clientCallPreferredOpeners.contains(where: { opening.hasPrefix($0) }) {
            return false
        }
        return clientCallSelfFocusedPrefixes.contains { opening.hasPrefix($0) }
    }

    public static func hasTextIntegrityIssues(_ responseText: String) -> Bool {
        let lowered = responseText.lowercased()
        if knownMergedFragments.contains(where: { lowered.contains($0) }) {
            return true
        }

        if responseText.range(of: #"(^|\n)[\-•\*][A-Za-z]"#, options: .regularExpression) != nil {
            return true
        }

        if responseText.range(of: #"[a-z][A-Z][a-z]"#, options: .regularExpression) != nil {
            return true
        }

        return false
    }

    // MARK: - Main Validation

    /// Validate a completed AI response and return an adjusted quality score.
    /// Delegates the pure heuristics to the shared Rust core; the
    /// `NLLanguageRecognizer` language detection stays native (the detected code
    /// is passed into Rust). Native algorithm kept as `validateNative` for #else
    /// builds and parity testing.
    public static func validate(
        _ responseText: String,
        question: String,
        policy: AdaptiveResponsePolicy,
        expectedLanguage: String?,
        baseConfidence: Float = 0.85
    ) -> ResponseQualityScore {
        #if canImport(MeetingFlowCore)
        let trimmed = responseText.trimmingCharacters(in: .whitespacesAndNewlines)
        // Language detection stays native — detect the response's dominant
        // language only when a non-English language is expected (matches the
        // native `checkLanguageMismatch` short-circuit), then hand the code to Rust.
        let detectedLanguage = detectDominantLanguageForMismatch(trimmed, expectedLanguage: expectedLanguage)
        let score = MeetingFlowCore.validateResponseQuality(
            responseText: trimmed,
            question: question,
            minWords: Int32(policy.minWords),
            maxWords: Int32(policy.maxWords),
            band: policy.band.toRust(),
            isBrief: policy.isBrief,
            isRolePlay: AdaptiveResponsePolicy.isRolePlay(question),
            expectedLanguage: expectedLanguage,
            detectedResponseLanguage: detectedLanguage,
            baseConfidence: baseConfidence
        )
        return score.toSwift()
        #else
        return validateNative(responseText, question: question, policy: policy, expectedLanguage: expectedLanguage, baseConfidence: baseConfidence)
        #endif
    }

    /// Native validator (source of truth for parity tests).
    static func validateNative(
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
        let blocklistPenalty = checkVerbatimBlocklist(trimmed)
        let duplicateSentencePenalty = checkDuplicateSentences(trimmed)
        let placeholderPenalty = checkPlaceholders(trimmed)
        let echoPenalty = checkQuestionEcho(responseText: trimmed, question: question)
        let isRolePlay = AdaptiveResponsePolicy.isRolePlay(question)
        let substancePenalty = checkMinimumSubstance(wordCount: wordCount, band: policy.band, text: trimmed, isRolePlay: isRolePlay)
        let langPenalty = checkLanguageMismatch(responseText: trimmed, expectedLanguage: expectedLanguage)
        let truncationPenalty = checkTruncationArtifact(trimmed, policy: policy, isRolePlay: isRolePlay)

        return ResponseQualityScore(
            baseConfidence: baseConfidence,
            lengthAdherencePenalty: lengthPenalty,
            fillerPenalty: fillerPenalty + blocklistPenalty + duplicateSentencePenalty,
            placeholderPenalty: placeholderPenalty,
            questionEchoPenalty: echoPenalty,
            substancePenalty: substancePenalty,
            languageMismatchPenalty: langPenalty,
            coherencePenalty: 0.0,
            truncationPenalty: truncationPenalty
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
        
        // Strip verbatim blocklist phrases (can be anywhere in body)
        for verbatim in verbatimBlocklist {
            text = text.replacingOccurrences(of: verbatim, with: "", options: .caseInsensitive)
            // also remove any double spaces left behind
            text = text.replacingOccurrences(of: "  ", with: " ")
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
        if wordCount < policy.minWords {
            let ratio = Double(wordCount) / Double(max(1, policy.minWords))
            if ratio < 0.35 { return 0.45 }
            if ratio < 0.60 { return 0.30 }
            return 0.15
        }

        if wordCount > policy.maxWords {
            let ratio = Double(wordCount) / Double(max(1, policy.maxWords))
            if ratio > 1.6 { return 0.20 }
            return 0.08
        }
        return 0.0
    }
    
    /// Check for exact-match systemic filler phrases injected anywhere in the body.
    private static func checkVerbatimBlocklist(_ text: String) -> Float {
        for verbatim in verbatimBlocklist {
            if text.lowercased().contains(verbatim.lowercased()) {
                return 0.25 // High enough to trigger requiresReplacement
            }
        }
        return 0.0
    }
    
    /// Check for duplicated sentences (verbatim repetition) within the same response text.
    private static func checkDuplicateSentences(_ text: String) -> Float {
        // Split text into sentences using standard punctuation.
        let rawSentences = text.components(separatedBy: CharacterSet(charactersIn: ".?!"))
        
        var seenHashes = Set<Int>()
        for raw in rawSentences {
            let normalized = raw.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .joined()
            
            // Only check substantial sentences (at least approx 5 words)
            guard normalized.count >= 25 else { continue }
            
            let hash = normalized.hashValue
            
            if seenHashes.contains(hash) {
                return 0.30 // Major penalty for duplicated sentence
            }
            seenHashes.insert(hash)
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
        let pattern = #"\[(?:Company|Insert|Your|X|Role|Position|Team|Project|Name|Placeholder|Previous|Specific|mention).*?\]"#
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
    private static func checkMinimumSubstance(wordCount: Int, band: AdaptiveResponseBand, text: String, isRolePlay: Bool = false) -> Float {
        // If it's a complete sentence (ends in . ! ?), allow even short responses for all bands.
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isComplete = trimmed.hasSuffix(".") || trimmed.hasSuffix("!") || trimmed.hasSuffix("?")
        
        if isRolePlay && wordCount >= 3 && isComplete {
            return 0.0
        }
        
        switch band {
        case .standard, .expanded:
            if wordCount < 5 { return 0.40 } // Extremely short is still bad
            if wordCount < 10 && !isComplete { return 0.30 }
        case .short:
            if wordCount < 3 { return 0.20 }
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

        guard let detected = detectDominantLanguageForMismatch(responseText, expectedLanguage: expectedLanguage) else {
            return 0.0
        }

        let detectedCode = detected.prefix(2).lowercased()
        let expectedCode = expected.prefix(2).lowercased()

        if detectedCode != expectedCode {
            return 0.20
        }
        return 0.0
    }

    /// Native `NLLanguageRecognizer` dominant-language detection over the response
    /// (first 200 chars), short-circuiting to `nil` for English / no-expectation
    /// cases exactly as the native `checkLanguageMismatch` does. Stays native by
    /// design (the Rust core consumes the resulting language code).
    private static func detectDominantLanguageForMismatch(_ responseText: String, expectedLanguage: String?) -> String? {
        guard let expected = expectedLanguage, !expected.isEmpty, expected != "en" else {
            return nil
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(responseText.prefix(200)))
        return recognizer.dominantLanguage?.rawValue
    }

    /// Detect likely cut-off outputs (e.g. dangling endings, unbalanced markdown, abrupt truncation).
    private static func checkTruncationArtifact(_ text: String, policy: AdaptiveResponsePolicy, isRolePlay: Bool = false) -> Float {
        let minWordsForSignal = max(4, min(24, policy.minWords / 3))
        return isLikelyCutOff(text, minimumWordsForSignal: minWordsForSignal, policy: policy, isRolePlay: isRolePlay) ? 0.45 : 0.0
    }

    /// Public helper used by runtime and test harness to reject incomplete outputs.
    /// Delegates to the shared Rust core; native algorithm kept as
    /// `isLikelyCutOffNative` for #else builds and parity testing.
    public static func isLikelyCutOff(
        _ responseText: String,
        minimumWordsForSignal: Int = 6,
        policy: AdaptiveResponsePolicy? = nil,
        isRolePlay: Bool = false
    ) -> Bool {
        #if canImport(MeetingFlowCore)
        return MeetingFlowCore.qualityIsLikelyCutOff(
            responseText: responseText,
            minimumWordsForSignal: Int32(minimumWordsForSignal),
            isBrief: policy?.isBrief ?? false,
            isRolePlay: isRolePlay,
            hasPolicy: policy != nil
        )
        #else
        return isLikelyCutOffNative(responseText, minimumWordsForSignal: minimumWordsForSignal, policy: policy, isRolePlay: isRolePlay)
        #endif
    }

    /// Native cut-off heuristic (source of truth for parity tests).
    static func isLikelyCutOffNative(
        _ responseText: String,
        minimumWordsForSignal: Int = 6,
        policy: AdaptiveResponsePolicy? = nil,
        isRolePlay: Bool = false
    ) -> Bool {
        let trimmed = responseText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        if trimmed.hasPrefix("ERROR:") {
            return true
        }

        let words = trimmed.split(whereSeparator: { $0.isWhitespace })
        let wordCount = words.count
        guard wordCount >= minimumWordsForSignal else {
            return false
        }

        if hasUnbalancedDelimiters(trimmed) {
            return true
        }

        let strippedLast = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let lastCharacter = strippedLast.last else { return false }
        let hardStopCharacters: Set<Character> = [".", "!", "?", ")", "]", "}", "\"", "'"]
        let suspiciousEndCharacters: Set<Character> = [",", ":", ";", "-", "(", "[", "{", "`", "/", "\\"]

        if suspiciousEndCharacters.contains(lastCharacter) {
            return true
        }

        let lines = strippedLast.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let listLineCount = lines.filter { line in
            line.hasPrefix("- ") || line.hasPrefix("* ") || line.range(of: #"^[0-9]+\.\s"#, options: .regularExpression) != nil
        }.count

        let trailingWord = words.last.map { String($0).lowercased().trimmingCharacters(in: .punctuationCharacters) } ?? ""
        if trailingConnectorWords.contains(trailingWord) {
            return true
        }

        if hardStopCharacters.contains(lastCharacter) {
            return false
        }

        let hasSentenceEnding = strippedLast.contains(".") || strippedLast.contains("!") || strippedLast.contains("?")
        if listLineCount >= 2 {
            return false
        }

        if let lastSentenceEnd = strippedLast.lastIndex(where: { $0 == "." || $0 == "!" || $0 == "?" }) {
            let trailingStart = strippedLast.index(after: lastSentenceEnd)
            let trailingFragment = strippedLast[trailingStart...].trimmingCharacters(in: .whitespacesAndNewlines)
            let trailingWords = trailingFragment.split(whereSeparator: { $0.isWhitespace }).count
            if trailingWords >= 2 {
                return true
            }
        }

        if !hasSentenceEnding && wordCount >= minimumWordsForSignal + 8 {
            return true
        }

        // For micro/short bands or role-play, allow missing punctuation as long as it's not mid-sentence.
        if let policy, (policy.isBrief || isRolePlay), wordCount <= 12 {
            return false
        }

        return CharacterSet.letters.contains(lastCharacter.unicodeScalars.first!) && !hasSentenceEnding
    }

    private static func hasUnbalancedDelimiters(_ text: String) -> Bool {
        if count(of: "**", in: text) % 2 != 0 { return true }
        if count(of: "`", in: text) % 2 != 0 { return true }
        if text.filter({ $0 == "[" }).count > text.filter({ $0 == "]" }).count { return true }
        if text.filter({ $0 == "(" }).count > text.filter({ $0 == ")" }).count { return true }
        if text.filter({ $0 == "{" }).count > text.filter({ $0 == "}" }).count { return true }
        return false
    }

    private static func count(of token: String, in text: String) -> Int {
        guard !token.isEmpty else { return 0 }
        return text.components(separatedBy: token).count - 1
    }

    // MARK: - Mid-Stream Health Check

    /// Lightweight checkpoint called during streaming to detect degenerate output early.
    /// Checks for repetition, language mismatch, and off-topic drift.
    /// Delegates the pure logic to the shared Rust core; the
    /// `NLLanguageRecognizer` detection stays native (the detected code is passed
    /// into Rust). Native algorithm kept as `streamCheckpointNative`.
    public static func streamCheckpoint(
        _ partialText: String,
        question: String,
        expectedLanguage: String?
    ) -> StreamHealth {
        #if canImport(MeetingFlowCore)
        // Language detection stays native — detect the partial's dominant language
        // only when a non-English language is expected (matches the native path),
        // then hand the code to Rust.
        let detectedLanguage = detectDominantPartialLanguage(partialText, expectedLanguage: expectedLanguage)
        return MeetingFlowCore.qualityStreamCheckpoint(
            partialText: partialText,
            question: question,
            expectedLanguage: expectedLanguage,
            detectedPartialLanguage: detectedLanguage
        ).toSwift()
        #else
        return streamCheckpointNative(partialText, question: question, expectedLanguage: expectedLanguage)
        #endif
    }

    /// Native `NLLanguageRecognizer` dominant-language detection over the partial
    /// stream (first 300 chars), short-circuiting to `nil` for English /
    /// no-expectation cases exactly as the native `streamCheckpoint` does.
    private static func detectDominantPartialLanguage(_ partialText: String, expectedLanguage: String?) -> String? {
        guard let expected = expectedLanguage, !expected.isEmpty, expected != "en" else {
            return nil
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(partialText.prefix(300)))
        return recognizer.dominantLanguage?.rawValue
    }

    /// Native mid-stream health check (source of truth for parity tests).
    static func streamCheckpointNative(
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
    /// Delegates to the shared Rust core; native algorithm kept as
    /// `checkSessionCoherenceNative` for #else builds and parity testing.
    public static func checkSessionCoherence(
        newResponse: String,
        previousResponses: [String]
    ) -> Float {
        #if canImport(MeetingFlowCore)
        return MeetingFlowCore.qualityCheckSessionCoherence(
            newResponse: newResponse,
            previousResponses: previousResponses
        )
        #else
        return checkSessionCoherenceNative(newResponse: newResponse, previousResponses: previousResponses)
        #endif
    }

    /// Native session-coherence heuristic (source of truth for parity tests).
    static func checkSessionCoherenceNative(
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

    // MARK: - Format Compliance Checks (for test evaluation)

    /// Check if response uses bullet points when expected.
    /// Returns true if formatting matches expectation.
    public static func checkBulletPointCompliance(
        _ text: String,
        shouldUseBullets: Bool
    ) -> Bool {
        let bulletPatterns = ["^\\s*[-•*]", "^\\s*[0-9]+\\."]
        let hasBullets = text.split(separator: "\n").contains { line in
            bulletPatterns.contains { pattern in
                guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
                return regex.firstMatch(in: String(line), range: NSRange(String(line).startIndex..., in: String(line))) != nil
            }
        }
        
        // If expected bullets: response should have bullets
        // If bullets not expected: response can have them (flexible)
        if shouldUseBullets {
            return hasBullets
        }
        return true  // Always pass if bullets not required
    }

    /// Check markdown formatting compliance: bold, italic, headers.
    public static func checkMarkdownFormatting(_ text: String) -> Bool {
        // Check for basic markdown structure (at least one of: bold, headers, or lists)
        let hasMarkdown = (
            text.contains("**") ||  // Bold
            text.contains("_") ||   // Italic
            text.contains("#") ||   // Headers
            text.contains("\n-") || // Unordered lists
            text.contains("\n*")    // Alternative list marker
        )
        return hasMarkdown || text.count < 100  // Short responses don't require markdown
    }

    /// Advanced substance check: verify response contains specific content types.
    public static func checkResponseSubstance(
        _ text: String,
        expectedElements: [String]
    ) -> (hasElements: [Bool], allPresent: Bool) {
        var results: [Bool] = []
        for element in expectedElements {
            let present = text.lowercased().contains(element.lowercased())
            results.append(present)
        }
        let allPresent = results.allSatisfy { $0 }
        return (results, allPresent)
    }

    /// Check if response demonstrates role-specific knowledge indicators.
    public static func checkRoleSpecificKnowledge(
        responseText: String,
        role: String
    ) -> Float {
        let indicators: [String: [String]] = [
            "Software Engineer": ["architecture", "scalability", "performance", "system", "design", "code", "implement", "algorithm"],
            "Product Manager": ["user", "customer", "roadmap", "metrics", "strategy", "feature", "business", "market"],
            "Designer": ["user", "experience", "accessibility", "design", "interface", "visual", "usability", "research"],
            "Data Engineer": ["data", "pipeline", "performance", "scale", "database", "query", "infrastructure", "processing"],
            "Sales Engineer": ["solution", "client", "value", "roi", "technical", "business", "integration", "benefit"],
            "Business Analyst": ["process", "requirement", "stakeholder", "analysis", "improvement", "workflow", "alignment", "gap"]
        ]

        guard let roleKeywords = indicators[role] else { return 0.5 }
        
        let textLower = responseText.lowercased()
        let matchCount = roleKeywords.filter { textLower.contains($0) }.count
        let score = Float(matchCount) / Float(roleKeywords.count)
        return min(1.0, score)
    }

    // MARK: - Constants

    private static let verbatimBlocklist: [String] = [
        "In practice, I make the trade-offs explicit early, validate with measurable outcomes, and align the team on execution details",
    ]

    private static let fillerPhrases: [String] = [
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

    private static let trailingConnectorWords: Set<String> = [
        // Articles & conjunctions
        "a", "an", "the", "and", "or", "but", "so", "because", "if", "when", "while",
        // Prepositions
        "with", "for", "from", "to", "of", "in", "on", "at", "by", "into", "onto",
        "about", "through", "using", "via", "as", "that", "which", "who", "where", "than",
        // Auxiliary verbs (cut-off mid-clause)
        "had", "was", "were", "have", "has", "is", "are", "been", "being",
        // Pronouns (cut-off mid-sentence start)
        "I", "we", "my", "our", "they", "their", "its", "he", "she", "it",
        // Adverbs commonly preceding cut content
        "also", "then", "especially", "particularly", "specifically",
        "just", "really", "very", "not", "even", "still", "already",
        // Determiners
        "this", "these", "those", "such", "each", "every", "both",
        "either", "neither", "another", "other"
    ]
}
