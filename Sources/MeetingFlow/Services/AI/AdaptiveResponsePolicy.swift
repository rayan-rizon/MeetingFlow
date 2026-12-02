import Foundation
import MeetingFlowCore   // Shared Rust core (UniFFI) — canonical policy resolution

public enum AdaptiveResponseBand: Int, Sendable, Hashable, Comparable {
    case micro
    case short
    case standard
    case expanded

    public static func < (lhs: AdaptiveResponseBand, rhs: AdaptiveResponseBand) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var displayName: String {
        switch self {
        case .micro: return "Micro reply"
        case .short: return "Short reply"
        case .standard: return "Standard reply"
        case .expanded: return "Expanded reply"
        }
    }
}

public struct AdaptiveResponsePolicy: Sendable, Hashable {
    public let utteranceIntent: UtteranceIntent
    public let band: AdaptiveResponseBand
    public let minSentences: Int
    public let maxSentences: Int
    public let minWords: Int
    public let maxWords: Int
    public let maxOutputTokens: Int
    public let prefersBullets: Bool
    public let allowsMultipleParagraphs: Bool
    public let shouldLeadWithDirectAnswer: Bool
    public let speakabilityHint: String
    public internal(set) var requiresCode = false
    /// Times the English token allowance this policy was resolved with (2 for a
    /// language that costs about twice the tokens per word). Carried in the cache
    /// key so the core's live budget scales its cap with it after the round trip.
    public internal(set) var tokenScale = 1

    public var isBrief: Bool {
        band <= .short
    }

    /// Per-band nucleus sampling probability. Tighter for micro/short, broader for expanded.
    public var topP: Double {
        switch band {
        case .micro:    return 0.85
        case .short:    return 0.88
        case .standard: return 0.90
        case .expanded: return 0.92
        }
    }

    /// Per-band top-K sampling. Fewer candidates for fast micro replies, more for complex answers.
    public var topK: Int {
        switch band {
        case .micro:    return 20
        case .short:    return 25
        case .standard: return 30
        case .expanded: return 35
        }
    }

    public var alternativeMaxOutputTokens: Int {
        min(maxOutputTokens * 2 + 64, 1536)
    }

    public var cacheVariantKey: String {
        [
            utteranceIntent.rawValue,
            band.displayName,
            "s\(minSentences)-\(maxSentences)",
            "w\(minWords)-\(maxWords)",
            "t\(maxOutputTokens)",
            prefersBullets ? "bullets" : "prose",
            allowsMultipleParagraphs ? "multi-paragraph" : "single-paragraph"
        ].joined(separator: "|") + (tokenScale > 1 ? "|x\(tokenScale)" : "") + (requiresCode ? "|code" : "")
    }


    // The band/budget/hint decision tree lives in the shared Rust core
    // (adaptive_response_policy.rs); this branch only converts types. The
    // struct's derived properties (topP, cacheVariantKey, …) match the
    // core's derivations by construction.

    public static func resolve(for turn: ConversationTurn, profile: UserProfile) -> AdaptiveResponsePolicy {
        var effectiveProfile = profile.toRust()
        effectiveProfile.interviewLanguage = ConversationContextManager.answerLanguage(.init(
            turnLanguage: turn.detectedLanguage, outputLanguage: profile.interviewLanguage,
            followsQuestion: WhisperModelResolver.currentLanguageCode() == WhisperModelResolver.automaticLanguageCode))
        let core = MeetingFlowCore.resolveAdaptivePolicy(
            turn: turn.toRust(),
            profile: effectiveProfile,
            speechLanguageCode: effectiveProfile.interviewLanguage
        )
        var policy = AdaptiveResponsePolicy(
            utteranceIntent: core.utteranceIntent.toSwift(),
            band: core.band.toAdaptiveBand(),
            minSentences: Int(core.minSentences),
            maxSentences: Int(core.maxSentences),
            minWords: Int(core.minWords),
            maxWords: Int(core.maxWords),
            maxOutputTokens: Int(core.maxOutputTokens),
            prefersBullets: core.prefersBullets,
            allowsMultipleParagraphs: core.allowsMultipleParagraphs,
            shouldLeadWithDirectAnswer: core.shouldLeadWithDirectAnswer,
            speakabilityHint: core.speakabilityHint,
            requiresCode: core.requiresCode
        )
        policy.tokenScale = Int(MeetingFlowCore.policyLanguageScale(policy: core))
        return policy
    }

    public static func isRolePlay(_ text: String) -> Bool {
        MeetingFlowCore.isRolePlay(text: text)
    }

    public static func isReflectiveFollowUp(_ text: String) -> Bool {
        MeetingFlowCore.isReflectiveFollowUp(text: text)
    }

}

