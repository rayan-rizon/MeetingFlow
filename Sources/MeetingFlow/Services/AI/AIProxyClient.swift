import Foundation
import IOKit
import MeetingFlowCore   // Shared Rust core (UniFFI) — model-fallback + SSE-parse logic

public struct AITokenUsage: Sendable, Equatable {
    public let promptTokenCount: Int
    public let candidatesTokenCount: Int
    public let totalTokenCount: Int
}

public enum AIStreamEvent: Sendable, Equatable {
    case token(String)
    /// Terminal event, carrying the metrics for *this* stream.
    ///
    /// Usage and TTFT used to be parked on `AIProxyClient` and picked up
    /// afterwards via `consumeLatestTokenUsage()`. That is a single slot on a
    /// shared actor, and this app routinely has several requests in flight at
    /// once — a streamed answer alongside background prefetch, alternatives and
    /// vision. Whichever finished last won the slot, so the main answer could be
    /// billed and profiled with a prefetch's numbers. Carrying the metrics on
    /// the event makes the mix-up unrepresentable.
    case completed(cleanly: Bool, usage: AITokenUsage?, ttftMs: Int?, finishReason: String? = nil)
}

/// What one SSE stream produced, beyond its tokens.
struct AIStreamOutcome: Sendable {
    var sawDoneMarker: Bool
    var finishReason: String?
    var usage: AITokenUsage?
    var ttftMs: Int?
}

/// Whether one answer stream has already put text in front of the user,
/// across its primary and fallback attempts.
final class AIStreamDelivery {
    private(set) var yieldedText = false
    private(set) var ttftMs: Int?

    func recordToken(ttftMs: Int?) {
        if !yieldedText { self.ttftMs = ttftMs }
        yieldedText = true
    }
}

/// What a failed answer stream does next.
enum AIStreamFailureRoute: Equatable {
    /// End the stream unclean; the consumer's cut-off recovery takes over.
    case endUnclean
    case retryOnFallback
    case fail
}

/// A non-streaming generation and the metrics for that same call.
public struct AIGenerationResult: Sendable {
    public let text: String
    public let usage: AITokenUsage?
    public let ttftMs: Int?
    public let provenance: AIResponseProvenance?

    public init(text: String, usage: AITokenUsage?, ttftMs: Int?, provenance: AIResponseProvenance? = nil) {
        self.text = text
        self.usage = usage
        self.ttftMs = ttftMs
        self.provenance = provenance
    }
}

struct AIParsedChunk: Sendable {
    let finishReason: String?
    let text: String
    let usage: AITokenUsage?
}

struct AIParsedResponse: Sendable {
    let text: String
    let usage: AITokenUsage?
}

// MARK: - AIProxyClient

/// URLSession client for the `ai-proxy` edge function, the one route to every
/// answer model. Streams over Server-Sent Events (SSE) with error recovery and
/// cooperative task cancellation.
public actor AIProxyClient {

    // MARK: - Singleton

    public static let shared = AIProxyClient()
    private init() {}

    // MARK: - Dependencies

    private let rateLimiter = RateLimitManager()
    private let circuitBreaker = CircuitBreaker()
    private var proxyBudgetRemaining: Double?
    private var proxyShedBackground = false

    /// Sync the burst-protection rate limiter to the user's subscription plan.
    /// Called after subscription data loads. Uses plan sort_order to pick the correct
    /// burst limit from AppConfig.burstLimitsPerMinute.
    public func syncBurstLimitToSubscription() async {
        let sortOrder = await MainActor.run { SubscriptionService.shared.currentPlan?.sort_order ?? 0 }
        await rateLimiter.updateForPlan(sortOrder: sortOrder)
    }

    /// Pre-warm the connection pool and Supabase Edge Function container.
    /// Call on app launch and after network reconnection to eliminate cold-start latency
    /// (typically 300-500ms) from the first real AI request.
    ///
    /// The function is deployed with `verify_jwt`, so an unauthenticated probe is
    /// rejected by the Supabase gateway with a 401 and never reaches the Deno
    /// container — it warmed the TLS session and nothing else. Sending real
    /// credentials lets the probe through to the function, which boots the
    /// container and returns 405 for the non-POST method. That 405 is the
    /// success signal: it is proof the container is up, and it costs no credits
    /// because the handler rejects the method before any usage accounting.
    public func warmConnection() async {
        let url = SupabaseService.proxyURL
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 3.0
        request.setValue(SupabaseService.getAnonKey(), forHTTPHeaderField: "apikey")

        if let token = try? await SupabaseService.shared.getAccessToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setDeviceIdentity()
        } else {
            // Not signed in yet: the TLS/HTTP-2 handshake is still worth doing,
            // even though the gateway will stop the request at the edge.
            AppLogger.network.debug("Proxy warm-up running unauthenticated — container will not boot")
        }

        do {
            let (_, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 405 {
                AppLogger.network.info("Proxy container warmed (405 from function handler)")
            } else {
                AppLogger.network.debug("Proxy warm-up returned \(status, privacy: .public) — connection warmed, container may still be cold")
            }
        } catch {
            // Non-critical — warm-up failure doesn't affect functionality
            AppLogger.network.debug("Proxy warm-up failed (non-critical): \(error.localizedDescription, privacy: .public)")
        }
    }
    // Optimized URLSession with HTTP/2 connection pooling and pipelining
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest  = AppConfig.apiTimeoutSeconds
        config.timeoutIntervalForResource = AppConfig.apiTimeoutSeconds * 2
        config.httpMaximumConnectionsPerHost = 3        // HTTP/2 multiplexing
        config.httpShouldUsePipelining = true
        config.waitsForConnectivity = true
        config.tlsMinimumSupportedProtocolVersion = .TLSv13
        config.allowsCellularAccess = true
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    // MARK: - Primary API: Streaming Generation

    /// Stream a response token by token using SSE.
    /// - Parameters:
    ///   - prompt: The full prompt (system + history + question).
    ///   - model: Which model to use.
    ///   - temperature: Generation temperature (0.0 = deterministic, 1.0 = creative).
    /// - Returns: An `AsyncThrowingStream` of text tokens.
    public func streamResponse(
        prompt: String,
        systemInstruction: String? = nil,
        model: AIModel = AppConfig.primaryAIModel,
        temperature: Double = AppConfig.generationTemperature,
        maxOutputTokens: Int? = nil,
        topP: Double? = nil,
        topK: Int? = nil,
        useAdaptiveModel: Bool? = nil
    ) -> AsyncThrowingStream<String, Error> {
        let eventStream = streamResponseEvents(
            prompt: prompt,
            systemInstruction: systemInstruction,
            model: model,
            temperature: temperature,
            maxOutputTokens: maxOutputTokens,
            topP: topP,
            topK: topK,
            useAdaptiveModel: useAdaptiveModel
        )

        return AsyncThrowingStream { continuation in
            let pump = Task {
                do {
                    for try await event in eventStream {
                        if case .token(let token) = event {
                            continuation.yield(token)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            // Without this, a consumer that stops iterating — the usual case when
            // a new question supersedes the current answer — leaves this task
            // reading the response to completion. The proxy keeps generating and
            // the user is billed for tokens nobody will ever see.
            continuation.onTermination = { @Sendable _ in pump.cancel() }
        }
    }

    public func streamResponseEvents(
        prompt: String,
        systemInstruction: String? = nil,
        model: AIModel = AppConfig.primaryAIModel,
        temperature: Double = AppConfig.generationTemperature,
        maxOutputTokens: Int? = nil,
        topP: Double? = nil,
        topK: Int? = nil,
        useAdaptiveModel: Bool? = nil
    ) -> AsyncThrowingStream<AIStreamEvent, Error> {
        let traceId = AppLogger.newTraceId()
        // Phase 4: Adaptive model selection based on network quality
        // Must capture the effective model synchronously before returning the stream
        let effectiveModel: AIModel = model
        let shouldAdapt = useAdaptiveModel ?? UserDefaults.standard.bool(forKey: "adaptiveModelSelection")
        return AsyncThrowingStream { continuation in
            let pump = Task {
                // Resolve adaptive model inside the async context
                var resolvedModel: AIModel
                if shouldAdapt {
                    await AdaptiveModelSelector.shared.setUserPreference(effectiveModel)
                    resolvedModel = await AdaptiveModelSelector.shared.selectModel()
                    if resolvedModel != effectiveModel {
                        AppLogger.network.info("AdaptiveModelSelector: \(effectiveModel.rawValue, privacy: .public) → \(resolvedModel.rawValue, privacy: .public)")
                    }
                } else {
                    resolvedModel = effectiveModel
                }

                // Circuit breaker: skip primary if circuit is open
                let fallback = Self.compatibilityFallbackModel(for: resolvedModel)
                let circuitAllows = await self.circuitBreaker.shouldAllowRequest()
                if !circuitAllows && resolvedModel != fallback {
                    AppLogger.network.info("CircuitBreaker open: routing to fallback model \(fallback.rawValue, privacy: .public)")
                    resolvedModel = fallback
                }
                let startTime = Date()
                let delivery = AIStreamDelivery()
                do {
                    // Route through Supabase Edge Function proxy (no API key needed)
                    var request = try await self.buildProxyRequest(
                        prompt: prompt,
                        systemInstruction: systemInstruction,
                        model: resolvedModel,
                        temperature: temperature,
                        topP: topP,
                        topK: topK,
                        maxOutputTokens: maxOutputTokens,
                        requestType: Self.proxyRequestType(for: resolvedModel, streaming: true)
                    )
                    let primaryFirstTokenTimeout = Self.firstTokenTimeoutSeconds(for: resolvedModel)
                    request.timeoutInterval = min(
                        AppConfig.apiTimeoutSeconds,
                        max(primaryFirstTokenTimeout + 2.0, 6.0)
                    )

                    // Reserve immediately before the network send so a slow
                    // token refresh or request construction does not consume
                    // a burst slot that was never used.
                    try await rateLimiter.reserveRequestSlot()
                    // The proxy sends headers with the first text, so this wait
                    // is the first-token wait: give up at the model's budget
                    // (not URLSession's 6s) and let the fallback take over.
                    let primaryRequest = request
                    let (bytes, response) = try await Self.withFirstResponseDeadline(
                        seconds: primaryFirstTokenTimeout
                    ) { try await self.session.bytes(for: primaryRequest) }

                    guard let httpResponse = response as? HTTPURLResponse else {
                        throw AppError.apiResponseMalformed
                    }

                    updateProxyBackpressure(httpResponse)
                    if !(200...299).contains(httpResponse.statusCode) {
                        try validateHTTPResponse(
                            httpResponse,
                            body: await self.collectErrorBody(from: bytes)
                        )
                    }
                    // P5: Auto-detect rate limit from API headers
                    self.extractRateLimitHeaders(httpResponse)

                    let outcome = try await self.processSSEStream(
                        bytes: bytes, continuation: continuation,
                        traceId: traceId, startTime: startTime,
                        modelName: resolvedModel.rawValue,
                        delivery: delivery,
                        applyFirstTokenTimeout: true,
                        firstTokenTimeoutSeconds: primaryFirstTokenTimeout
                    )

                    await rateLimiter.recordSuccess()
                    await self.circuitBreaker.recordSuccess()
                    continuation.yield(.completed(cleanly: outcome.sawDoneMarker, usage: outcome.usage, ttftMs: outcome.ttftMs, finishReason: outcome.finishReason))
                    continuation.finish()

                } catch is CancellationError {
                    continuation.finish()
                } catch let appError as AppError {
                    await rateLimiter.recordError()
                    await self.circuitBreaker.recordFailure()

                    // Model fallback: retry once with cheaper model on overload/rate-limit
                    let isRetriable: Bool = {
                        if case .modelOverloaded = appError { return true }
                        if case .rateLimitExceeded = appError { return true }
                        if case .apiResponseMalformed = appError {
                            return Self.shouldFallbackAfterMalformed(for: resolvedModel)
                        }
                        if Self.shouldFallbackAfterHTTPError(appError, model: resolvedModel) {
                            return true
                        }
                        return false
                    }()
                    let fallback = Self.compatibilityFallbackModel(for: resolvedModel)
                    let route = Self.streamFailureRoute(
                        yieldedText: delivery.yieldedText,
                        retriable: isRetriable && AppConfig.enableModelFallback && resolvedModel != fallback
                    )
                    if route == .endUnclean {
                        Self.finishDeliveredStream(continuation, delivery: delivery, error: appError)
                        return
                    }
                    if route == .retryOnFallback {
                        AppLogger.ai.warning("Primary model \(resolvedModel.rawValue, privacy: .public) unavailable, falling back to \(fallback.rawValue, privacy: .public)")
                        do {
                            let fallbackRequest = try await self.buildProxyRequest(
                                prompt: prompt, systemInstruction: systemInstruction,
                                model: fallback, temperature: temperature,
                                topP: topP, topK: topK,
                                maxOutputTokens: maxOutputTokens,
                                requestType: Self.proxyRequestType(for: fallback, streaming: true)
                            )
                            var mutableFallbackRequest = fallbackRequest
                            let fallbackFirstTokenTimeout = Self.firstTokenTimeoutSeconds(for: fallback)
                            mutableFallbackRequest.timeoutInterval = min(
                                AppConfig.apiTimeoutSeconds,
                                max(fallbackFirstTokenTimeout + 2.0, 6.0)
                            )
                            try await rateLimiter.reserveRequestSlot()
                            let (fbBytes, fbResponse) = try await session.bytes(for: mutableFallbackRequest)
                            guard let fbHttp = fbResponse as? HTTPURLResponse else {
                                throw AppError.apiResponseMalformed
                            }
                            updateProxyBackpressure(fbHttp)
                            if !(200...299).contains(fbHttp.statusCode) {
                                try validateHTTPResponse(
                                    fbHttp,
                                    body: await self.collectErrorBody(from: fbBytes)
                                )
                            }
                            let fbOutcome = try await self.processSSEStream(
                                bytes: fbBytes, continuation: continuation,
                                traceId: traceId, startTime: startTime,
                                modelName: fallback.rawValue,
                                delivery: delivery,
                                applyFirstTokenTimeout: true,
                                firstTokenTimeoutSeconds: fallbackFirstTokenTimeout
                            )
                            // A fallback is still a successful user request. Reset both
                            // resilience mechanisms so a hidden primary failure cannot
                            // leave the next request under exponential backoff.
                            await rateLimiter.recordSuccess()
                            await self.circuitBreaker.recordSuccess()
                            continuation.yield(.completed(cleanly: fbOutcome.sawDoneMarker, usage: fbOutcome.usage, ttftMs: fbOutcome.ttftMs, finishReason: fbOutcome.finishReason))
                            continuation.finish()
                            return
                        } catch {
                            AppLogger.ai.error("Fallback model also failed: \(error.localizedDescription, privacy: .public)")
                            if delivery.yieldedText {
                                Self.finishDeliveredStream(continuation, delivery: delivery, error: error)
                                return
                            }
                        }
                    }

                    AppLogger.logError(appError, context: "AIProxyClient.stream", logger: AppLogger.ai)
                    // Phase 4: Enqueue to dead letter queue on transient network failures
                    if appError.requiresOfflineFallback {
                        await DeadLetterQueue.shared.enqueue(
                            // Keep retries faithful to the model that actually
                            // handled this request after adaptive/circuit routing.
                            prompt: prompt, model: resolvedModel, temperature: temperature
                        )
                    }
                    continuation.finish(throwing: appError)
                } catch {
                    let nsError = error as NSError
                    // A cancelled request is the caller moving on (a newer
                    // question superseded it), not a failed one. Checked before
                    // `recordError`, which doubles the backoff delay: every
                    // cancellation was making the next answer wait longer.
                    if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled {
                        continuation.finish()
                        return
                    }
                    await rateLimiter.recordError()
                    AppLogger.logError(error, context: "AIProxyClient.stream", logger: AppLogger.ai)

                    let fallback = Self.compatibilityFallbackModel(for: resolvedModel)
                    let route = Self.streamFailureRoute(
                        yieldedText: delivery.yieldedText,
                        retriable: AppConfig.enableModelFallback
                            && nsError.domain == NSURLErrorDomain
                            && nsError.code == NSURLErrorTimedOut
                            && fallback != resolvedModel
                    )
                    if route == .endUnclean {
                        Self.finishDeliveredStream(continuation, delivery: delivery, error: error)
                        return
                    }
                    if route == .retryOnFallback {
                        AppLogger.ai.warning("Primary model timed out before stream start; retrying with fallback \(fallback.rawValue, privacy: .public)")
                        do {
                            var timeoutFallbackRequest = try await self.buildProxyRequest(
                                prompt: prompt,
                                systemInstruction: systemInstruction,
                                model: fallback,
                                temperature: temperature,
                                topP: topP,
                                topK: topK,
                                maxOutputTokens: maxOutputTokens,
                                requestType: Self.proxyRequestType(for: fallback, streaming: true)
                            )
                            let fallbackFirstTokenTimeout = Self.firstTokenTimeoutSeconds(for: fallback)
                            timeoutFallbackRequest.timeoutInterval = min(
                                AppConfig.apiTimeoutSeconds,
                                max(fallbackFirstTokenTimeout + 2.0, 6.0)
                            )
                            try await rateLimiter.reserveRequestSlot()
                            let (fbBytes, fbResponse) = try await session.bytes(for: timeoutFallbackRequest)
                            guard let fbHttp = fbResponse as? HTTPURLResponse else {
                                throw AppError.apiResponseMalformed
                            }
                            updateProxyBackpressure(fbHttp)
                            if !(200...299).contains(fbHttp.statusCode) {
                                try validateHTTPResponse(
                                    fbHttp,
                                    body: await self.collectErrorBody(from: fbBytes)
                                )
                            }
                            let fbOutcome = try await self.processSSEStream(
                                bytes: fbBytes,
                                continuation: continuation,
                                traceId: traceId,
                                startTime: startTime,
                                modelName: fallback.rawValue,
                                delivery: delivery,
                                applyFirstTokenTimeout: true,
                                firstTokenTimeoutSeconds: fallbackFirstTokenTimeout
                            )
                            // Keep fallback success accounting symmetric with the
                            // primary path; the request recovered for the user.
                            await rateLimiter.recordSuccess()
                            await self.circuitBreaker.recordSuccess()
                            continuation.yield(.completed(cleanly: fbOutcome.sawDoneMarker, usage: fbOutcome.usage, ttftMs: fbOutcome.ttftMs, finishReason: fbOutcome.finishReason))
                            continuation.finish()
                            return
                        } catch {
                            AppLogger.ai.error("Timeout fallback model also failed: \(error.localizedDescription, privacy: .public)")
                            if delivery.yieldedText {
                                Self.finishDeliveredStream(continuation, delivery: delivery, error: error)
                                return
                            }
                        }
                    }

                    // Phase 4: Enqueue transient failures
                    if nsError.domain == NSURLErrorDomain {
                        await DeadLetterQueue.shared.enqueue(
                            prompt: prompt, model: resolvedModel, temperature: temperature
                        )
                    }
                    continuation.finish(throwing: AppError.requestFailed(statusCode: 0, body: error.localizedDescription))
                }
            }
            // Cancel the in-flight URLSession read when the consumer stops
            // iterating. A superseded answer otherwise keeps streaming to
            // completion in the background, billed in full and discarded.
            continuation.onTermination = { @Sendable _ in pump.cancel() }
        }
    }

    // MARK: - Non-Streaming (for Alternative Generation)

    /// Generate a complete response (non-streaming), used for alternative answers.
    ///
    /// Returns only the text. Callers that need token accounting must use
    /// `generateResponseDetailed` — the metrics belong to the call that produced
    /// them and are no longer readable from shared client state afterwards.
    public func generateResponse(
        prompt: String,
        systemInstruction: String? = nil,
        model: AIModel = AppConfig.primaryAIModel,
        temperature: Double = 0.7,
        maxOutputTokens: Int? = nil,
        priority: RequestPriority = .interactive,
        capability: String? = nil
    ) async throws -> String {
        try await generateResponseDetailed(
            prompt: prompt,
            systemInstruction: systemInstruction,
            model: model,
            temperature: temperature,
            maxOutputTokens: maxOutputTokens,
            priority: priority,
            capability: capability
        ).text
    }

    /// Generate a complete response together with the usage for *that* request.
    public func generateResponseDetailed(
        prompt: String,
        systemInstruction: String? = nil,
        model: AIModel = AppConfig.primaryAIModel,
        temperature: Double = 0.7,
        maxOutputTokens: Int? = nil,
        priority: RequestPriority = .interactive,
        capability: String? = nil
    ) async throws -> AIGenerationResult {
        let startedAt = Date()
        if priority == .background && proxyShedBackground {
            AppLogger.network.debug("Skipping background proxy request while the server is shedding background work")
            throw AppError.rateLimitExceeded(
                retryAfter: 1,
                message: "Background assistance paused while the account is under request pressure."
            )
        }

        do {
            // Route through Supabase Edge Function proxy
            let request = try await buildProxyRequest(
                prompt: prompt,
                systemInstruction: systemInstruction,
                model: model,
                temperature: temperature,
                maxOutputTokens: maxOutputTokens,
                requestType: Self.proxyRequestType(for: model, streaming: false),
                priority: priority,
                capability: capability
            )

            try await rateLimiter.reserveRequestSlot()
            let (data, response) = try await session.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse else {
                throw AppError.apiResponseMalformed
            }
            updateProxyBackpressure(httpResponse)
            try validateHTTPResponse(httpResponse, body: data)

            let parsed = try parseNonStreamingResponse(data)
            return AIGenerationResult(
                text: parsed.text,
                usage: parsed.usage,
                ttftMs: Int(Date().timeIntervalSince(startedAt) * 1000),
                provenance: AIResponseProvenance.parse(data, usedClientFallback: false)
            )
        } catch let appError as AppError {
            let fallback = Self.compatibilityFallbackModel(for: model)
            if AppConfig.enableModelFallback,
               fallback != model,
               (Self.shouldFallbackAfterMalformed(for: model) || Self.shouldFallbackAfterHTTPError(appError, model: model)),
               {
                   if case .apiResponseMalformed = appError { return true }
                   if Self.shouldFallbackAfterHTTPError(appError, model: model) { return true }
                   return false
               }() {
                AppLogger.ai.warning("Non-streaming request failed for \(model.rawValue, privacy: .public); retrying with fallback \(fallback.rawValue, privacy: .public)")

                let fallbackRequest = try await buildProxyRequest(
                    prompt: prompt,
                    systemInstruction: systemInstruction,
                    model: fallback,
                    temperature: temperature,
                    maxOutputTokens: maxOutputTokens,
                    requestType: Self.proxyRequestType(for: fallback, streaming: false),
                    priority: priority,
                    capability: capability
                )

                try await rateLimiter.reserveRequestSlot()
                let (fallbackData, fallbackResponse) = try await session.data(for: fallbackRequest)

                guard let fallbackHTTP = fallbackResponse as? HTTPURLResponse else {
                    throw AppError.apiResponseMalformed
                }
                updateProxyBackpressure(fallbackHTTP)
                try validateHTTPResponse(fallbackHTTP, body: fallbackData)

                let parsed = try parseNonStreamingResponse(fallbackData)
                return AIGenerationResult(
                    text: parsed.text,
                    usage: parsed.usage,
                    ttftMs: Int(Date().timeIntervalSince(startedAt) * 1000),
                    provenance: AIResponseProvenance.parse(fallbackData, usedClientFallback: true)
                )
            }
            throw appError
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled {
                throw CancellationError()
            }
            throw error
        }
    }

    // MARK: - Vision (Multimodal) Response

    /// Generates a non-streaming response with both text and image input on the
    /// user's answer model when it reads images, otherwise GPT-6 Luna. The
    /// dedicated server route re-checks the model and the plan, so a modified
    /// client cannot select an arbitrary multimodal model or bypass vision
    /// billing. Used for screenshot analysis and screen context reading.
    public func generateVisionResponse(
        prompt: String,
        imageBase64: String,
        mimeType: String = "image/jpeg",
        systemInstruction: String? = nil,
        temperature: Double = 0.2,
        maxOutputTokens: Int? = 1024
    ) async throws -> String {
        let token = try await SupabaseService.shared.getAccessToken()
        var request = URLRequest(url: SupabaseService.proxyURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setDeviceIdentity()
        request.setValue(SupabaseService.getAnonKey(), forHTTPHeaderField: "apikey")
        // One vision route for every tier that has vision; the plan's vision
        // tier is still enforced server-side.
        let selected = await SubscriptionService.shared.selectedAnswerModel
        let visionModel = selected.isPremium ? selected : AppConfig.screenReaderModel
        request.setValue("openrouter_vision", forHTTPHeaderField: "x-request-type")
        request.setValue(visionModel.rawValue, forHTTPHeaderField: "x-model")
        if let profileID = await Self.proxyCompatibleProfileIdentifier() {
            request.setValue(profileID, forHTTPHeaderField: "x-profile-id")
        }

        // Rebuild the body to include image data for the proxy
        var body: [String: Any] = [
            "prompt": prompt,
            "temperature": temperature,
            "image_base64": imageBase64,
            "image_mime_type": mimeType,
        ]
        if let sys = systemInstruction { body["system_instruction"] = sys }
        if let maxTokens = maxOutputTokens { body["max_output_tokens"] = maxTokens }

        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 30.0 // Vision requests may take longer

        do {
            // `session`, not `URLSession.shared`: the configured session is what
            // carries the connection pooling, the TLS 1.3 floor and the resource
            // timeouts every other call in this client relies on. Vision requests
            // ran outside all of it, opening their own connection to the same
            // host instead of multiplexing over the existing one.
            try await rateLimiter.reserveRequestSlot()
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw AppError.apiResponseMalformed
            }

            extractRateLimitHeaders(httpResponse)
            try validateHTTPResponse(httpResponse, body: data)

            let parsed = try parseNonStreamingResponse(data)
            return parsed.text
        } catch let error as AppError {
            throw error
        } catch {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled {
                throw CancellationError()
            }
            throw error
        }
    }

    // MARK: - Reference Embeddings

    public enum EmbeddingInputType: String, Sendable {
        /// One question, on the live path. Not billed per call; server admission and request budgets still apply.
        case query
        /// A batch of reference-document chunks. Billed on its real cost.
        case document
    }

    /// Embeds `inputs` with the reference-document model through the proxy
    /// (`openrouter_embed`). Returns one base64 float32 vector per input, in
    /// order — the format `ReferenceLibrary` reads.
    public func generateEmbeddings(_ inputs: [String], as inputType: EmbeddingInputType) async throws -> [String] {
        let token = try await SupabaseService.shared.getAccessToken()
        var request = URLRequest(url: SupabaseService.proxyURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setDeviceIdentity()
        request.setValue(SupabaseService.getAnonKey(), forHTTPHeaderField: "apikey")
        request.setValue("openrouter_embed", forHTTPHeaderField: "x-request-type")
        request.setValue(MeetingFlowCore.referenceEmbeddingModel(), forHTTPHeaderField: "x-model")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "input_type": inputType.rawValue,
            "inputs": inputs,
        ])
        request.timeoutInterval = inputType == .query ? 5 : 40

        do {
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else { throw AppError.apiResponseMalformed }
            try validateHTTPResponse(httpResponse, body: data)
            guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let vectors = payload["vectors"] as? [String], vectors.count == inputs.count else {
                throw AppError.apiResponseMalformed
            }
            return vectors
        } catch let error as AppError {
            throw error
        } catch {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled {
                throw CancellationError()
            }
            throw error
        }
    }

    // MARK: - Request Priority

    /// Saved profile identifiers are normally UUID v4 values. Omit the
    /// optional header for legacy deterministic IDs so the proxy can use its
    /// legacy slot instead of rejecting an otherwise valid AI request.
    private static func proxyCompatibleProfileIdentifier() async -> String? {
        let value = await MainActor.run {
            ProfileManager.shared.activeProfile.id.uuidString.lowercased()
        }
        let characters = Array(value)
        guard characters.count == 36,
              characters[8] == "-", characters[13] == "-",
              characters[18] == "-", characters[23] == "-",
              "12345678".contains(characters[14]),
              "89ab".contains(characters[19]) else { return nil }
        guard characters.enumerated().allSatisfy({ index, character in
            [8, 13, 18, 23].contains(index) || character.isHexDigit
        }) else { return nil }
        return value
    }

    /// How a request should be treated when the account is under rate pressure.
    ///
    /// The server runs one token bucket per user. Interactive work — the answer
    /// a user is watching stream — may drain it to empty. Background work must
    /// leave a reserve, so a runaway prefetch loop sheds itself rather than
    /// starving a live answer. Getting this wrong in the safe direction (a
    /// background call marked interactive) only costs headroom; getting it wrong
    /// the other way would delay something someone is waiting on, so the default
    /// is `interactive`.
    public enum RequestPriority: String, Sendable {
        case interactive
        case background
    }

    // MARK: - Meeting warm-up

    /// Result of the meeting-start warm-up.
    public struct MeetingWarmup: Sendable {
        public let modelReady: Bool
        public let modelMilliseconds: Int?
        public let creditsUsed: Double?
        public let creditsLimit: Double?
        public let packCredits: Double
    }

    /// Run every server admission check and prime the model's prompt cache
    /// with this meeting's system instruction, before anyone asks a question.
    ///
    /// Throws the same `AppError` an answer would, so an account problem (no
    /// credits, unverified email, profile limit) surfaces when the meeting
    /// starts instead of as a failed first answer. Not billed to the user.
    public func warmUp(systemInstruction: String) async throws -> MeetingWarmup {
        var request = try await buildProxyRequest(
            prompt: "",
            systemInstruction: systemInstruction,
            model: AppConfig.primaryAIModel,
            temperature: 0,
            maxOutputTokens: 1,
            requestType: "openrouter_warmup",
            priority: .background
        )
        request.timeoutInterval = 12
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AppError.apiResponseMalformed
        }
        guard (200...299).contains(http.statusCode) else {
            throw Self.proxyError(
                status: http.statusCode,
                body: data,
                retryAfterHeader: http.value(forHTTPHeaderField: "Retry-After")
            )
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return MeetingWarmup(
            modelReady: json["model_ready"] as? Bool ?? false,
            modelMilliseconds: json["model_ms"] as? Int,
            creditsUsed: (json["credits_used"] as? NSNumber)?.doubleValue,
            creditsLimit: (json["credits_limit"] as? NSNumber)?.doubleValue,
            packCredits: (json["pack_credits"] as? NSNumber)?.doubleValue ?? 0
        )
    }

    // MARK: - Proxy Request Building

    /// Build an authenticated request to the Supabase ai-proxy Edge Function.
    /// The proxy handles API key management, rate limiting, and usage tracking server-side.
    private func buildProxyRequest(
        prompt: String,
        systemInstruction: String?,
        model: AIModel,
        temperature: Double,
        topP: Double? = nil,
        topK: Int? = nil,
        maxOutputTokens: Int?,
        requestType: String,
        priority: RequestPriority = .interactive,
        capability: String? = nil
    ) async throws -> URLRequest {
        let proxyURL = SupabaseService.proxyURL
        let token = try await SupabaseService.shared.getAccessToken()
        let requestModel = Self.requestCompatibleModel(for: model)

        var request = URLRequest(url: proxyURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setDeviceIdentity()
        request.setValue(SupabaseService.getAnonKey(), forHTTPHeaderField: "apikey")
        request.setValue(requestType, forHTTPHeaderField: "x-request-type")
        request.setValue(requestModel.rawValue, forHTTPHeaderField: "x-model")
        request.setValue(model.rawValue, forHTTPHeaderField: "x-requested-model")
        request.setValue(priority.rawValue, forHTTPHeaderField: "x-request-priority")
        if let profileID = await Self.proxyCompatibleProfileIdentifier() {
            request.setValue(profileID, forHTTPHeaderField: "x-profile-id")
        }
        if let capability {
            request.setValue(capability, forHTTPHeaderField: "x-capability")
        }

        if requestType.hasSuffix("_stream") {
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        }

        // Build the proxy body (simplified — the proxy handles the full provider request)
        var body: [String: Any] = [
            "prompt": prompt,
            "temperature": temperature,
        ]

        // The Edge proxy owns the safety instruction and appends it server-side.
        if let sys = systemInstruction {
            body["system_instruction"] = sys
        }
        if let topP { body["topP"] = topP }
        if let topK { body["topK"] = topK }
        if let maxTokens = maxOutputTokens { body["max_output_tokens"] = maxTokens }

        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    // MARK: - Rate Limit Auto-Detection

    /// The proxy communicates durable token-bucket pressure through response
    /// headers. Keep the latest verdict in the same actor that owns requests so
    /// background speculation and prefetch stop before they consume another
    /// request slot. Interactive responses are never blocked by this flag.
    private func updateProxyBackpressure(_ response: HTTPURLResponse) {
        if let remaining = response.value(forHTTPHeaderField: "x-budget-remaining")
            .flatMap(Double.init)
        {
            proxyBudgetRemaining = remaining
        }
        proxyShedBackground = response.value(forHTTPHeaderField: "x-shed-background") == "1"
    }

    /// Extract rate limit info from provider response headers (informational only).
    /// Limits are now governed by plan-based burst caps in RateLimitManager, not auto-detected.
    private func extractRateLimitHeaders(_ response: HTTPURLResponse) {
        if let limitStr = response.value(forHTTPHeaderField: "x-ratelimit-limit"),
           let limit = Int(limitStr), limit > 0 {
            AppLogger.network.debug("Provider reported rate limit header: \(limit, privacy: .public) rpm")
        }
    }

    // MARK: - SSE Stream Processing

    /// Shared SSE stream processor used by both primary and fallback paths.
    /// Returns whether a [DONE] marker was seen.
    private func processSSEStream(
        bytes: URLSession.AsyncBytes,
        continuation: AsyncThrowingStream<AIStreamEvent, Error>.Continuation,
        traceId: String,
        startTime: Date,
        modelName: String,
        delivery: AIStreamDelivery,
        applyFirstTokenTimeout: Bool,
        firstTokenTimeoutSeconds: Double
    ) async throws -> AIStreamOutcome {
        var firstTokenLogged = false
        var outcome = AIStreamOutcome(sawDoneMarker: false, usage: nil, ttftMs: nil)
        let firstTokenDeadline = applyFirstTokenTimeout
            ? Date().addingTimeInterval(firstTokenTimeoutSeconds)
            : Date.distantFuture

        for try await line in bytes.lines {
            try Task.checkCancellation()

            if !firstTokenLogged && Date() > firstTokenDeadline {
                throw AppError.requestFailed(statusCode: 0, body: "Stream timeout: no data received within \(Int(firstTokenTimeoutSeconds))s")
            }

            guard line.hasPrefix("data: ") else { continue }
            let jsonString = String(line.dropFirst(6))

            if jsonString == "[DONE]" {
                outcome.sawDoneMarker = true
                break
            }

            guard let parsed = parseSSEChunk(jsonString) else { continue }
            if let reason = parsed.finishReason {
                outcome.finishReason = reason
            }
            if let usage = parsed.usage {
                outcome.usage = usage
            }
            guard !parsed.text.isEmpty else { continue }

            if !firstTokenLogged {
                let latencyMs = Int(Date().timeIntervalSince(startTime) * 1000)
                outcome.ttftMs = latencyMs
                AppLogger.network.info("[trace=\(traceId, privacy: .public)] Answer first token: \(latencyMs, privacy: .public)ms model=\(modelName, privacy: .public)")
                firstTokenLogged = true
                await PerformanceProfiler.shared.record(.ttft, valueMs: Double(latencyMs))
            }

            delivery.recordToken(ttftMs: outcome.ttftMs)
            continuation.yield(.token(parsed.text))
        }

        return outcome
    }

    /// A failure after text reached the user must not switch model: the second
    /// model's answer would be appended to the first one's opening words, and a
    /// stall before the 24-character idle guard arms reaches here as a timeout.
    nonisolated static func streamFailureRoute(yieldedText: Bool, retriable: Bool) -> AIStreamFailureRoute {
        if yieldedText { return .endUnclean }
        return retriable ? .retryOnFallback : .fail
    }

    /// End a stream whose text is already on screen as an unclean completion,
    /// so the consumer keeps it or replaces it through its cut-off recovery.
    private nonisolated static func finishDeliveredStream(
        _ continuation: AsyncThrowingStream<AIStreamEvent, Error>.Continuation,
        delivery: AIStreamDelivery,
        error: Error
    ) {
        AppLogger.ai.warning("Stream failed after text was shown; ending it unclean instead of switching model: \(error.localizedDescription, privacy: .public)")
        continuation.yield(.completed(cleanly: false, usage: nil, ttftMs: delivery.ttftMs))
        continuation.finish()
    }

    // Fallback rules live in the shared Rust core (gemini_client.rs) so macOS
    // and Windows cannot drift: each model retries on the other provider; 404,
    // a stalled stream (0) and provider failures (502/503/504) fall back, plan
    // and request errors do not.
    private nonisolated static func compatibilityFallbackModel(for model: AIModel) -> AIModel {
        MeetingFlowCore.compatibilityFallbackModel(model: model.toRust()).toSwift()
    }

    private nonisolated static func requestCompatibleModel(for model: AIModel) -> AIModel {
        MeetingFlowCore.requestCompatibleModel(model: model.toRust()).toSwift()
    }

    private nonisolated static func shouldFallbackAfterMalformed(for model: AIModel) -> Bool {
        MeetingFlowCore.shouldFallbackAfterMalformed(model: model.toRust())
    }

    private nonisolated static func shouldFallbackAfterHTTPError(_ error: AppError, model: AIModel) -> Bool {
        // Only an HTTP status can justify switching provider; the rule ignores
        // every other error kind, so only that case needs converting.
        guard case .requestFailed(let statusCode, let body) = error else { return false }
        return MeetingFlowCore.shouldFallbackAfterHttpError(
            error: .RequestFailed(statusCode: Int32(clamping: statusCode), body: body),
            model: model.toRust()
        )
    }

    nonisolated static func firstTokenTimeoutSeconds(for model: AIModel) -> Double {
        MeetingFlowCore.firstTokenTimeoutSeconds(model: model.toRust())
    }

    /// Waits for `operation` (the request up to its first response bytes) for at
    /// most `seconds`. A provider that stays silent past that is abandoned: the
    /// request is cancelled and the error is `NSURLErrorTimedOut`, which the
    /// stream's existing timeout route turns into a fallback-model retry.
    ///
    /// URLSession's own request timeout only fires at 6s (`firstToken + 2`, floor
    /// 6), so without this a stalled primary cost 6s before the fallback began.
    nonisolated static func withFirstResponseDeadline<T: Sendable>(
        seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw URLError(.timedOut) }
            return first
        }
    }

    // MARK: - Response Parsing

    func parseSSEChunk(_ jsonString: String) -> AIParsedChunk? {
        guard let data = jsonString.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return nil
        }

        let usage = extractUsageMetadata(from: json)
        // A streamed chunk's parts are token deltas — concatenate exactly.
        let text = Self.extractJoinedText(from: json, mode: .verbatim) ?? ""

        return AIParsedChunk(finishReason: AIResponseProvenance.finishReason(in: json), text: text, usage: usage)
    }

    func parseNonStreamingResponse(_ data: Data) throws -> AIParsedResponse {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              // A completed response's parts are whole blocks, where a missing
              // separator is a real defect worth repairing.
              let extracted = Self.extractJoinedText(from: json, mode: .repairWordBoundaries)
        else {
            throw AppError.apiResponseMalformed
        }
        
        let text = extracted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw AppError.apiResponseMalformed
        }
        
        return AIParsedResponse(text: text, usage: extractUsageMetadata(from: json))
    }

    private func extractUsageMetadata(from json: [String: Any]) -> AITokenUsage? {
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
        return AITokenUsage(promptTokenCount: prompt, candidatesTokenCount: output, totalTokenCount: total)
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

    /// Every answer model is served through OpenRouter.
    private nonisolated static func proxyRequestType(for model: AIModel, streaming: Bool) -> String {
        _ = model
        return streaming ? "openrouter_stream" : "openrouter_generate"
    }

    /// The structured error the proxy returns alongside a non-2xx status.
    ///
    /// The status code alone is ambiguous and mapping on it was actively
    /// misleading users. The proxy answers 403 for five different, separately
    /// actionable conditions (email unconfirmed, vision tier, model allowlist,
    /// capability gate, saved-profile limit) and 429 for two (a transient burst
    /// limit versus a spent monthly allowance). These flags are what tell them
    /// apart.
    struct ProxyErrorPayload: Decodable {
        let error: String?
        let verificationRequired: Bool?
        let upgradeRequired: Bool?
        let retryAfter: Double?
        let scope: String?
        let code: String?

        enum CodingKeys: String, CodingKey {
            case error
            case code
            case verificationRequired = "verification_required"
            case upgradeRequired = "upgrade_required"
            case retryAfter = "retry_after"
            case scope
        }

        static func decode(_ body: Data?) -> ProxyErrorPayload? {
            guard let body, !body.isEmpty else { return nil }
            return try? JSONDecoder().decode(ProxyErrorPayload.self, from: body)
        }
    }

    /// Map a proxy response to an error that says what the user must actually do.
    ///
    /// This used to key on the status code alone and discard the body entirely,
    /// which produced two harmful outcomes. Every 403 became `invalidAPIKey` —
    /// "Session expired, please sign out and back in" — so a user who simply had
    /// not clicked the link in their signup email, or who needed a higher plan,
    /// was sent through a re-authentication loop that could never fix it. And
    /// every 429 became "Monthly AI credits exhausted. Upgrade your plan", so
    /// asking three questions in twenty seconds — which the proxy treats as an
    /// ordinary exchange and recovers from in about a second — produced a false
    /// upsell instead of "try again in a moment".
    private func validateHTTPResponse(_ response: HTTPURLResponse, body: Data? = nil) throws {
        if (200...299).contains(response.statusCode) { return }
        throw Self.proxyError(
            status: response.statusCode,
            body: body,
            retryAfterHeader: response.value(forHTTPHeaderField: "Retry-After")
        )
    }

    /// Pure status+body -> error mapping, separated so the contract with the
    /// proxy can be tested without standing up a URLSession.
    static func proxyError(status: Int, body: Data?, retryAfterHeader: String?) -> AppError {
        let payload = ProxyErrorPayload.decode(body)
        let serverMessage = payload?.error?.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = (serverMessage?.isEmpty == false) ? serverMessage : nil

        switch status {
        case 400:
            return .apiResponseMalformed

        case 403:
            // A suspended account: shown as the server wrote it. Falling through to
            // `invalidAPIKey` would tell the user to sign out and back in, which a
            // suspension never lets them do.
            if payload?.code == "account_suspended" {
                return .planUpgradeRequired(message: message)
            }
            if payload?.verificationRequired == true {
                return .emailVerificationRequired(message: message)
            }
            if payload?.upgradeRequired == true {
                return .planUpgradeRequired(message: message)
            }
            // A 403 with no marker is a genuine credential problem.
            return .invalidAPIKey

        case 401:
            return .invalidAPIKey

        case 429:
            // `upgrade_required` separates a spent allowance from ordinary
            // pacing. Prefer the server's own Retry-After over a flat 60s so the
            // client stands down for as long as the limiter actually needs.
            let retryAfter = payload?.retryAfter ?? retryAfterHeader.flatMap(Double.init) ?? 60
            if payload?.code == "credits_exhausted" {
                // The server's prose ("Usage limit exceeded") names the state
                // but not the way out, which is the only thing the user needs.
                return .planUpgradeRequired(message: SubscriptionService.outOfCreditsMessage(resetsAt: nil))
            }
            if payload?.upgradeRequired == true {
                return .planUpgradeRequired(
                    message: message ?? SubscriptionService.outOfCreditsMessage(resetsAt: nil)
                )
            }
            return .rateLimitExceeded(retryAfter: retryAfter, message: message)

        case 500...503:
            return .modelOverloaded

        default:
            return .requestFailed(statusCode: status, body: message ?? "")
        }
    }

    /// Read a bounded error body from a streaming response.
    ///
    /// The streaming path has an `AsyncBytes` rather than a `Data`, and an error
    /// response is a small JSON object, so collecting it costs nothing and is
    /// what lets the streaming path produce the same actionable errors as the
    /// non-streaming one. Bounded so a misbehaving upstream cannot stream
    /// unbounded data into a buffer here.
    private func collectErrorBody(from bytes: URLSession.AsyncBytes) async -> Data? {
        var collected = Data()
        let limit = 8 * 1024
        do {
            for try await byte in bytes {
                collected.append(byte)
                if collected.count >= limit { break }
            }
        } catch {
            return collected.isEmpty ? nil : collected
        }
        return collected.isEmpty ? nil : collected
    }

    /// How to combine a response's `parts[]`, which differs by entry point.
    ///
    /// The two cases are indistinguishable at any single character boundary but
    /// perfectly distinguishable by provenance, so the decision is made by the
    /// caller rather than guessed at from the text. Mirrors `PartJoinMode` in
    /// the shared Rust core.
    nonisolated enum PartJoinMode {
        /// Concatenate exactly. For streamed token deltas.
        case verbatim
        /// Insert a separator where one is clearly missing. For a completed
        /// response's `parts[]`, which are whole blocks rather than deltas.
        case repairWordBoundaries
    }

    nonisolated private static func extractJoinedText(
        from json: [String: Any],
        mode: PartJoinMode
    ) -> String? {
        guard let candidates = json["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]]
        else {
            return nil
        }

        let text = joinTextParts(parts.compactMap { $0["text"] as? String }, mode: mode)

        return text.isEmpty ? nil : text
    }

    nonisolated static func joinTextParts(_ fragments: [String], mode: PartJoinMode) -> String {
        fragments.reduce(into: "") { accumulated, fragment in
            if mode == .repairWordBoundaries,
               shouldInsertSpace(between: accumulated, and: fragment) {
                accumulated.append(" ")
            }

            accumulated.append(fragment)
        }
    }

    nonisolated private static func shouldInsertSpace(between accumulatedText: String, and nextFragment: String) -> Bool {
        guard
            let last = accumulatedText.last(where: { !$0.isWhitespace }),
            let first = nextFragment.first(where: { !$0.isWhitespace })
        else {
            return false
        }

        if accumulatedText.last?.isWhitespace == true || nextFragment.first?.isWhitespace == true {
            return false
        }

        let closingPunctuation: Set<Character> = [",", ".", "!", "?", ";", ":", ")", "]", "}", "\""]
        let openingPunctuation: Set<Character> = ["(", "[", "{", "\""]
        let apostrophes: Set<Character> = ["'", "’"]
        let sentencePunctuation: Set<Character> = [".", "!", "?", ";", ":"]

        if apostrophes.contains(first) || closingPunctuation.contains(first) {
            return false
        }

        if openingPunctuation.contains(last) {
            return false
        }

        if last.isLetter || last.isNumber {
            return first.isLetter || first.isNumber
        }

        if sentencePunctuation.contains(last) && (first.isLetter || first.isNumber) {
            return true
        }

        // A closing "»" ends a marked clause: the next word starts a new one.
        if last == "»" && (first.isLetter || first.isNumber) {
            return true
        }

        if isStandaloneBulletMarker(in: accumulatedText) && (first.isLetter || first.isNumber) {
            return true
        }

        return false
    }

    nonisolated private static func isStandaloneBulletMarker(in text: String) -> Bool {
        let trimmedLine = text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .last?
            .trimmingCharacters(in: .whitespaces) ?? text.trimmingCharacters(in: .whitespaces)

        return trimmedLine == "-" || trimmedLine == "•" || trimmedLine == "*"
    }
}
