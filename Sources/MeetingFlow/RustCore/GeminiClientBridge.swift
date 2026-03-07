import Foundation

// MARK: - GeminiClientBridge
//
// Phase 2: Swift bridge to the shared Rust GeminiClient via UniFFI.
//
// The Rust GeminiClient handles:
//   - HTTP + SSE streaming to Gemini API (reqwest + eventsource)
//   - Rate limiting (token bucket with exponential backoff)
//   - Error handling and retries
//
// This bridge preserves the existing AsyncThrowingStream<String, Error> API
// so all callers (STTService, ResponseManager, CoordinatorViewModel) are unchanged.

#if canImport(MeetingFlowCore)
import MeetingFlowCore

public actor GeminiClientBridge {

    // MARK: - Singleton
    public static let shared = GeminiClientBridge()
    private init() {}

    // MARK: - Rust core client (initialised lazily when API key is available)
    private var rustClient: GeminiClient?

    /// Configure the Gemini client with an API key retrieved from macOS Keychain.
    public func configure(apiKey: String) {
        rustClient = GeminiClient(apiKey: apiKey)
    }

    // MARK: - Streaming API (drop-in for GeminiAPIClient.streamResponse)

    /// Stream a Gemini response token by token using the Rust SSE implementation.
    /// Returns an AsyncThrowingStream identical to the original Swift implementation.
    public func streamResponse(
        prompt: String,
        model: GeminiModel = AppConfig.primaryGeminiModel,
        temperature: Double = AppConfig.generationTemperature,
        useAdaptiveModel: Bool? = nil
    ) -> AsyncThrowingStream<String, Error> {
        return AsyncThrowingStream { continuation in
            Task {
                guard let client = rustClient else {
                    continuation.finish(throwing: AppError.invalidAPIKey)
                    return
                }

                let rustModel = model.toRust()
                let callback = SwiftStreamCallback(continuation: continuation)

                // Rust handles rate-limiting and SSE parsing internally.
                await client.streamResponse(
                    prompt: prompt,
                    model: rustModel,
                    temperature: temperature,
                    callback: callback
                )
            }
        }
    }

    /// Non-streaming generation (for alternative answers).
    public func generateResponse(
        prompt: String,
        model: GeminiModel = .gemini25Flash,
        temperature: Double = 0.7
    ) async throws -> String {
        guard let client = rustClient else {
            throw AppError.invalidAPIKey
        }
        return try await client.generateResponse(
            prompt: prompt,
            model: model.toRust(),
            temperature: temperature
        )
    }
}

// MARK: - StreamCallback bridge (UniFFI callback → AsyncThrowingStream)

/// Implements the Rust StreamCallback protocol so tokens flow into the Swift AsyncThrowingStream.
final class SwiftStreamCallback: StreamCallback {
    private let continuation: AsyncThrowingStream<String, Error>.Continuation

    init(continuation: AsyncThrowingStream<String, Error>.Continuation) {
        self.continuation = continuation
    }

    func onToken(token: String) {
        continuation.yield(token)
    }

    func onComplete() {
        continuation.finish()
    }

    func onError(message: String) {
        continuation.finish(throwing: AppError.requestFailed(statusCode: 0, body: message))
    }
}
#else
// Fallback: compile against original Swift implementation
public typealias GeminiClientBridge = GeminiAPIClient
#endif
