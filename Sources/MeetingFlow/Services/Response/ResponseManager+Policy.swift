import Foundation

extension ResponseManager {
    nonisolated static func streamIdleTimeout(for model: GeminiModel) -> TimeInterval {
        switch model {
        case .deepSeekV4Flash, .gemini25FlashLite, .gemini25Flash, .gemini2Flash, .gemini3Flash:
            return min(AppConfig.streamIdleTimeoutSeconds, 2.2)
        case .gemini25Pro, .gemini3Pro:
            return min(max(AppConfig.streamIdleTimeoutSeconds, 3.2), 4.2)
        }
    }

    nonisolated static func streamAbortTimeout(for model: GeminiModel) -> TimeInterval {
        switch model {
        case .deepSeekV4Flash, .gemini25FlashLite, .gemini25Flash, .gemini2Flash, .gemini3Flash:
            return min(AppConfig.streamAbortTimeoutSeconds, 10.0)
        case .gemini25Pro, .gemini3Pro:
            return min(max(AppConfig.streamAbortTimeoutSeconds, 12.0), 14.0)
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

    func selectedPrimaryModel() -> GeminiModel {
        let selected = UserDefaults.standard.string(forKey: "selectedModel")
        return SubscriptionService.shared.effectiveModel(from: selected)
    }

    func costOptimizedModel(for turn: ConversationTurn) -> GeminiModel {
        let simpleCategories: Set<QuestionCategory> = [.smallTalk, .unknown]
        let simpleIntents: Set<UtteranceIntent> = [.filler, .acknowledgement, .scheduling]

        if simpleCategories.contains(turn.questionCategory) || simpleIntents.contains(turn.utteranceIntent),
           SubscriptionService.shared.isModelAllowed(.gemini25FlashLite) {
            return .gemini25FlashLite
        }

        return selectedPrimaryModel()
    }

    static func estimateTokens(in text: String, languageCode: String?) -> Int {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return 0 }

        let normalized = (languageCode ?? "en").lowercased()
        return max(1, Int(ceil(Double(text.count) / tokenCharacterDivisor(languageCode: normalized))))
    }

    private nonisolated static func streamTimingProfile(for model: GeminiModel) -> StreamTimingProfile {
        switch model {
        case .deepSeekV4Flash, .gemini25FlashLite:
            return StreamTimingProfile(timeoutMinCharacters: 16, visiblePreviewMinimum: 4)
        case .gemini25Flash, .gemini2Flash, .gemini3Flash:
            return StreamTimingProfile(timeoutMinCharacters: 24, visiblePreviewMinimum: 6)
        case .gemini25Pro, .gemini3Pro:
            return StreamTimingProfile(timeoutMinCharacters: 32, visiblePreviewMinimum: 10)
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
