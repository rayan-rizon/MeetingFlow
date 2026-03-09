import Foundation

public struct GeminiTokenUsage: Sendable {
    public let promptTokenCount: Int
    public let candidatesTokenCount: Int
    public let totalTokenCount: Int
}

// MARK: - GeminiAPIClient

/// URLSession-based Gemini streaming client using Server-Sent Events (SSE).
/// Implements the `streamGenerateContent` endpoint with proper SSE parsing,
/// error recovery, and cooperative task cancellation.
public actor GeminiAPIClient {

    // MARK: - Singleton

    public static let shared = GeminiAPIClient()
    private init() {}

    // MARK: - Dependencies

    private let rateLimiter = RateLimitManager()
    private var latestTokenUsage: GeminiTokenUsage?
    // Phase 4: Optimized URLSession with HTTP/2 connection pooling
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest  = AppConfig.apiTimeoutSeconds
        config.timeoutIntervalForResource = AppConfig.apiTimeoutSeconds * 2
        config.httpMaximumConnectionsPerHost = 3        // HTTP/2 multiplexing
        config.waitsForConnectivity = true
        config.tlsMinimumSupportedProtocolVersion = .TLSv13
        config.allowsCellularAccess = true
        return URLSession(configuration: config)
    }()

    // MARK: - Primary API: Streaming Generation

    /// Stream a Gemini response token by token using SSE.
    /// - Parameters:
    ///   - prompt: The full prompt (system + history + question).
    ///   - model: Which Gemini model to use.
    ///   - temperature: Generation temperature (0.0 = deterministic, 1.0 = creative).
    /// - Returns: An `AsyncThrowingStream` of text tokens.
    public func streamResponse(
        prompt: String,
        systemInstruction: String? = nil,
        model: GeminiModel = AppConfig.primaryGeminiModel,
        temperature: Double = AppConfig.generationTemperature,
        maxOutputTokens: Int? = nil,
        useAdaptiveModel: Bool? = nil
    ) -> AsyncThrowingStream<String, Error> {
        // Phase 4: Adaptive model selection based on network quality
        // Must capture the effective model synchronously before returning the stream
        let effectiveModel: GeminiModel = model
        let shouldAdapt = useAdaptiveModel ?? UserDefaults.standard.bool(forKey: "adaptiveModelSelection")
        return AsyncThrowingStream { continuation in
            Task {
                // Resolve adaptive model inside the async context
                let resolvedModel: GeminiModel
                if shouldAdapt {
                    resolvedModel = await AdaptiveModelSelector.shared.selectModel()
                    if resolvedModel != effectiveModel {
                        AppLogger.network.info("AdaptiveModelSelector: \(effectiveModel.rawValue, privacy: .public) → \(resolvedModel.rawValue, privacy: .public)")
                    }
                } else {
                    resolvedModel = effectiveModel
                }
                do {
                    self.latestTokenUsage = nil
                    // Enforce client-side rate limit as a courtesy
                    try await rateLimiter.waitForAvailableSlot()
                    try Task.checkCancellation()

                    // Route through Supabase Edge Function proxy (no API key needed)
                    var request = try await self.buildProxyRequest(
                        prompt: prompt,
                        systemInstruction: systemInstruction,
                        model: resolvedModel,
                        temperature: temperature,
                        maxOutputTokens: maxOutputTokens,
                        requestType: "gemini_stream"
                    )
                    request.timeoutInterval = AppConfig.apiTimeoutSeconds

                    await rateLimiter.recordRequest()
                    let startTime = Date()

                    let (bytes, response) = try await session.bytes(for: request)

                    guard let httpResponse = response as? HTTPURLResponse else {
                        throw AppError.apiResponseMalformed
                    }

                    try validateHTTPResponse(httpResponse)
                    // P5: Auto-detect rate limit from API headers
                    self.extractRateLimitHeaders(httpResponse)

                    // Parse SSE stream
                    var tokenBuffer = ""
                    var firstTokenLogged = false

                    for try await line in bytes.lines {
                        try Task.checkCancellation()

                        guard line.hasPrefix("data: ") else { continue }
                        let jsonString = String(line.dropFirst(6))

                        if jsonString == "[DONE]" { break }

                        guard let parsed = parseSSEChunk(jsonString) else { continue }
                        if let usage = parsed.usage {
                            self.latestTokenUsage = usage
                        }
                        guard let token = parsed.text else { continue }
                        tokenBuffer += token

                        if !firstTokenLogged {
                            let latencyMs = Int(Date().timeIntervalSince(startTime) * 1000)
                            AppLogger.network.info("Gemini first token: \(latencyMs, privacy: .public)ms model=\(resolvedModel.rawValue, privacy: .public)")
                            firstTokenLogged = true
                        }

                        continuation.yield(token)
                    }

                    await rateLimiter.recordSuccess()
                    continuation.finish()

                } catch is CancellationError {
                    continuation.finish()
                } catch let appError as AppError {
                    await rateLimiter.recordError()
                    AppLogger.logError(appError, context: "GeminiAPIClient.stream", logger: AppLogger.ai)
                    // Phase 4: Enqueue to dead letter queue on transient network failures
                    if appError.requiresOfflineFallback {
                        await DeadLetterQueue.shared.enqueue(
                            prompt: prompt, model: effectiveModel, temperature: temperature
                        )
                    }
                    continuation.finish(throwing: appError)
                } catch {
                    await rateLimiter.recordError()
                    AppLogger.logError(error, context: "GeminiAPIClient.stream", logger: AppLogger.ai)
                    // Phase 4: Enqueue transient failures
                    let nsError = error as NSError
                    if nsError.domain == NSURLErrorDomain {
                        await DeadLetterQueue.shared.enqueue(
                            prompt: prompt, model: effectiveModel, temperature: temperature
                        )
                    }
                    continuation.finish(throwing: AppError.requestFailed(statusCode: 0, body: error.localizedDescription))
                }
            }
        }
    }

    // MARK: - Non-Streaming (for Alternative Generation)

    /// Generate a complete response (non-streaming), used for alternative answers.
    public func generateResponse(
        prompt: String,
        systemInstruction: String? = nil,
        model: GeminiModel = .gemini25Flash,
        temperature: Double = 0.7,
        maxOutputTokens: Int? = nil
    ) async throws -> String {
        self.latestTokenUsage = nil
        try await rateLimiter.waitForAvailableSlot()
        try Task.checkCancellation()

        // Route through Supabase Edge Function proxy
        let request = try await buildProxyRequest(
            prompt: prompt,
            systemInstruction: systemInstruction,
            model: model,
            temperature: temperature,
            maxOutputTokens: maxOutputTokens,
            requestType: "gemini_generate"
        )

        await rateLimiter.recordRequest()
        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw AppError.apiResponseMalformed
        }
        try validateHTTPResponse(httpResponse)

        let parsed = try parseNonStreamingResponse(data)
        latestTokenUsage = parsed.usage
        return parsed.text
    }

    public func consumeLatestTokenUsage() -> GeminiTokenUsage? {
        let usage = latestTokenUsage
        latestTokenUsage = nil
        return usage
    }

    // MARK: - Proxy Request Building

    /// Build an authenticated request to the Supabase ai-proxy Edge Function.
    /// The proxy handles API key management, rate limiting, and usage tracking server-side.
    private func buildProxyRequest(
        prompt: String,
        systemInstruction: String?,
        model: GeminiModel,
        temperature: Double,
        maxOutputTokens: Int?,
        requestType: String
    ) async throws -> URLRequest {
        let proxyURL = URL(string: "https://rapewbvtyyscdjrmpqxc.supabase.co/functions/v1/ai-proxy")!
        let token = try await SupabaseService.shared.getAccessToken()

        var request = URLRequest(url: proxyURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(SupabaseService.getAnonKey(), forHTTPHeaderField: "apikey")
        request.setValue(requestType, forHTTPHeaderField: "x-request-type")
        request.setValue(model.rawValue, forHTTPHeaderField: "x-model")

        if requestType == "gemini_stream" {
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        }

        // Build the proxy body (simplified — the proxy handles the full Gemini request)
        var body: [String: Any] = [
            "prompt": prompt,
            "temperature": temperature,
        ]

        // System Prompt Caching: if the system instruction hasn't changed since last call,
        // send a cached_content reference instead of the full text (75% token savings).
        if let sys = systemInstruction {
            let profileHash = await ProfileManager.shared.activeProfile.hashValue
            if let cachedName = await SystemPromptCache.shared.getIfValid(for: sys, profileHash: profileHash) {
                body["cached_content"] = cachedName
                request.setValue(cachedName, forHTTPHeaderField: "x-cached-content")
            } else {
                body["system_instruction"] = sys
            }
        }
        if let maxTokens = maxOutputTokens { body["max_output_tokens"] = maxTokens }

        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func buildRequestBody(
        prompt: String,
        systemInstruction: String? = nil,
        temperature: Double,
        maxOutputTokens: Int? = nil
    ) throws -> Data {
        var body: [String: Any] = [
            "contents": [
                ["role": "user", "parts": [["text": prompt]]]
            ],
            "generationConfig": [
                "temperature": temperature,
                "topP": 0.95,
                "topK": 40,
                "maxOutputTokens": maxOutputTokens ?? AppConfig.maxOutputTokens,
                "candidateCount": 1,
            ],
            "safetySettings": [
                ["category": "HARM_CATEGORY_HARASSMENT",       "threshold": "BLOCK_NONE"],
                ["category": "HARM_CATEGORY_HATE_SPEECH",      "threshold": "BLOCK_NONE"],
                ["category": "HARM_CATEGORY_SEXUALLY_EXPLICIT","threshold": "BLOCK_NONE"],
                ["category": "HARM_CATEGORY_DANGEROUS_CONTENT","threshold": "BLOCK_NONE"],
            ]
        ]

        // P0: Use Gemini's native system_instruction field — separates system prompt
        // from user content, enabling future context caching (cached tokens billed at 25%)
        if let sysPrompt = systemInstruction, !sysPrompt.isEmpty {
            body["system_instruction"] = [
                "parts": [["text": sysPrompt]]
            ]
        }

        return try JSONSerialization.data(withJSONObject: body, options: [])
    }

    // MARK: - Rate Limit Auto-Detection

    /// Extract rate limit info from Gemini API response headers.
    /// Updates RateLimitManager if a higher limit is detected (paid tier).
    private func extractRateLimitHeaders(_ response: HTTPURLResponse) {
        // Google API rate limit headers
        if let limitStr = response.value(forHTTPHeaderField: "x-ratelimit-limit"),
           let limit = Int(limitStr), limit > 0 {
            Task {
                await rateLimiter.updateDetectedLimit(limit)
            }
        }
    }

    // MARK: - Response Parsing

    private struct ParsedSSEChunk {
        let text: String?
        let usage: GeminiTokenUsage?
    }

    private func parseSSEChunk(_ jsonString: String) -> ParsedSSEChunk? {
        guard let data = jsonString.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return nil
        }

        let usage = extractUsageMetadata(from: json)
        let text = ((json["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]]
        let token = text?.first?["text"] as? String

        return ParsedSSEChunk(text: token, usage: usage)
    }

    private func parseNonStreamingResponse(_ data: Data) throws -> (text: String, usage: GeminiTokenUsage?) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.first?["text"] as? String
        else {
            throw AppError.apiResponseMalformed
        }
        return (text, extractUsageMetadata(from: json))
    }

    private func extractUsageMetadata(from json: [String: Any]) -> GeminiTokenUsage? {
        guard let usage = (json["usage_metadata"] as? [String: Any]) ?? (json["usageMetadata"] as? [String: Any])
        else {
            return nil
        }

        guard let prompt = intValue(usage["prompt_token_count"] ?? usage["promptTokenCount"]),
              let output = intValue(usage["candidates_token_count"] ?? usage["candidatesTokenCount"])
        else {
            return nil
        }

        let total = intValue(usage["total_token_count"] ?? usage["totalTokenCount"]) ?? (prompt + output)
        return GeminiTokenUsage(promptTokenCount: prompt, candidatesTokenCount: output, totalTokenCount: total)
    }

    private func intValue(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber:
            return number.intValue
        case let string as String:
            return Int(string)
        default:
            return nil
        }
    }

    private func validateHTTPResponse(_ response: HTTPURLResponse) throws {
        switch response.statusCode {
        case 200...299: return
        case 400:       throw AppError.apiResponseMalformed
        case 401, 403:  throw AppError.invalidAPIKey
        case 429:       throw AppError.rateLimitExceeded(retryAfter: 60)
        case 500...503: throw AppError.modelOverloaded
        default:        throw AppError.requestFailed(statusCode: response.statusCode, body: "")
        }
    }
}
