import Foundation

// MARK: - OpenAITranscriptionEngine

/// Swift actor wrapping OpenRouter's transcription API.
/// Uses Microsoft MAI-Transcribe 2 for accurate, low-latency cloud final
/// transcripts: 60 languages with automatic identification and code switching,
/// at $0.10 per audio hour against Nova-3's $0.0043 per audio minute.
///
/// This is the **batch** lane only. The live caption path is Deepgram Flux
/// (`DeepgramFluxEngine`), which needs a streaming WebSocket that MAI-Transcribe
/// 2 does not expose — do not "unify" the two on this model.
public actor OpenAITranscriptionEngine {
    nonisolated static let transcriptionModel = "microsoft/mai-transcribe-2"
    nonisolated static let proxyRequestType = "openrouter_stt"

    // MARK: - Singleton

    public static let shared = OpenAITranscriptionEngine()
    private init() {}

    // MARK: - State

    public private(set) var isLoaded: Bool = true
    public private(set) var isTranscribing: Bool = false

    // MARK: - URLSession

    /// `nonisolated` so a request never has to acquire the actor. `URLSession` is
    /// thread-safe and each call is independent.
    private nonisolated let session: URLSession = {
        let config = URLSessionConfiguration.default
        // Session-wide ceiling. Each request narrows this to a value scaled to
        // its own clip length via `request.timeoutInterval`, so this must be the
        // maximum rather than the typical case — a lower value here would clamp
        // the per-request deadline back down and re-break long utterances.
        config.timeoutIntervalForRequest = AppConfig.openAITranscriptionTimeoutCeiling
        config.timeoutIntervalForResource = AppConfig.openAITranscriptionTimeoutCeiling * 2
        config.httpMaximumConnectionsPerHost = 6
        config.waitsForConnectivity = true
        config.tlsMinimumSupportedProtocolVersion = .TLSv13
        return URLSession(configuration: config)
    }()

    // MARK: - Transcription

    /// Transcribe a batch of 16kHz mono PCM float32 samples.
    ///
    /// **Deliberately `nonisolated`.** This used to be an actor-isolated method,
    /// on the reasoning that "the actor already serializes access" — but
    /// serialization is precisely the wrong property here. Live captions and the
    /// committed final are separate requests against the same engine, so every
    /// final had to wait for all in-flight partials to finish first. At roughly a
    /// second per round trip that turned a ~1.1s transcription into many seconds
    /// of queueing, and raising the partial budget made it proportionally worse.
    ///
    /// The requests are independent HTTP calls with no shared mutable state, so
    /// there is nothing for the actor to protect. Ordering is the caller's
    /// concern: `STTService` already sequences finals and supersedes stale
    /// partials by generation number.
    ///
    /// - Parameters:
    ///   - samples: Raw audio samples (at least 0.3s recommended).
    ///   - isFinal: Whether this is a final transcription.
    /// - Returns: `TranscriptionResult` with text, confidence, and language.
    /// - Throws: `AppError` for various failure conditions.
    public nonisolated func transcribe(_ samples: [Float], isFinal: Bool = true) async throws -> TranscriptionResult {
        guard !samples.isEmpty else {
            return TranscriptionResult(text: "", confidence: 0, isFinal: isFinal)
        }

        return try await performTranscription(samples, isFinal: isFinal)
    }

    private nonisolated func performTranscription(_ samples: [Float], isFinal: Bool) async throws -> TranscriptionResult {
        let start = Date()
        
        // ── Bound Audio Length ──
        // Bounded to the same window the speech buffer keeps, so a long utterance
        // is uploaded whole. This was a hardcoded 15s against a 30s buffer, and
        // because the cap keeps the *suffix*, the first half of a long question
        // was silently dropped before it ever reached the provider.
        let maxSamples = Int(AppConfig.cloudTranscriptionMaxAudioSeconds * AppConfig.audioSampleRate)
        let cappedSamples = samples.count > maxSamples ? Array(samples.suffix(maxSamples)) : samples
        if samples.count > maxSamples {
            AppLogger.stt.warning(
                "Utterance exceeded the \(AppConfig.cloudTranscriptionMaxAudioSeconds, privacy: .public)s cloud window; \(samples.count - maxSamples, privacy: .public) leading samples dropped"
            )
        }
        let durationSec = Double(cappedSamples.count) / AppConfig.audioSampleRate
        
        // Route through Supabase Edge Function proxy (no API key needed — stored server-side)
        let token: String
        do {
            token = try await SupabaseService.shared.getAccessToken()
        } catch {
            AppLogger.stt.error("❌ Not authenticated for cloud transcription")
            throw AppError.invalidAPIKey
        }

        // Wait for subscription data on first use.
        //
        // This is on the critical path between "speaker stopped talking" and
        // "answer starts generating", so a 3s ceiling was far too generous: it
        // could triple the perceived latency of the first question of a meeting
        // to protect a quota the proxy re-checks server-side anyway. Wait briefly
        // for a definitive local answer, then proceed and let the server decide.
        if await !SubscriptionService.shared.hasLoadedInitialData {
            for _ in 0..<Int(AppConfig.subscriptionReadinessWaitSeconds / 0.05) {
                try await Task.sleep(for: .milliseconds(50))
                if await SubscriptionService.shared.hasLoadedInitialData { break }
            }
        }

        // Only refuse locally once we actually know the quota is exhausted. An
        // unloaded subscription is not a "no".
        if await SubscriptionService.shared.hasLoadedInitialData {
            guard await SubscriptionService.shared.canStartBillableRequest else {
                throw AppError.rateLimitExceeded(
                    retryAfter: 60,
                    message: "Monthly transcription usage exhausted for the current plan."
                )
            }
        }

        // Optimistically track the same cost basis as the server. The server
        // derives duration from WAV bytes and remains authoritative.
        let sttCredits = (max(1.0, durationSec) / 60.0) * AppConfig.creditCostSTTPerMinute
        await SubscriptionService.shared.addPendingCredits(sttCredits)

        let wavData = floatSamplesToWAVData(cappedSamples)
        AppLogger.stt.info("📤 Sending \(wavData.count) bytes to OpenRouter MAI-Transcribe 2...")
        
        let request = try buildProxyRequest(
            audioData: wavData,
            token: token,
            model: Self.transcriptionModel,
            durationSec: durationSec
        )
        AppLogger.stt.info("🚀 POSTing to \(request.url?.absoluteString ?? "nil", privacy: .public)")
        
        do {
            // Check cancellation before network call
            try Task.checkCancellation()
            
            let (data, response) = try await session.data(for: request)
            
            guard let httpResponse = response as? HTTPURLResponse else {
                AppLogger.stt.error("❌ Invalid response type from OpenRouter")
                throw AppError.apiResponseMalformed
            }
            
            AppLogger.stt.info("📥 OpenRouter Response Status: \(httpResponse.statusCode, privacy: .public)")
            
            do {
                try validateHTTPResponse(httpResponse, data: data)
            } catch {
                if let body = String(data: data, encoding: .utf8) {
                    AppLogger.stt.error("❌ OpenRouter Error Body: \(body, privacy: .private)")
                }
                throw error
            }
            
            let result = try parseResponse(data, isFinal: isFinal, startTime: start)
            
            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            AppLogger.stt.info("Nova-3 transcription completed in \(elapsed, privacy: .public)ms (\(result.text.count, privacy: .public) chars)")
            
            await PerformanceProfiler.shared.record(.sttLatency, valueMs: Double(elapsed))
            
            return result
            
        } catch let appError as AppError {
            throw appError
        } catch is CancellationError {
            // Re-throw cleanly so the caller's `catch is CancellationError` handles it
            // without triggering the error display sleep.
            throw CancellationError()
        } catch {
            // Check cooperative cancellation — URLSession throws NSURLErrorCancelled
            // when the Task is cancelled, which is NOT a real network error.
            try Task.checkCancellation()
            
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain {
                if nsError.code == NSURLErrorTimedOut {
                    throw AppError.timeout(
                        after: AppConfig.cloudTranscriptionTimeout(forAudioSeconds: durationSec)
                    )
                }
                // URLSession cancellation shows up as NSURLErrorCancelled
                if nsError.code == NSURLErrorCancelled {
                    throw CancellationError()
                }
                throw AppError.networkUnavailable
            }
            throw AppError.transcriptionFailed(reason: error.localizedDescription)
        }
    }

    // MARK: - Audio Conversion

    /// Convert Float32 samples (16kHz mono) to WAV Data.
    /// WAV format: 44-byte header + PCM data
    private nonisolated func floatSamplesToWAVData(_ samples: [Float]) -> Data {
        let sampleRate: UInt32 = 16000
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16

        // One bulk copy out of a preallocated buffer. Appending a 2-byte `Data`
        // per sample allocated and grew 240k times for a 15s window, on the
        // critical path between the speaker stopping and the request going out.
        var pcm = [Int16](repeating: 0, count: samples.count)
        for index in samples.indices {
            let clamped = max(-1.0, min(1.0, samples[index]))
            pcm[index] = Int16(clamped * Float(Int16.max)).littleEndian
        }
        let pcmData = pcm.withUnsafeBufferPointer { Data(buffer: $0) }

        let dataSize = UInt32(pcmData.count)
        let fileSize = 36 + dataSize

        var header = Data()
        header.append(contentsOf: "RIFF".utf8)
        header.append(uInt32LE(fileSize))
        header.append(contentsOf: "WAVE".utf8)
        header.append(contentsOf: "fmt ".utf8)
        header.append(uInt32LE(16))                                     // Chunk size
        header.append(uInt16LE(1))                                      // PCM
        header.append(uInt16LE(numChannels))
        header.append(uInt32LE(sampleRate))
        header.append(uInt32LE(sampleRate * UInt32(numChannels) * UInt32(bitsPerSample / 8)))
        header.append(uInt16LE(numChannels * (bitsPerSample / 8)))
        header.append(uInt16LE(bitsPerSample))
        header.append(contentsOf: "data".utf8)
        header.append(uInt32LE(dataSize))

        return header + pcmData
    }

    private nonisolated func uInt32LE(_ value: UInt32) -> Data {
        var val = value.littleEndian
        return Data(bytes: &val, count: 4)
    }
    private nonisolated func uInt16LE(_ value: UInt16) -> Data {
        var val = value.littleEndian
        return Data(bytes: &val, count: 2)
    }

    // MARK: - Request Builder (Proxy)

    /// Build a request to the Supabase ai-proxy Edge Function for OpenRouter STT.
    /// The proxy holds the OpenRouter key and forwards the WAV payload.
    private nonisolated func buildProxyRequest(audioData: Data, token: String, model: String, durationSec: TimeInterval) throws -> URLRequest {
        let url = SupabaseService.proxyURL

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setDeviceIdentity()
        request.setValue(SupabaseService.getAnonKey(), forHTTPHeaderField: "apikey")
        request.setValue(Self.proxyRequestType, forHTTPHeaderField: "x-request-type")
        request.setValue(model, forHTTPHeaderField: "x-model")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue(String(format: "%.3f", durationSec), forHTTPHeaderField: "x-audio-duration")
        // Pass the user's selected language to the proxy for accurate transcription
        let langCode = WhisperModelResolver.currentLanguageCode()
        request.setValue(langCode, forHTTPHeaderField: "x-language")
        // Scaled to this clip: a short utterance still fails fast, a full-length
        // one gets the room it needs to land.
        request.timeoutInterval = AppConfig.cloudTranscriptionTimeout(forAudioSeconds: durationSec)
        request.httpBody = audioData
        return request
    }

    nonisolated static func responseFormat(for model: String) -> String {
        switch model {
        case "microsoft/mai-transcribe-2", "deepgram/nova-3", "gpt-4o-mini-transcribe", "gpt-4o-transcribe":
            return "json"
        default:
            return "verbose_json"
        }
    }

    // MARK: - Response Parser

    private nonisolated func parseResponse(_ data: Data, isFinal: Bool, startTime: Date) throws -> TranscriptionResult {
        // Try structured response first
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            // Check for error response
            if let error = json["error"] as? [String: Any],
               let message = error["message"] as? String {
                AppLogger.stt.error("OpenAI API Error: \(message)")
                throw AppError.transcriptionFailed(reason: message)
            }

            let text = json["text"] as? String ?? ""
            let language = json["language"] as? String ?? "en"

            // Try to extract word-level confidence from segments
            var avgConfidence: Double = 0.95
            if let segments = json["segments"] as? [[String: Any]] {
                let confidences = segments.compactMap { $0["avg_logprob"] as? Double }
                if !confidences.isEmpty {
                    let avgLogprob = confidences.reduce(0, +) / Double(confidences.count)
                    avgConfidence = min(1.0, max(0.0, exp(avgLogprob)))
                }
            }

            return TranscriptionResult(
                text: text,
                confidence: Float(avgConfidence),
                detectedLanguage: language,
                isFinal: isFinal
            )
        }

        // Fallback: try plain text
        if let text = String(data: data, encoding: .utf8), !text.isEmpty {
            return TranscriptionResult(text: text, confidence: 0.9, isFinal: isFinal)
        }

        throw AppError.apiResponseMalformed
    }

    // MARK: - HTTP Validation

    private nonisolated func validateHTTPResponse(_ response: HTTPURLResponse, data: Data) throws {
        switch response.statusCode {
        case 200..<300:
            return
        case 401:
            throw AppError.invalidAPIKey
        case 429:
            throw AppError.rateLimitExceeded(retryAfter: 60)
        default:
            let body = String(data: data, encoding: .utf8) ?? "No body"
            throw AppError.transcriptionFailed(reason: "HTTP \(response.statusCode): \(body.prefix(200))")
        }
    }
}
