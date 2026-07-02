import Foundation

struct ResponseQualityRetryRequest {
    let prompt: String
    let systemInstruction: String
    let turn: ConversationTurn
    let primaryModel: GeminiModel
    let policy: AdaptiveResponsePolicy
    let temperature: Double
    let forceRelevance: Bool
    let forcePlainLanguage: Bool
    let forceTextCleanup: Bool
    let forceContinuation: Bool
}

@MainActor
struct ResponseQualityRetryCoordinator {
    let apiClient: GeminiAPIClient
    let onRequestStarted: () -> Void

    func retry(_ request: ResponseQualityRetryRequest) async -> String? {
        do {
            AppLogger.ai.info(
                "Issuing Gemini quality retry request relevance=\(request.forceRelevance, privacy: .public) plainLanguage=\(request.forcePlainLanguage, privacy: .public) textCleanup=\(request.forceTextCleanup, privacy: .public)"
            )
            onRequestStarted()

            let retried = try await apiClient.generateResponse(
                prompt: retryPrompt(for: request),
                systemInstruction: request.systemInstruction,
                model: retryModel(for: request.primaryModel),
                temperature: min(request.temperature + 0.05, 1.0),
                maxOutputTokens: retryTokenBudget(for: request)
            )

            let trimmed = retried.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }

            let retryQuality = ResponseQualityValidator.validate(
                trimmed,
                question: request.turn.text,
                policy: request.policy,
                expectedLanguage: request.turn.detectedLanguage,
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

    private func retryModel(for primaryModel: GeminiModel) -> GeminiModel {
        switch primaryModel {
        case .gemini25FlashLite, .gemini25Pro, .gemini3Pro:
            return .gemini25Flash
        default:
            return AppConfig.fallbackGeminiModel
        }
    }

    private func retryTokenBudget(for request: ResponseQualityRetryRequest) -> Int {
        let liveBudget = ResponseStreamingBudget.liveTokenBudget(
            for: request.primaryModel,
            policy: request.policy,
            category: request.turn.questionCategory
        )
        return max(96, Int(Double(liveBudget) * 0.7))
    }

    private func retryPrompt(for request: ResponseQualityRetryRequest) -> String {
        request.prompt + "\n\n(Directly answer the question with a complete response and finish your final sentence. Avoid truncation or dangling endings.\(languageHint(for: request))\(relevanceHint(for: request))\(plainLanguageHint(for: request))\(textCleanupHint(for: request))\(continuationHint(for: request)))"
    }

    private func languageHint(for request: ResponseQualityRetryRequest) -> String {
        request.turn.detectedLanguage == "en"
            ? ""
            : " Respond in the language with code: \(request.turn.detectedLanguage)."
    }

    private func relevanceHint(for request: ResponseQualityRetryRequest) -> String {
        request.forceRelevance
            ? " Include at least two concrete details from the question. Do not give generic encouragement or meta-commentary."
            : ""
    }

    private func plainLanguageHint(for request: ResponseQualityRetryRequest) -> String {
        request.forcePlainLanguage
            ? " For this client-facing answer, use plain everyday language, keep the opening client-oriented, and avoid named infrastructure or unexplained technical jargon unless the client asked for it. Do not mention Kafka, Kubernetes, Redis, Cassandra, GraphQL, microservices, event-driven, latency, throughput, sharding, CQRS, saga, distributed tracing, gRPC, Terraform, Helm, or Istio unless the client used that exact word."
            : ""
    }

    private func textCleanupHint(for request: ResponseQualityRetryRequest) -> String {
        request.forceTextCleanup
            ? " Ensure every sentence has clean readable spacing. Do not merge words together, and keep bullets or short lines properly spaced."
            : ""
    }

    private func continuationHint(for request: ResponseQualityRetryRequest) -> String {
        request.forceContinuation
            ? " This is a short follow-up. Continue from the immediately prior answer and add one concrete missing detail rather than asking for clarification."
            : ""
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
            expectedLanguage: request.turn.detectedLanguage
        ) {
            AppLogger.ai.warning("Quality retry still generic/off-topic")
            return false
        }

        if request.forcePlainLanguage && violatesClientCallRules(trimmed, question: request.turn.text) {
            AppLogger.ai.warning("Quality retry still violates client-call plain-language/opening rules")
            return false
        }

        if request.forceTextCleanup && ResponseQualityValidator.hasTextIntegrityIssues(trimmed) {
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
