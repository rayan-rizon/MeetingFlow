import NaturalLanguage
import Foundation

extension ResponseQualityValidator {
    static func validateNativeImpl(_ request: NativeValidationRequest) -> ResponseQualityScore {
        let trimmed = request.responseText.trimmingCharacters(in: .whitespacesAndNewlines)
        let wordCount = WordCount(trimmed)
        let isRolePlay = AdaptiveResponsePolicy.isRolePlay(request.question)

        let lengthPenalty = checkLengthAdherence(LengthAdherenceRequest(wordCount: wordCount, policy: request.policy))
        let fillerPenalty = checkFillerOpening(trimmed)
        let blocklistPenalty = checkVerbatimBlocklist(trimmed)
        let duplicateSentencePenalty = checkDuplicateSentences(trimmed)
        let placeholderPenalty = checkPlaceholders(trimmed)
        let echoPenalty = checkQuestionEcho(QuestionEchoRequest(responseText: trimmed, question: request.question))
        let substancePenalty = checkMinimumSubstance(SubstanceRequest(
            wordCount: wordCount,
            band: request.policy.band,
            text: trimmed,
            isRolePlay: isRolePlay
        ))
        let langPenalty = checkLanguageMismatch(
            LanguageMismatchRequest(responseText: trimmed, expectedLanguage: request.expectedLanguage)
        )
        let truncationPenalty = checkTruncationArtifactImpl(
            TruncationArtifactRequest(text: trimmed, policy: request.policy, isRolePlay: isRolePlay)
        )

        return ResponseQualityScore(
            baseConfidence: request.baseConfidence,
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

    static func autoFixImpl(_ responseText: ResponseText) -> String {
        let withoutFiller = stripFillerOpening(responseText)
        let withoutBlocklist = stripVerbatimBlocklist(withoutFiller)
        return stripPlaceholderBrackets(ResponseText(withoutBlocklist))
    }

    static func detectDominantLanguage(_ request: LanguageDetectionRequest) -> String? {
        guard let expected = request.expectedLanguage, !expected.isEmpty, expected != "auto" else {
            return nil
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(request.responseText.prefix(request.prefixLength)))
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first,
              confidence >= SpokenLanguageDetector.minimumConfidence else { return nil }
        return SpokenLanguageDetector.baseCode(of: language)
    }

    static func checkTruncationArtifactImpl(_ request: TruncationArtifactRequest) -> Float {
        let minWordsForSignal = max(4, min(24, request.policy.minWords / 3))
        return isLikelyCutOff(
            request.text,
            minimumWordsForSignal: minWordsForSignal,
            policy: request.policy,
            isRolePlay: request.isRolePlay
        ) ? 0.45 : 0.0
    }

    private static func stripFillerOpening(_ responseText: ResponseText) -> String {
        var text = responseText.value
        for filler in fillerPhrases where text.lowercased().hasPrefix(filler.lowercased()) {
            text = String(text.dropFirst(filler.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if let first = text.first {
                text = first.uppercased() + text.dropFirst()
            }
            break
        }
        return text
    }

    private static func stripVerbatimBlocklist(_ responseText: String) -> String {
        var text = responseText
        for verbatim in verbatimBlocklist {
            text = text.replacingOccurrences(of: verbatim, with: "", options: .caseInsensitive)
            text = text.replacingOccurrences(of: "  ", with: " ")
        }
        return text
    }

    private static func stripPlaceholderBrackets(_ responseText: ResponseText) -> String {
        responseText.value.replacingOccurrences(
            of: #"\[(?:Company Name|Insert|Your|X|Company|Role|Position|Team|Project|Name|Placeholder).*?\]"#,
            with: "",
            options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func checkLengthAdherence(_ request: LengthAdherenceRequest) -> Float {
        if request.wordCount.value < request.policy.minWords {
            return shortLengthPenalty(LengthThresholdRatio(wordCount: request.wordCount, threshold: request.policy.minWords))
        }

        if request.wordCount.value > request.policy.maxWords {
            return longLengthPenalty(LengthThresholdRatio(wordCount: request.wordCount, threshold: request.policy.maxWords))
        }
        return 0.0
    }

    private static func shortLengthPenalty(_ ratioContext: LengthThresholdRatio) -> Float {
        let ratio = ratioContext.ratio
        if ratio < 0.35 { return 0.45 }
        if ratio < 0.60 { return 0.30 }
        return 0.15
    }

    private static func longLengthPenalty(_ ratioContext: LengthThresholdRatio) -> Float {
        let ratio = ratioContext.ratio
        if ratio > 1.6 { return 0.20 }
        return 0.08
    }

    private static func checkVerbatimBlocklist(_ text: String) -> Float {
        for verbatim in verbatimBlocklist where text.lowercased().contains(verbatim.lowercased()) {
            return 0.25
        }
        return 0.0
    }

    private static func checkDuplicateSentences(_ text: String) -> Float {
        let rawSentences = text.components(separatedBy: CharacterSet(charactersIn: ".?!"))
        var seenHashes = Set<Int>()

        for raw in rawSentences {
            let normalized = raw.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .joined()
            guard normalized.count >= 25 else { continue }

            let hash = normalized.hashValue
            if seenHashes.contains(hash) {
                return 0.30
            }
            seenHashes.insert(hash)
        }

        return 0.0
    }

    private static func checkFillerOpening(_ text: String) -> Float {
        let lowered = text.lowercased()
        return fillerPhrases.contains { lowered.hasPrefix($0.lowercased()) } ? 0.15 : 0.0
    }

    private static func checkPlaceholders(_ text: String) -> Float {
        let pattern = #"\[(?:Company|Insert|Your|X|Role|Position|Team|Project|Name|Placeholder|Previous|Specific|mention).*?\]"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
           regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil {
            return 0.25
        }
        return 0.0
    }

    private static func checkQuestionEcho(_ request: QuestionEchoRequest) -> Float {
        guard !request.question.isEmpty else { return 0.0 }

        let questionWords = Set(request.question.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init))
        let responseWords = Set(firstSentence(from: ResponseText(request.responseText)).split(whereSeparator: { $0.isWhitespace }).map(String.init))
        guard !questionWords.isEmpty else { return 0.0 }

        let overlap = Double(questionWords.intersection(responseWords).count) / Double(questionWords.count)
        return overlap > 0.70 ? 0.10 : 0.0
    }

    private static func firstSentence(from responseText: ResponseText) -> String {
        if let dotIndex = responseText.value.firstIndex(of: ".") {
            return String(responseText.value[...dotIndex]).lowercased()
        }
        if let questionMark = responseText.value.firstIndex(of: "?") {
            return String(responseText.value[...questionMark]).lowercased()
        }
        return String(responseText.value.prefix(100)).lowercased()
    }

    private static func checkMinimumSubstance(_ request: SubstanceRequest) -> Float {
        let isComplete = request.text.trimmingCharacters(in: .whitespacesAndNewlines).hasTerminalPunctuation
        if acceptsRolePlayMinimum(SubstanceCompletion(wordCount: request.wordCount, isRolePlay: request.isRolePlay, isComplete: isComplete)) {
            return 0.0
        }

        switch request.band {
        case .standard, .expanded:
            return standardSubstancePenalty(SubstanceCompletion(wordCount: request.wordCount, isRolePlay: request.isRolePlay, isComplete: isComplete))
        case .short:
            return shortSubstancePenalty(request.wordCount)
        case .micro:
            return 0.0
        }
    }

    private static func acceptsRolePlayMinimum(_ completion: SubstanceCompletion) -> Bool {
        completion.isRolePlay && completion.wordCount.value >= 3 && completion.isComplete
    }

    private static func standardSubstancePenalty(_ completion: SubstanceCompletion) -> Float {
        if completion.wordCount.value < 5 { return 0.40 }
        if completion.wordCount.value < 10 && !completion.isComplete { return 0.30 }
        return 0.0
    }

    private static func shortSubstancePenalty(_ wordCount: WordCount) -> Float {
        if wordCount.value < 3 { return 0.20 }
        return 0.0
    }

    private static func checkLanguageMismatch(_ request: LanguageMismatchRequest) -> Float {
        guard let expected = request.expectedLanguage, !expected.isEmpty, expected != "auto" else {
            return 0.0
        }

        guard let detected = detectDominantLanguage(
            LanguageDetectionRequest(responseText: request.responseText, expectedLanguage: request.expectedLanguage, prefixLength: 200)
        ) else {
            return 0.0
        }

        let detectedCode = detected.prefix(2).lowercased()
        let expectedCode = expected.prefix(2).lowercased()
        return detectedCode != expectedCode ? 0.20 : 0.0
    }
}

struct NativeValidationRequest {
    let responseText: String
    let question: String
    let policy: AdaptiveResponsePolicy
    let expectedLanguage: String?
    let baseConfidence: Float
}

struct ResponseText {
    let value: String

    init(_ value: String) {
        self.value = value
    }
}

struct WordCount {
    let value: Int

    init(_ text: String) {
        self.value = text.split(whereSeparator: { $0.isWhitespace }).count
    }

    init(value: Int) {
        self.value = value
    }
}

struct LengthAdherenceRequest {
    let wordCount: WordCount
    let policy: AdaptiveResponsePolicy
}

struct LengthThresholdRatio {
    let wordCount: WordCount
    let threshold: Int

    var ratio: Double {
        Double(wordCount.value) / Double(max(1, threshold))
    }
}

struct QuestionEchoRequest {
    let responseText: String
    let question: String
}

struct SubstanceRequest {
    let wordCount: WordCount
    let band: AdaptiveResponseBand
    let text: String
    let isRolePlay: Bool
}

struct SubstanceCompletion {
    let wordCount: WordCount
    let isRolePlay: Bool
    let isComplete: Bool
}

struct LanguageMismatchRequest {
    let responseText: String
    let expectedLanguage: String?
}

struct LanguageDetectionRequest {
    let responseText: String
    let expectedLanguage: String?
    let prefixLength: Int
}

struct TruncationArtifactRequest {
    let text: String
    let policy: AdaptiveResponsePolicy
    let isRolePlay: Bool
}

private extension String {
    var hasTerminalPunctuation: Bool {
        hasSuffix(".") || hasSuffix("!") || hasSuffix("?")
    }
}
