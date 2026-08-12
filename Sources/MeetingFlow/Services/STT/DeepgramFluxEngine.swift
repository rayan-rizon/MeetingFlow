import Foundation

// MARK: - DeepgramFluxEngine

/// Live transcription over Deepgram Flux through Meeting Flow's authenticated,
/// metered relay. The desktop never receives or contacts the provider with a key.
///
/// Flux differs from the Nova-3 batch path in the one way that matters here: it
/// detects end-of-turn *inside* the model. The batch path has to wait for our own
/// VAD to declare silence before it can even send the audio, and that hangover —
/// not the network — was the largest single delay between a speaker finishing a
/// question and an answer starting. Flux emits `EndOfTurn` on its own, and
/// `EagerEndOfTurn` earlier still so a response can be started speculatively and
/// withdrawn if the speaker turns out to be mid-thought (`TurnResumed`).
///
/// It also streams `Update` messages continuously, so the live caption no longer
/// depends on a per-segment budget of billed batch requests.
public actor DeepgramFluxEngine {

    // MARK: - Events

    public enum Event: Sendable, Equatable {
        /// Deepgram accepted the upgrade and the socket is live. This is the only
        /// trustworthy readiness signal: `URLSessionWebSocketTask.resume()`
        /// returns immediately whether or not the handshake will succeed, so a
        /// rejected request (bad parameter, bad key) looked identical to a
        /// working one until audio silently went nowhere.
        case connected
        /// The socket closed or failed. Callers must fall back to a batch engine.
        case disconnected(reason: String)
        /// The speaker started a new turn.
        case turnStarted
        /// Revised in-progress text for the live row.
        case draft(String)
        /// Flux believes the turn is over but will retract if speech resumes.
        /// Safe to start generating an answer; not safe to commit history.
        case eagerEnd(String)
        /// An `eagerEnd` was wrong — the speaker continued.
        case turnResumed
        /// The turn is finished. This is the text to commit.
        case turnEnded(text: String, confidence: Float)
    }

    // MARK: - Capture lanes

    /// Microphone and system audio are separate speakers on separate sockets, so
    /// each needs its own connection and its own turn state. This is also what
    /// lets the app keep attributing speakers itself rather than paying for
    /// diarization — Flux does not offer it.
    public static let microphone = DeepgramFluxEngine(lane: "microphone")
    public static let systemAudio = DeepgramFluxEngine(lane: "system-audio")

    private let lane: String
    private init(lane: String) { self.lane = lane }

    // MARK: - State

    public private(set) var isConnected = false

    /// The live socket, reachable without acquiring the actor.
    ///
    /// Audio ordering is the reason this exists. Sending used to be an
    /// actor-isolated method invoked as `Task { await engine.send(chunk) }` once
    /// per chunk — and unstructured tasks have **no ordering guarantee**, so
    /// consecutive 300ms frames could reach the socket out of order. A speech
    /// recognizer fed shuffled audio produces late, wrong, or no transcripts.
    ///
    /// `handleAudioChunk` already runs serially on the main queue, so a
    /// synchronous non-isolated send inherits that ordering for free.
    /// `URLSessionWebSocketTask` is itself thread-safe and enqueues in call order.
    private let socketBox = SocketBox()

    private var receiveTask: Task<Void, Never>?
    private var silencePumpTask: Task<Void, Never>?
    private var onEvent: (@Sendable (Event) -> Void)?

    /// Gap after which the pump injects silence to keep the stream continuous.
    /// Slightly longer than one capture chunk, so a normally-arriving chunk
    /// always wins and the pump only covers a genuine stall.
    private static let stallThreshold: TimeInterval = AppConfig.audioChunkDuration * 1.5

    /// Minimal lock-protected holder so the audio path never awaits the actor.
    /// Also tracks when audio last went out, which the silence pump needs.
    private final class SocketBox: @unchecked Sendable {
        private let lock = NSLock()
        private var socket: URLSessionWebSocketTask?
        private var lastRealSendAt = Date.distantPast
        private var lastAnySendAt = Date.distantPast

        func set(_ value: URLSessionWebSocketTask?) {
            lock.lock(); defer { lock.unlock() }
            socket = value
            lastRealSendAt = Date()
            lastAnySendAt = Date()
        }

        var current: URLSessionWebSocketTask? {
            lock.lock(); defer { lock.unlock() }
            return socket
        }

        /// Returns the socket only if nothing has been sent for `interval`,
        /// and stamps the send in the same critical section so the pump and a
        /// real chunk cannot both decide to write.
        func claimSilenceFrameIfStalled(
            for interval: TimeInterval,
            cadence: TimeInterval
        ) -> URLSessionWebSocketTask? {
            lock.lock(); defer { lock.unlock() }
            let now = Date()
            guard let socket,
                  now.timeIntervalSince(lastRealSendAt) >= interval,
                  now.timeIntervalSince(lastAnySendAt) >= cadence else { return nil }
            lastAnySendAt = now
            return socket
        }

        func markRealSent() {
            lock.lock(); defer { lock.unlock() }
            lastRealSendAt = Date()
            lastAnySendAt = Date()
        }
    }

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        config.tlsMinimumSupportedProtocolVersion = .TLSv13
        return URLSession(configuration: config)
    }()

    public func setOnEvent(_ handler: (@Sendable (Event) -> Void)?) {
        onEvent = handler
    }

    // MARK: - Connection

    /// Open a streaming connection through the authenticated server relay.
    /// The provider credential is never delivered to the desktop client.
    public func connect(accessToken: String, languageHint: String) throws {
        disconnect()

        guard let url = Self.relayURL(lane: lane, languageHint: languageHint) else {
            throw AppError.transcriptionFailed(reason: "Could not build Deepgram Flux URL")
        }

        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(SupabaseService.getAnonKey(), forHTTPHeaderField: "apikey")

        let task = session.webSocketTask(with: request)
        socketBox.set(task)
        // Not "connected" yet — only the `Connected` frame proves that.
        isConnected = true
        task.resume()
        listen(on: task)
        startSilencePump()

        AppLogger.stt.info("🔌 Flux connected (\(self.lane, privacy: .public), \(languageHint, privacy: .public))")
    }

    /// Only non-secret routing metadata belongs in the client URL. The model,
    /// thresholds, provider host, and provider key are fixed by the relay.
    nonisolated static func relayURL(lane: String, languageHint: String) -> URL? {
        var components = URLComponents(url: SupabaseService.fluxRelayURL, resolvingAgainstBaseURL: false)
        components?.scheme = "wss"
        components?.queryItems = [
            URLQueryItem(name: "lane", value: lane == "system-audio" ? lane : "microphone"),
            URLQueryItem(name: "language", value: TranscriptLanguagePolicy.normalize(languageHint)),
        ]
        return components?.url
    }

    /// Flux ships an English model and a multilingual one; everything else the
    /// app supports has to ride on the multilingual variant.
    nonisolated static func model(for languageHint: String) -> String {
        TranscriptLanguagePolicy.normalize(languageHint) == "en"
            ? "flux-general-en"
            : "flux-general-multi"
    }

    /// Query parameters for the listen socket.
    ///
    /// `language_hint` is **only valid on `flux-general-multi`**. Sending it with
    /// the English model is rejected outright:
    ///
    ///     HTTP 400 — `language_hint` is only supported on the flux-general-multi model.
    ///
    /// The socket then never opens, which is why Flux transcribed nothing at all
    /// for an English meeting. It is not a soft failure the server ignores.
    nonisolated static func queryItems(languageHint: String) -> [URLQueryItem] {
        let model = model(for: languageHint)
        var items = [
            URLQueryItem(name: "model", value: model),
            // The app's pipeline is already 16kHz mono float32; Flux takes the
            // int16 form of exactly that, so no resampling is needed anywhere.
            URLQueryItem(name: "encoding", value: "linear16"),
            URLQueryItem(name: "sample_rate", value: String(Int(AppConfig.audioSampleRate))),
            // Flux's default forced timeout is 5s, which is too slow for live
            // coaching. Keep the normal confidence threshold, enable the early
            // reversible signal, and put a hard 1.8s ceiling on silence.
            URLQueryItem(name: "eot_threshold", value: "0.7"),
            URLQueryItem(name: "eager_eot_threshold", value: "0.5"),
            URLQueryItem(name: "eot_timeout_ms", value: "1800"),
        ]
        if model == "flux-general-multi" {
            items.append(URLQueryItem(name: "language_hint", value: TranscriptLanguagePolicy.normalize(languageHint)))
        }
        return items
    }

    public func disconnect() {
        receiveTask?.cancel()
        receiveTask = nil
        silencePumpTask?.cancel()
        silencePumpTask = nil
        socketBox.current?.cancel(with: .goingAway, reason: nil)
        socketBox.set(nil)
        isConnected = false
    }

    // MARK: - Audio

    /// Deepgram recommends 80ms linear16 frames for Flux. Capture remains at
    /// 300ms for the rest of the app, so each capture block is sliced here
    /// without changing VAD, batch-STT, or speaker-attribution timing.
    nonisolated static var recommendedFrameSampleCount: Int {
        Int(AppConfig.audioSampleRate * 0.08)
    }

    /// Stream one chunk of 16kHz mono float samples.
    ///
    /// Unlike the batch path this is fire-and-forget and carries only the newest
    /// slice — the socket holds the conversation state, so nothing is ever
    /// re-uploaded and the cost does not grow with utterance length.
    public nonisolated func send(_ samples: [Float]) {
        guard let socket = socketBox.current, !samples.isEmpty else { return }

        var pcm = [Int16](repeating: 0, count: samples.count)
        for index in samples.indices {
            let clamped = max(-1.0, min(1.0, samples[index]))
            pcm[index] = Int16(clamped * Float(Int16.max)).littleEndian
        }
        socketBox.markRealSent()
        let samplesPerFrame = Self.recommendedFrameSampleCount
        for start in stride(from: 0, to: pcm.count, by: samplesPerFrame) {
            let end = min(pcm.count, start + samplesPerFrame)
            let data = pcm[start..<end].withUnsafeBytes { Data($0) }
            socket.send(.data(data)) { error in
                guard let error else { return }
                AppLogger.stt.warning("Flux send failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: - Silence pump

    /// Keeps the audio stream unbroken while the app has nothing to send.
    ///
    /// Flux decides a turn has ended by *hearing silence*. If the stream simply
    /// stops, it does not time the turn out — it waits indefinitely. Measured
    /// against the live API: stop sending at the end of a sentence and no
    /// `EndOfTurn` arrives at all, even after 12 seconds; stream silence instead
    /// and it lands in about a second. A transcript that never finalises is the
    /// "sometimes the speaker's line never appears" symptom.
    ///
    /// The app stalls its own stream routinely and correctly: microphone chunks
    /// are dropped while the other person is talking (bleed suppression), and
    /// ScreenCaptureKit delivers nothing when the captured app is silent. Filling
    /// those gaps with real silence is also semantically right — "this speaker is
    /// not talking" is exactly what the model needs to know.
    private func startSilencePump() {
        silencePumpTask = Task { [weak self] in
            guard let self else { return }
            let tick = UInt64(Self.silenceFrameDuration / 2 * 1_000_000_000)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: tick)
                guard !Task.isCancelled else { return }
                self.pumpSilenceIfStalled()
            }
        }
    }

    /// Emits one chunk of silence if nothing has been sent recently. Claiming the
    /// socket and stamping the send happen together, so a real chunk arriving at
    /// the same moment cannot be duplicated or interleaved out of order.
    nonisolated func pumpSilenceIfStalled() {
        guard let socket = socketBox.claimSilenceFrameIfStalled(
            for: Self.stallThreshold,
            cadence: Self.silenceFrameDuration
        ) else { return }
        let frameCount = Self.recommendedFrameSampleCount
        socket.send(.data(Data(count: frameCount * MemoryLayout<Int16>.size))) { error in
            guard let error else { return }
            AppLogger.stt.warning("Flux silence pump failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    nonisolated static let silenceFrameDuration: TimeInterval = 0.08

    // MARK: - Receive loop

    private func listen(on task: URLSessionWebSocketTask) {
        receiveTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    guard let self else { return }
                    await self.handle(message)
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    await self.handleDisconnect(error)
                    return
                }
            }
        }
    }

    private func handleDisconnect(_ error: Error) {
        guard isConnected else { return }
        isConnected = false
        AppLogger.stt.warning("🔌 Flux disconnected (\(self.lane, privacy: .public)): \(error.localizedDescription, privacy: .public)")
        // Tell the caller, or a dead socket keeps swallowing audio while the
        // batch fallback stays disabled — silence with no error anywhere.
        onEvent?(.disconnected(reason: error.localizedDescription))
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        let data: Data
        switch message {
        case .data(let payload): data = payload
        case .string(let text): data = Data(text.utf8)
        @unknown default: return
        }

        guard let event = Self.parse(data) else { return }
        onEvent?(event)
    }

    // MARK: - Parsing

    /// Maps a Flux socket frame to an `Event`, or `nil` for frames that carry no
    /// transcript meaning (`Connected`, keepalives, unknown future types).
    nonisolated static func parse(_ data: Data) -> Event? {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let type = json["type"] as? String
        else { return nil }

        // Every transcript frame arrives as `type: "TurnInfo"` with the actual
        // turn event in a separate `event` field. Switching on `type` — which is
        // what the names in Deepgram's docs read like — silently discarded 100%
        // of frames, so the socket connected, streamed, and produced nothing.
        // Other `type` values (`Connected`, errors, keepalives) carry no
        // transcript and are ignored here.
        if type == "Connected" { return .connected }
        guard type == "TurnInfo", let event = json["event"] as? String else { return nil }

        switch event {
        case "StartOfTurn":
            return .turnStarted
        case "TurnResumed":
            return .turnResumed
        case "Update":
            let text = transcript(from: json)
            return text.isEmpty ? nil : .draft(text)
        case "EagerEndOfTurn":
            let text = transcript(from: json)
            return text.isEmpty ? nil : .eagerEnd(text)
        case "EndOfTurn":
            let text = transcript(from: json)
            guard !text.isEmpty else { return nil }
            return .turnEnded(text: text, confidence: confidence(from: json))
        default:
            return nil
        }
    }

    /// Flux puts the turn's text on the frame itself, with the word list as the
    /// fallback for frames that omit the flattened string.
    nonisolated private static func transcript(from json: [String: Any]) -> String {
        if let transcript = json["transcript"] as? String, !transcript.isEmpty {
            return transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let words = json["words"] as? [[String: Any]] else { return "" }
        return words
            .compactMap { $0["word"] as? String }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Transcription confidence — how sure the model is of the *words*.
    ///
    /// Explicitly **not** `end_of_turn_confidence`, which answers a different
    /// question: how sure Flux is that the speaker has finished. Feeding that in
    /// as word confidence was actively harmful, because downstream speaker
    /// attribution treats low confidence as evidence of microphone bleed — so a
    /// turn that merely ended ambiguously got relabelled as the other person.
    nonisolated private static func confidence(from json: [String: Any]) -> Float {
        if let words = json["words"] as? [[String: Any]], !words.isEmpty {
            let values = words.compactMap { $0["confidence"] as? Double }
            if !values.isEmpty {
                return Float(values.reduce(0, +) / Double(values.count))
            }
        }
        if let value = json["confidence"] as? Double { return Float(value) }
        // Flux does not always attach per-word confidence. Default high rather
        // than low: an unknown confidence is not evidence of bleed.
        return 0.95
    }
}
