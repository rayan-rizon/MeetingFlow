import Foundation
import NaturalLanguage

extension ResponseManager {
    nonisolated static func streamIdleTimeout(for model: GeminiModel) -> TimeInterval {
        switch model {
        case .gpt6Luna, .deepSeekV4Flash, .claudeHaiku55, .deepSeekV41Flash, .glm53Flash:
            return min(AppConfig.streamIdleTimeoutSeconds, 2.2)
        case .claudeSonnet55:
            // A larger model pauses longer between chunks while writing code;
            // deliberately above the global idle ceiling.
            return 4.0
        }
    }

    nonisolated static func streamAbortTimeout(for model: GeminiModel) -> TimeInterval {
        switch model {
        case .gpt6Luna, .deepSeekV4Flash, .claudeHaiku55, .deepSeekV41Flash, .glm53Flash:
            return min(AppConfig.streamAbortTimeoutSeconds, 10.0)
        case .claudeSonnet55:
            // Complete code answers run several times longer than a spoken
            // one; deliberately above the global abort ceiling.
            return 25.0
        }
    }

    nonisolated static func streamTimeoutMinCharacters(for model: GeminiModel) -> Int {
        streamTimingProfile(for: model).timeoutMinCharacters
    }

    nonisolated static func shouldArmStreamTimeout(
        textLength: Int,
        hasRenderedPreview: Bool,
        model: GeminiModel
    ) -> Bool {
        if textLength >= streamTimeoutMinCharacters(for: model) {
            return true
        }

        guard hasRenderedPreview else { return false }
        return textLength >= streamTimingProfile(for: model).visiblePreviewMinimum
    }

    nonisolated static func shouldAcceptRefinedReplacement(
        original: String,
        refined: String,
        question: String,
        expectedLanguage: String?
    ) -> Bool {
        let originalTrimmed = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let refinedTrimmed = refined.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !originalTrimmed.isEmpty, !refinedTrimmed.isEmpty else { return false }

        if ResponseQualityValidator.isLikelyCutOff(originalTrimmed) ||
            ResponseQualityValidator.isLikelyGenericOffTopic(
                originalTrimmed,
                question: question,
                expectedLanguage: expectedLanguage
            ) {
            return true
        }

        let similarity = jaccardWordSimilarity(originalTrimmed, refinedTrimmed)
        return similarity >= 0.55
    }

    nonisolated static func shouldUseTemplateFallback(for error: AppError, isOnline: Bool) -> Bool {
        // A local template can look like a real answer during a live meeting.
        // Surface a retryable failure instead of generating prose without a
        // verified model result.
        false
    }

    nonisolated static func temperatureForMeetingType(_ meetingType: MeetingType) -> Double {
        switch meetingType {
        case .interview:
            return 0.40
        case .meeting:
            return 0.40
        case .clientCall:
            return 0.35
        case .presentation:
            return 0.30
        case .casual:
            return 0.55
        case .brainstorming:
            return 0.65
        case .unknown:
            return 0.45
        }
    }

    static func responsePolicy(for turn: ConversationTurn, profile: UserProfile) -> AdaptiveResponsePolicy {
        AdaptiveResponsePolicy.resolve(for: turn, profile: profile)
    }

    /// A finished one-line reply ("17% of 2,340 is 397.8."). After the depth
    /// retry it is still the right answer to a lookup or a sum, and dropping it
    /// leaves the user with no answer at all.
    nonisolated static func isCompleteShortAnswer(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return SpokenWordCount.count(trimmed) >= 3
            && trimmed.last.map(SentenceTerminator.contains) == true
    }

    nonisolated static func needsMoreResponseDepth(_ text: String, policy: AdaptiveResponsePolicy) -> Bool {
        guard policy.band >= .short else { return false }
        // A reply with a fill-in cue is a frame the speaker completes: its length is
        // set by the facts we do not have, not by the depth budget.
        if text.contains("«") { return false }
        // Reject fragments relative to this turn's budget. A fixed interview
        // floor would retry valid concise answers beyond their own maximum.
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var words = 0
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { _, _ in
            words += 1
            return true
        }
        return words < max(6, policy.minWords / 2)
    }

    static func isUsableFinalResponse(
        _ text: String,
        turn: ConversationTurn,
        profile: UserProfile,
        policy: AdaptiveResponsePolicy,
        allowsBriefAnswer: Bool = false
    ) -> Bool {
        guard !ResponseTextProcessor.isInvalidGeneratedOutput(ResponseText(text)),
              allowsBriefAnswer || !needsMoreResponseDepth(text, policy: policy),
              !ResponseQualityValidator.isLikelyCutOff(text,
                minimumWordsForSignal: max(4, policy.minWords / 3)),
              !ResponseQualityValidator.hasProfileFactConflict(
                responseText: text, question: turn.text, profile: profile) else { return false }
        let quality = ResponseQualityValidator.validate(text, question: turn.text,
            policy: policy, expectedLanguage: turn.expectedAnswerLanguage)
        return !quality.requiresReplacement && !ResponseQualityValidator.isLikelyGenericOffTopic(
            text, question: turn.text, expectedLanguage: turn.expectedAnswerLanguage)
    }

    nonisolated static func isUsableFocusedResponse(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !ResponseTextProcessor.isInvalidGeneratedOutput(ResponseText(trimmed)) else { return false }
        // Complete English questions and phrasal verbs can end in a preposition
        // ("working with?", "lock that in."). The cutoff heuristic treats these as connectors.
        let lastWord = trimmed.split(whereSeparator: { $0.isWhitespace }).last.map {
            String($0).lowercased().trimmingCharacters(in: .punctuationCharacters)
        } ?? ""
        if let ending = trimmed.last, ".?!".contains(ending),
           ["about", "at", "by", "for", "from", "in", "of", "on", "over", "through", "to", "with", "up", "out", "off"].contains(lastWord),
           !ResponseQualityValidator.hasUnbalancedDelimiters(trimmed) { return true }
        return !ResponseQualityValidator.isLikelyCutOff(trimmed, minimumWordsForSignal: 4)
    }

    nonisolated static func canReuseSpeculativeResponse(
        _ text: String,
        generatedPolicyKey: String?,
        finalPolicy: AdaptiveResponsePolicy
    ) -> Bool {
        generatedPolicyKey == finalPolicy.cacheVariantKey &&
            !needsMoreResponseDepth(text, policy: finalPolicy) &&
            !ResponseQualityValidator.isLikelyCutOff(text)
    }

    func selectedPrimaryModel() -> GeminiModel {
        SubscriptionService.shared.selectedAnswerModel
    }

    /// Small talk used to be routed to a cheaper "lite" model. The primary model
    /// is now GPT-6 Luna at $0.10/$0.50 per 1M tokens, so a two-line reply costs
    /// a fraction of a cent either way; a second model for small talk would only
    /// add an accuracy seam.
    func costOptimizedModel(for turn: ConversationTurn) -> GeminiModel {
        _ = turn
        return selectedPrimaryModel()
    }

    static func estimateTokens(in text: String, languageCode: String?) -> Int {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return 0 }

        let normalized = (languageCode ?? "en").lowercased()
        return max(1, Int(ceil(Double(text.count) / tokenCharacterDivisor(languageCode: normalized))))
    }

    private nonisolated static func streamTimingProfile(for model: GeminiModel) -> StreamTimingProfile {
        switch model {
        case .deepSeekV4Flash, .deepSeekV41Flash, .glm53Flash:
            return StreamTimingProfile(timeoutMinCharacters: 16, visiblePreviewMinimum: 4)
        case .gpt6Luna, .claudeHaiku55, .claudeSonnet55:
            return StreamTimingProfile(timeoutMinCharacters: 24, visiblePreviewMinimum: 6)
        }
    }

    private static func tokenCharacterDivisor(languageCode: String) -> Double {
        if cjkLanguageCodes.contains(languageCode) {
            return 1.5
        }
        if denseLanguageCodes.contains(languageCode) {
            return 2.2
        }
        return 4.0
    }

    private static let cjkLanguageCodes: Set<String> = ["zh", "ja", "ko"]
    private static let denseLanguageCodes: Set<String> = ["ar", "bn", "hi", "ru"]
}

private struct StreamTimingProfile {
    let timeoutMinCharacters: Int
    let visiblePreviewMinimum: Int
}
