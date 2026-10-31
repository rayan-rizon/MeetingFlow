import Foundation

/// How the answer pipeline reaches the model.
///
/// `ResponseManager` and its quality-retry coordinator ask for a streamed answer, an
/// ordinary completion or an image answer through this seam and never name the network
/// client. The live adapter sends them to the proxy; a scripted adapter can stand in so
/// the whole flow (stream, cut-off recovery, validation, delivery) runs without a request.
protocol AnswerTransport: Sendable {
    func stream(
        prompt: String,
        systemInstruction: String?,
        model: AIModel,
        temperature: Double,
        maxOutputTokens: Int?,
        topP: Double?,
        topK: Int?,
        useAdaptiveModel: Bool?
    ) async -> AsyncThrowingStream<AIStreamEvent, Error>

    func generate(
        prompt: String,
        systemInstruction: String?,
        model: AIModel,
        temperature: Double,
        maxOutputTokens: Int?,
        priority: AIProxyClient.RequestPriority
    ) async throws -> AIGenerationResult

    func generateWithImage(
        prompt: String,
        imageBase64: String,
        systemInstruction: String?,
        temperature: Double,
        maxOutputTokens: Int?
    ) async throws -> String
}

extension AnswerTransport {
    /// Most requests are the answer someone is waiting on; only speculation and
    /// alternatives ask for background priority.
    func generate(
        prompt: String,
        systemInstruction: String?,
        model: AIModel,
        temperature: Double,
        maxOutputTokens: Int?
    ) async throws -> AIGenerationResult {
        try await generate(
            prompt: prompt,
            systemInstruction: systemInstruction,
            model: model,
            temperature: temperature,
            maxOutputTokens: maxOutputTokens,
            priority: .interactive
        )
    }
}

/// The production adapter: every request goes to the AI proxy. It holds no client of
/// its own, so creating one (as `ResponseManager.shared` does) starts nothing early.
struct LiveAnswerTransport: AnswerTransport {
    func stream(
        prompt: String,
        systemInstruction: String?,
        model: AIModel,
        temperature: Double,
        maxOutputTokens: Int?,
        topP: Double?,
        topK: Int?,
        useAdaptiveModel: Bool?
    ) async -> AsyncThrowingStream<AIStreamEvent, Error> {
        await AIProxyClient.shared.streamResponseEvents(
            prompt: prompt,
            systemInstruction: systemInstruction,
            model: model,
            temperature: temperature,
            maxOutputTokens: maxOutputTokens,
            topP: topP,
            topK: topK,
            useAdaptiveModel: useAdaptiveModel
        )
    }

    func generate(
        prompt: String,
        systemInstruction: String?,
        model: AIModel,
        temperature: Double,
        maxOutputTokens: Int?,
        priority: AIProxyClient.RequestPriority
    ) async throws -> AIGenerationResult {
        try await AIProxyClient.shared.generateResponseDetailed(
            prompt: prompt,
            systemInstruction: systemInstruction,
            model: model,
            temperature: temperature,
            maxOutputTokens: maxOutputTokens,
            priority: priority
        )
    }

    func generateWithImage(
        prompt: String,
        imageBase64: String,
        systemInstruction: String?,
        temperature: Double,
        maxOutputTokens: Int?
    ) async throws -> String {
        try await AIProxyClient.shared.generateVisionResponse(
            prompt: prompt,
            imageBase64: imageBase64,
            systemInstruction: systemInstruction,
            temperature: temperature,
            maxOutputTokens: maxOutputTokens
        )
    }
}
