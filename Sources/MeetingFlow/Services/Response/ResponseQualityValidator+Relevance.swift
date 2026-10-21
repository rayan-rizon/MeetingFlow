import Foundation

extension ResponseQualityValidator {
    static func isLikelyGenericOffTopicImpl(_ request: OffTopicRequest) -> Bool {
        let response = request.responseText.trimmingCharacters(in: .whitespacesAndNewlines)
        let questionTrimmed = request.question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !response.isEmpty, !questionTrimmed.isEmpty else { return false }

        if let expectedLanguage = request.expectedLanguage, !expectedLanguage.isEmpty, expectedLanguage != "en" {
            return false
        }

        let responseLower = response.lowercased()
        let responseWords = responseLower.split(whereSeparator: { $0.isWhitespace }).count
        let hasGenericOpening = containsGenericOpening(ResponseText(responseLower))
        let questionKeywords = meaningfulQuestionKeywords(ResponseText(questionTrimmed))
        guard questionKeywords.count >= 3 else { return false }

        let keywordMatches = questionKeywords.filter { responseLower.contains($0) }.count
        let signal = OffTopicSignal(
            keywordMatches: keywordMatches,
            responseWords: responseWords,
            isCompleteSentence: hasSentenceEnding(ResponseText(responseLower))
        )

        if isDetachedShortAnswer(signal) {
            return true
        }

        return hasGenericOpening && isDetachedGenericOpening(signal)
    }

    static func hasUnpromptedClientCallJargonImpl(_ request: ClientCallJargonRequest) -> Bool {
        let response = request.responseText.lowercased()
        let prompt = request.question.lowercased()

        return clientCallJargonTerms.contains { jargon in
            response.contains(jargon) && !prompt.contains(jargon)
        }
    }

    static func hasSelfFocusedClientCallOpeningImpl(_ responseText: ResponseText) -> Bool {
        let opening = responseText.value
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

    static func hasTextIntegrityIssuesImpl(_ responseText: ResponseText) -> Bool {
        let lowered = responseText.value.lowercased()
        if knownMergedFragments.contains(where: { lowered.contains($0) }) {
            return true
        }

        // A streamed answer can end up with a dangling quote when the model
        // resumes after a sentence boundary. It is visibly clipped even when
        // the final character is a normal period, so reject it for retry.
        if responseText.value.filter({ $0 == "\"" }).count % 2 != 0 {
            return true
        }
        if responseText.value.filter({ $0 == "“" }).count != responseText.value.filter({ $0 == "”" }).count {
            return true
        }

        if responseText.value.range(of: #"(^|\n)[\-•\*][A-Za-z]"#, options: .regularExpression) != nil {
            return true
        }

        if responseText.value.range(of: #"\b(my|the|our|your|their|and|of)[A-Z][a-z]"#, options: .regularExpression) != nil {
            return true
        }

        return false
    }

    private static func containsGenericOpening(_ responseLower: ResponseText) -> Bool {
        [
            "that sounds like",
            "sounds like a great",
            "great plan",
            "that's a great",
            "good plan",
            "excellent plan"
        ].contains { responseLower.value.contains($0) }
    }

    private static func meaningfulQuestionKeywords(_ question: ResponseText) -> Set<String> {
        let stopWords: Set<String> = [
            "the", "a", "an", "and", "or", "but", "in", "on", "at", "to", "for", "of", "with", "it", "is",
            "are", "was", "were", "be", "been", "being", "this", "that", "these", "those", "you", "your", "i"
        ]
        return Set(
            question.value
                .lowercased()
                .split(whereSeparator: { $0.isWhitespace })
                .map { $0.trimmingCharacters(in: .punctuationCharacters) }
                .filter { $0.count > 3 && !stopWords.contains($0) }
        )
    }

    private static func hasSentenceEnding(_ text: ResponseText) -> Bool {
        text.value.contains(".") || text.value.contains("!") || text.value.contains("?")
    }

    private static func isDetachedShortAnswer(_ signal: OffTopicSignal) -> Bool {
        signal.keywordMatches == 0 && signal.responseWords <= 14 && !signal.isCompleteSentence
    }

    private static func isDetachedGenericOpening(_ signal: OffTopicSignal) -> Bool {
        signal.keywordMatches == 0 && signal.responseWords <= 24 && !signal.isCompleteSentence
    }
}

struct OffTopicRequest {
    let responseText: String
    let question: String
    let expectedLanguage: String?
}

struct OffTopicSignal {
    let keywordMatches: Int
    let responseWords: Int
    let isCompleteSentence: Bool
}

struct ClientCallJargonRequest {
    let responseText: String
    let question: String
}
