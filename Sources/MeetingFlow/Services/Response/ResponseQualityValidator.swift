import Foundation
import NaturalLanguage
import MeetingFlowCore

// MARK: - ResponseQualityValidator

/// Lightweight, synchronous post-generation quality validator.
/// Runs pure heuristics on completed response text with no API calls needed.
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

    /// Whether response quality is too low and should trigger regeneration or template fallback.
    /// Threshold is intentionally low: only truly degenerate output should fall back.
    public var requiresReplacement: Bool {
        adjustedConfidence < 0.25 || truncationPenalty >= 0.35
    }
}

public enum ResponseQualityValidator {
    // The answer-gate predicates live in the shared core (`response_relevance`).

    /// Detect short, generic acknowledgements that fail to answer the actual question.
    public static func isLikelyGenericOffTopic(
        _ responseText: String,
        question: String,
        expectedLanguage: String?
    ) -> Bool {
        MeetingFlowCore.isLikelyGenericOffTopic(
            responseText: responseText, question: question, expectedLanguage: expectedLanguage)
    }

    public static func hasUnpromptedClientCallJargon(
        responseText: String,
        question: String
    ) -> Bool {
        MeetingFlowCore.hasUnpromptedClientCallJargon(responseText: responseText, question: question)
    }

    public static func hasSelfFocusedClientCallOpening(_ responseText: String) -> Bool {
        MeetingFlowCore.hasSelfFocusedClientCallOpening(responseText: responseText)
    }

    public static func hasTextIntegrityIssues(_ responseText: String) -> Bool {
        MeetingFlowCore.hasTextIntegrityIssues(responseText: responseText)
    }

    /// Validate a completed AI response and return an adjusted quality score.
    public static func validate(
        _ responseText: String,
        question: String,
        policy: AdaptiveResponsePolicy,
        expectedLanguage: String?,
        baseConfidence: Float = 0.85
    ) -> ResponseQualityScore {
        let trimmed = responseText.trimmingCharacters(in: .whitespacesAndNewlines)
        let score = MeetingFlowCore.validateResponseQuality(
            responseText: trimmed,
            question: question,
            minWords: Int32(policy.minWords),
            maxWords: Int32(policy.maxWords),
            band: policy.band.toRust(),
            isBrief: policy.isBrief,
            isRolePlay: AdaptiveResponsePolicy.isRolePlay(question),
            expectedLanguage: expectedLanguage,
            detectedResponseLanguage: detectDominantLanguageForMismatch(trimmed, expectedLanguage: expectedLanguage),
            baseConfidence: baseConfidence
        )
        return score.toSwift()
    }

    /// Attempt to auto-fix common quality issues (filler stripping, placeholder removal).
    public static func autoFix(_ responseText: String) -> String {
        MeetingFlowCore.qualityAutoFix(responseText: responseText)
    }

    /// Public helper used by runtime and test harness to reject incomplete outputs.
    public static func isLikelyCutOff(
        _ responseText: String,
        minimumWordsForSignal: Int = 6,
        policy: AdaptiveResponsePolicy? = nil,
        isRolePlay: Bool = false
    ) -> Bool {
        MeetingFlowCore.qualityIsLikelyCutOff(
            responseText: responseText,
            minimumWordsForSignal: Int32(minimumWordsForSignal),
            isBrief: policy?.isBrief ?? false,
            isRolePlay: isRolePlay,
            hasPolicy: policy != nil
        )
    }

    static func hasUnbalancedDelimiters(_ text: String) -> Bool {
        MeetingFlowCore.qualityHasUnbalancedDelimiters(text: text)
    }

    /// Lightweight checkpoint called during streaming to detect degenerate output early.
    public static func streamCheckpoint(
        _ partialText: String,
        question: String,
        expectedLanguage: String?
    ) -> StreamHealth {
        MeetingFlowCore.qualityStreamCheckpoint(
            partialText: partialText,
            question: question,
            expectedLanguage: expectedLanguage,
            detectedPartialLanguage: detectDominantLanguage(partialText, expectedLanguage: expectedLanguage, prefixLength: 300)
        ).toSwift()
    }

    /// Check if a new response is too similar to recent previous responses in the session.
    public static func checkSessionCoherence(
        newResponse: String,
        previousResponses: [String]
    ) -> Float {
        MeetingFlowCore.qualityCheckSessionCoherence(
            newResponse: newResponse,
            previousResponses: previousResponses
        )
    }

    static func detectDominantLanguageForMismatch(_ responseText: String, expectedLanguage: String?) -> String? {
        detectDominantLanguage(responseText, expectedLanguage: expectedLanguage, prefixLength: 200)
    }

    /// Language detection stays on the Mac (`NLLanguageRecognizer`). The result
    /// goes into the shared heuristics as a language code.
    private static func detectDominantLanguage(
        _ responseText: String,
        expectedLanguage: String?,
        prefixLength: Int
    ) -> String? {
        guard let expected = expectedLanguage, !expected.isEmpty, expected != "auto" else {
            return nil
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(responseText.prefix(prefixLength)))
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first,
              confidence >= SpokenLanguageDetector.minimumConfidence else { return nil }
        return SpokenLanguageDetector.baseCode(of: language)
    }
}
