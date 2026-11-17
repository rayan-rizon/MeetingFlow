import Foundation
import MeetingFlowCore   // Shared Rust core — retry decisions

struct ResponseQualityRetryRequest {
    let prompt: String
    let systemInstruction: String
    let turn: ConversationTurn
    let primaryModel: AIModel
    let policy: AdaptiveResponsePolicy
    let temperature: Double
    let flags: QualityRetryFlags
}

extension QualityRetryFlags {
    static var none: QualityRetryFlags {
        QualityRetryFlags(
            forceRelevance: false,
            forcePlainLanguage: false,
            forceTextCleanup: false,
            forceContinuation: false,
            forceFactAccuracy: false
        )
    }

    static var relevance: QualityRetryFlags {
        var flags = none
        flags.forceRelevance = true
        return flags
    }
}

@MainActor
struct ResponseQualityRetryCoordinator {
    let transport: any AnswerTransport
    let onRequestStarted: () -> Void

    func retry(_ request: ResponseQualityRetryRequest) async -> String? {
        do {
            AppLogger.ai.info(
                "Issuing quality retry request relevance=\(request.flags.forceRelevance, privacy: .public) plainLanguage=\(request.flags.forcePlainLanguage, privacy: .public) textCleanup=\(request.flags.forceTextCleanup, privacy: .public) factAccuracy=\(request.flags.forceFactAccuracy, privacy: .public)"
            )
            onRequestStarted()

            let retried = try await transport.generate(
                prompt: retryPrompt(for: request),
                systemInstruction: request.systemInstruction,
                model: retryModel(for: request.primaryModel),
                temperature: MeetingFlowCore.qualityRetryTemperature(baseTemperature: request.temperature),
                maxOutputTokens: retryTokenBudget(for: request)
            )

            if request.policy.requiresCode, AIResponseProvenance.hitOutputLimit(retried.provenance?.finishReason) {
                return nil
            }
            let trimmed = retried.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }

            let retryQuality = ResponseQualityValidator.validate(
                trimmed,
                question: request.turn.text,
                policy: request.policy,
                expectedLanguage: request.turn.expectedAnswerLanguage,
                baseConfidence: 0.75
            )
            guard acceptsRetry(trimmed, quality: retryQuality, request: request) else {
                return nil
            }

            AppLogger.ai.info("Quality retry succeeded (confidence=\(retryQuality.adjustedConfidence))")
            return autoFixedRetryText(trimmed, quality: retryQuality)
        } catch {
            AppLogger.ai.warning("Quality retry failed: \(error.localizedDescription)")
            return nil
        }
    }

    // Model/budget/prompt decisions live in the shared Rust core (response_retry.rs).

    private func retryModel(for primaryModel: AIModel) -> AIModel {
        MeetingFlowCore.qualityRetryModel(primaryModel: primaryModel.toRust()).toSwift()
    }

    private func retryTokenBudget(for request: ResponseQualityRetryRequest) -> Int {
        Int(MeetingFlowCore.qualityRetryTokenBudget(
            primaryModel: request.primaryModel.toRust(),
            policy: request.policy.toRust(),
            category: request.turn.questionCategory.toRust()
        ))
    }

    private func retryPrompt(for request: ResponseQualityRetryRequest) -> String {
        MeetingFlowCore.buildQualityRetryPrompt(
            prompt: request.prompt,
            turn: request.turn.toRust(),
            flags: request.flags
        )
    }

    private func acceptsRetry(
        _ trimmed: String,
        quality: ResponseQualityScore,
        request: ResponseQualityRetryRequest
    ) -> Bool {
        guard !quality.requiresReplacement else {
            AppLogger.ai.warning("Quality retry also failed (confidence=\(quality.adjustedConfidence))")
            return false
        }

        if ResponseQualityValidator.isLikelyGenericOffTopic(
            trimmed,
            question: request.turn.text,
            expectedLanguage: request.turn.expectedAnswerLanguage
        ) {
            AppLogger.ai.warning("Quality retry still generic/off-topic")
            return false
        }

        if request.flags.forcePlainLanguage && violatesClientCallRules(trimmed, question: request.turn.text) {
            AppLogger.ai.warning("Quality retry still violates client-call plain-language/opening rules")
            return false
        }

        if request.flags.forceTextCleanup && ResponseQualityValidator.hasTextIntegrityIssues(trimmed) {
            AppLogger.ai.warning("Quality retry still contains text-integrity artifacts")
            return false
        }

        return true
    }

    private func violatesClientCallRules(_ text: String, question: String) -> Bool {
        ResponseQualityValidator.hasUnpromptedClientCallJargon(responseText: text, question: question) ||
            ResponseQualityValidator.hasSelfFocusedClientCallOpening(text)
    }

    private func autoFixedRetryText(_ text: String, quality: ResponseQualityScore) -> String {
        guard quality.fillerPenalty > 0 || quality.placeholderPenalty > 0 else {
            return text
        }

        let cleaned = ResponseQualityValidator.autoFix(text)
        return cleaned.isEmpty ? text : cleaned
    }
}
