import Foundation

struct ResponseDeliveryNormalizationContext {
    let response: AIResponse
    let profile: UserProfile
    let priorResponse: String?
    var turn: ConversationTurn? = nil
}

enum ResponseDeliveryNormalizer {
    static func normalizedResponse(for context: ResponseDeliveryNormalizationContext) -> AIResponse {
        guard let request = ResponseDeliveryRequest(response: context.response, originalTurn: context.turn) else {
            return context.response
        }

        let policy = AdaptiveResponsePolicy.resolve(for: request.turn, profile: context.profile)
        let postProcessContext = ResponsePostProcessContext(
            generatedText: context.response.text,
            turn: request.turn,
            profile: context.profile,
            priorResponse: context.priorResponse
        )

        var text = ResponseTextProcessor.finalizeText(context: postProcessContext)
        text = ResponseTextProcessor.fitToPolicy(ResponsePolicyFitRequest(
            text: text,
            context: postProcessContext,
            policy: policy
        ))

        if shouldUseFallback(text: text, request: request, policy: policy, outputLanguage: context.profile.interviewLanguage) {
            // The delivery layer cannot verify a replacement answer. Preserve the
            // provider result for the caller's explicit validation/error path
            // rather than silently swapping in invented prose.
            return context.response
        }

        guard text != context.response.text else { return context.response }
        return context.response.replacingText(text, minimumConfidence: 0.62)
    }

    private static func shouldUseFallback(
        text: String,
        request: ResponseDeliveryRequest,
        policy: AdaptiveResponsePolicy,
        outputLanguage: String
    ) -> Bool {
        let quality = ResponseQualityValidator.validate(
            text,
            question: request.question,
            policy: policy,
            expectedLanguage: request.turn.expectedAnswerLanguage(outputLanguage: outputLanguage)
        )

        return ResponseTextProcessor.isInvalidGeneratedOutput(ResponseText(text)) ||
            ResponseManager.needsMoreResponseDepth(text, policy: policy) ||
            ResponseQualityValidator.isLikelyCutOff(
                text,
                minimumWordsForSignal: max(4, policy.minWords / 3)
            ) ||
            quality.requiresReplacement ||
            ResponseQualityValidator.isLikelyGenericOffTopic(
                text,
                question: request.question,
                expectedLanguage: request.turn.expectedAnswerLanguage(outputLanguage: outputLanguage)
            )
    }
}

private struct ResponseDeliveryRequest {
    let question: String
    let turn: ConversationTurn

    init?(response: AIResponse, originalTurn: ConversationTurn?) {
        guard let question = response.questionText?.trimmingCharacters(in: .whitespacesAndNewlines),
              !question.isEmpty else {
            return nil
        }

        self.question = question
        turn = originalTurn ?? ConversationTurn(
            speaker: .interviewer,
            text: question,
            confidence: 1.0,
            questionCategory: response.questionCategory,
            utteranceIntent: Self.intent(question: question, category: response.questionCategory)
        )
    }

    private static func intent(question: String, category: QuestionCategory) -> UtteranceIntent {
        let lowered = question.lowercased()
        if isQuestion(loweredText: lowered, category: category) {
            return .question
        }
        if instructionPhrases.contains(where: lowered.contains) {
            return .instruction
        }
        return .statement
    }

    private static func isQuestion(loweredText: String, category: QuestionCategory) -> Bool {
        if category != .unknown {
            return true
        }
        return loweredText.contains("?")
    }

    private static let instructionPhrases = [
        "switch gears",
        "move on",
        "wrap up"
    ]
}

extension AIResponse {
    func replacingText(_ text: String, minimumConfidence: Float, model: GeminiModel? = nil) -> AIResponse {
        AIResponse(
            id: id,
            text: text,
            questionText: questionText,
            model: model ?? self.model,
            confidence: max(confidence, minimumConfidence),
            questionCategory: questionCategory,
            isTemplate: isTemplate,
            isStreaming: isStreaming,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            latencyMs: latencyMs,
            timestamp: timestamp,
            alternativeTexts: alternativeTexts,
            reasoningHints: reasoningHints
        )
    }
}
