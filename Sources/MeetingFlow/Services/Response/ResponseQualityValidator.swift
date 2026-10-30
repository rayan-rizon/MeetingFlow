import Foundation
import NaturalLanguage
#if canImport(MeetingFlowCore)
import MeetingFlowCore
#endif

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
        #if canImport(MeetingFlowCore)
        let trimmed = responseText.trimmingCharacters(in: .whitespacesAndNewlines)
        let request = LanguageDetectionRequest(responseText: trimmed, expectedLanguage: expectedLanguage, prefixLength: 200)
        let score = MeetingFlowCore.validateResponseQuality(
            responseText: trimmed,
            question: question,
            minWords: Int32(policy.minWords),
            maxWords: Int32(policy.maxWords),
            band: policy.band.toRust(),
            isBrief: policy.isBrief,
            isRolePlay: AdaptiveResponsePolicy.isRolePlay(question),
            expectedLanguage: expectedLanguage,
            detectedResponseLanguage: detectDominantLanguage(request),
            baseConfidence: baseConfidence
        )
        return score.toSwift()
        #else
        return validateNative(
            responseText,
            question: question,
            policy: policy,
            expectedLanguage: expectedLanguage,
            baseConfidence: baseConfidence
        )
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
        validateNativeImpl(
            NativeValidationRequest(
                responseText: responseText,
                question: question,
                policy: policy,
                expectedLanguage: expectedLanguage,
                baseConfidence: baseConfidence
            )
        )
    }

    /// Attempt to auto-fix common quality issues (filler stripping, placeholder removal).
    public static func autoFix(_ responseText: String) -> String {
        autoFixImpl(ResponseText(responseText))
    }

    static func detectDominantLanguageForMismatch(_ responseText: String, expectedLanguage: String?) -> String? {
        detectDominantLanguage(
            LanguageDetectionRequest(responseText: responseText, expectedLanguage: expectedLanguage, prefixLength: 200)
        )
    }

    static func checkTruncationArtifact(_ text: String, policy: AdaptiveResponsePolicy, isRolePlay: Bool = false) -> Float {
        checkTruncationArtifactImpl(
            TruncationArtifactRequest(text: text, policy: policy, isRolePlay: isRolePlay)
        )
    }
}
