import Foundation

// MARK: - StreamingLaneEngine

/// One streaming lane: live transcription over Deepgram Flux, Nova-3 or Soniox
/// through Meeting Flow's authenticated, metered relay. The desktop never
/// receives or contacts the provider with a key.
///
/// Every kind streams interim transcript updates while the speaker is talking
/// and provider turn events when speech ends. Flux has eager/retracted turn
/// events; Nova-3 uses revisable interim results plus final/speech-final results;
/// the relay translates Soniox into Flux frames.
/// This keeps live captions independent of the slower per-segment batch path.
public actor StreamingLaneEngine {

    /// All kinds share the authenticated relay and ordered PCM transport, but
    /// their provider message formats and turn semantics differ.
    public enum StreamKind: Sendable, Equatable {
        case flux
        case nova3
        /// Soniox stt-rt-v6. The relay translates its tokens into Flux
        /// `TurnInfo` frames, so the lane is parsed exactly like Flux.
        case soniox
        /// AssemblyAI Universal-3.6 Pro Realtime, translated by the relay into
        /// Flux `TurnInfo` frames like Soniox.
        case assemblyAI
        /// AssemblyAI Universal-Streaming English: English only, a third of the
        /// Pro model's price, no vocabulary hints.
        case assemblyAIEnglish

        var logName: String {
            switch self {
            case .flux: return "Flux"
            case .nova3: return "Nova-3"
            case .soniox: return "Soniox"
            case .assemblyAI: return "AssemblyAI"
            case .assemblyAIEnglish: return "AssemblyAI English"
            }
        }
    }

    // MARK: - Events

    public enum Event: Sendable, Equatable {
        public enum ConnectionReadiness: Sendable, Equatable {
            /// The Meeting Flow relay accepted the client and has a bounded
            /// first-audio queue. This is the latency-critical ready state.
            case relay
            /// Upstream Deepgram admission completed. Kept for telemetry and
            /// compatibility with relays that predate the relay-ready frame.
            case provider
        }

        /// The authenticated relay accepted the client and can buffer audio.
        /// The relay emits this before the outbound Deepgram socket is ready so
        /// the first word is not lost during provider admission. A provider
        /// failure still arrives as `disconnected`, and the relay drains its
        /// bounded queue only after the upstream socket opens.
        case connected(ConnectionReadiness)
        /// The socket closed or failed. Callers must fall back to a batch engine.
        case disconnected(reason: String)
        /// The speaker started a new turn.
        case turnStarted
        /// Revised in-progress text for the live row. `audioWindow` is where its
        /// words lie on the stream's audio clock when the provider times draft
        /// words (Flux does; the relayed providers do not).
        case draft(String, audioWindow: ClosedRange<Double>? = nil)
        /// Flux believes the turn is over but will retract if speech resumes.
        /// Safe to start generating an answer; not safe to commit history.
        case eagerEnd(String)
        /// An `eagerEnd` was wrong — the speaker continued.
        case turnResumed
        /// The turn is finished. This is the text to commit. `audioWindow` is
        /// where its first and last words lie on the stream's audio clock, in
        /// seconds; Nova words and the Soniox relay report it. Flux's `audio_window_*`
        /// include the silence, so consecutive Flux turns always abut.
        case turnEnded(text: String, confidence: Float, speakerID: String? = nil,
                       audioWindow: ClosedRange<Double>? = nil)
    }

    // MARK: - Capture lanes

    /// Capture lanes use independent sockets and turn state. Soniox optionally
    /// separates voices within each lane; provider IDs are scoped to that stream,
    /// never treated as a person's verified identity.
    public static let microphone = StreamingLaneEngine(lane: "microphone")
    public static let systemAudio = StreamingLaneEngine(lane: "system-audio")
    public static let novaMicrophone = StreamingLaneEngine(lane: "microphone", kind: .nova3)
    public static let novaSystemAudio = StreamingLaneEngine(lane: "system-audio", kind: .nova3)
    public static let sonioxMicrophone = StreamingLaneEngine(lane: "microphone", kind: .soniox)
    public static let sonioxSystemAudio = StreamingLaneEngine(lane: "system-audio", kind: .soniox)
    public static let assemblyAIMicrophone = StreamingLaneEngine(lane: "microphone", kind: .assemblyAI)
    public static let assemblyAISystemAudio = StreamingLaneEngine(lane: "system-audio", kind: .assemblyAI)
    public static let assemblyAIEnglishMicrophone = StreamingLaneEngine(lane: "microphone", kind: .assemblyAIEnglish)
    public static let assemblyAIEnglishSystemAudio = StreamingLaneEngine(lane: "system-audio", kind: .assemblyAIEnglish)

    private let lane: String
    private let kind: StreamKind
    private init(lane: String, kind: StreamKind = .flux) {
        self.lane = lane
        self.kind = kind
    }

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
    private var novaFinalSegments: [String] = []
    /// Stream time of the open turn's first and last stable word.
    private var novaSpeechWindow: ClosedRange<Double>?

    /// True while this lane is deliberately closed to stop the meter during
    /// silence. Distinct from "disconnected", which means something failed.
    public private(set) var isSuspended = false

    /// Credentials captured at connect so a resume can reopen without another
    /// round trip through the caller.
    private var lastLanguageHint = "en"
    /// Whether this Soniox lane asks for speaker labels; kept for resumes.
    private var lastDiarization: Bool?

    /// Audio captured while suspended, replayed on resume so the first syllable
    /// of the utterance that woke the lane is not lost.
    private let preRoll = RecentSampleBuffer(
        capacity: Int(AppConfig.audioSampleRate * AppConfig.fluxResumePreRollSeconds)
    )

    /// Gap after which the pump injects silence to keep the stream continuous.
    /// Slightly longer than one capture chunk, so a normally-arriving chunk
    /// always wins and the pump only covers a genuine stall.
    private static let stallThreshold: TimeInterval = AppConfig.audioChunkDuration * 1.5
    /// WebSocket receives are not governed by URLSession's request timeout. A
    /// watchdog turns a half-open relay connection into the normal reconnect
    /// path instead of leaving a silent lane metered indefinitely.
    private static let receiveIdleTimeout: TimeInterval = 30

    /// Minimal lock-protected holder so the audio path never awaits the actor.
    /// Also tracks when audio last went out, which the silence pump needs.
    private final class SocketBox: @unchecked Sendable {
        private let lock = NSLock()
        /// Everything that reached a live socket, for gap recovery.
        let sent = StreamingGapRecorder()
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

        /// Audio held while a resume waits for the relay to accept the socket.
        /// Nil when no resume is in flight.
        private var backlog: [Float]?
        /// Relay admission has been measured at 20s; past this a resume is
        /// stale anyway, and the relay would reject a larger burst.
        private static let backlogCapacity = Int(AppConfig.audioSampleRate * 30)

        /// Sends on the live socket, or holds the samples while there is none.
        /// One lock covers both, so a chunk can never overtake the backlog an
        /// `attach` is flushing.
        func sendOrHold(_ samples: [Float], ring: RecentSampleBuffer) {
            lock.lock(); defer { lock.unlock() }
            guard let socket else {
                if backlog != nil {
                    backlog!.append(contentsOf: samples)
                    let overflow = backlog!.count - Self.backlogCapacity
                    if overflow > 0 { backlog!.removeFirst(overflow) }
                } else {
                    ring.append(samples)
                }
                return
            }
            lastRealSendAt = Date()
            lastAnySendAt = Date()
            StreamingLaneEngine.enqueue(samples, on: socket)
            sent.record(samples)
        }

        /// Start holding everything until `attach`, beginning with the ring.
        func beginHandshake(draining ring: RecentSampleBuffer) {
            lock.lock(); defer { lock.unlock() }
            backlog = RecentSampleBuffer.resumeAudio(ring.drain())
        }

        /// Make `task` the live socket and flush the backlog onto it first.
        /// Returns how many samples were flushed.
        func attach(_ task: URLSessionWebSocketTask) -> Int {
            lock.lock(); defer { lock.unlock() }
            let pending = backlog ?? []
            backlog = nil
            socket = task
            lastRealSendAt = Date()
            lastAnySendAt = Date()
            if !pending.isEmpty {
                StreamingLaneEngine.enqueue(pending, on: task)
                sent.record(pending)
            }
            return pending.count
        }

        func endHandshake() {
            lock.lock(); defer { lock.unlock() }
            backlog = nil
        }
    }

    /// Bumped by every connect, disconnect and suspend, so a resume that was
    /// waiting on the relay can tell its lane was closed under it.
    private var connectionGeneration = 0

    /// A fixed-duration ring of the most recent audio, kept while the lane is
    /// suspended.
    ///
    /// Reconnecting takes a socket handshake plus a database lease — a few
    /// hundred milliseconds during which the speaker has already started
    /// talking. Without this, every resume would clip the first word, which is
    /// the one that usually carries the question.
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
    ///
    /// `diarizeSpeakers` is the caller's call for a Soniox lane; nil means the
    /// default, `Self.diarizesByDefault(lane:)`.
    public func connect(accessToken: String, languageHint: String, diarizeSpeakers: Bool? = nil) throws {
        // Audio sent while the lane was being set up waited in the ring. It is
        // the start of the meeting's first sentence, so it opens the stream.
        let held = RecentSampleBuffer.resumeAudio(preRoll.drain())
        disconnect()
        connectionGeneration += 1
        lastLanguageHint = languageHint
        lastDiarization = diarizeSpeakers
        isSuspended = false
        socketBox.sent.clear()
        #if DEBUG
        debugIgnoringReplies = false
        #endif

        guard let url = Self.relayURL(kind: kind, lane: lane, languageHint: languageHint, diarizeSpeakers: diarizeSpeakers) else {
            throw AppError.transcriptionFailed(reason: "Could not build Deepgram streaming URL")
        }

        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setDeviceIdentity()
        request.setValue(SupabaseService.getAnonKey(), forHTTPHeaderField: "apikey")

        let task = session.webSocketTask(with: request)
        socketBox.set(task)
        // The relay holds audio until the provider opens (up to 512 KB, about
        // 16s), so the lane takes speech from the first chunk, not from its
        // `Connected` frame. If it never goes live, the lane's uncommitted
        // speech is recovered on the batch engine.
        socketBox.sendOrHold(held, ring: preRoll)
        // Not "connected" yet — only the `Connected` frame proves that.
        isConnected = true
        #if DEBUG
        if Self.debugConnectStall > 0 {
            let stall = Self.debugConnectStall
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(stall))
                await self?.listen(on: task)
            }
        } else {
            listen(on: task)
        }
        #else
        listen(on: task)
        #endif
        task.resume()
        startSilencePump()

        AppLogger.stt.info("🔌 \(self.kind.logName, privacy: .public) connected (\(self.lane, privacy: .public), \(languageHint, privacy: .public)), opening with \(held.count, privacy: .public) held samples")
    }

    /// Only non-secret routing metadata belongs in the client URL. The model,
    /// thresholds, provider host, and provider key are fixed by the relay.
    /// System audio carries the other people; the microphone is the user.
    nonisolated static func diarizesByDefault(lane: String) -> Bool {
        lane == "system-audio"
    }

    nonisolated static func relayURL(lane: String, languageHint: String) -> URL? {
        relayURL(kind: .flux, lane: lane, languageHint: languageHint)
    }

    nonisolated static func relayURL(
        kind: StreamKind,
        lane: String,
        languageHint: String,
        keyterms: [String] = STTVocabulary.current,
        diarizeSpeakers: Bool? = nil
    ) -> URL? {
        var components = URLComponents(url: SupabaseService.fluxRelayURL, resolvingAgainstBaseURL: false)
        components?.scheme = "wss"
        components?.queryItems = [
            URLQueryItem(name: "lane", value: lane == "system-audio" ? lane : "microphone"),
            URLQueryItem(name: "language", value: TranscriptLanguagePolicy.normalize(languageHint)),
        ]
        switch kind {
        case .flux: break
        case .nova3: components?.queryItems?.append(URLQueryItem(name: "engine", value: "nova3"))
        case .soniox:
            components?.queryItems?.append(URLQueryItem(name: "engine", value: "soniox"))
            // Speaker labels only matter for other people. Diarization also
            // costs endpointed accuracy (Soniox docs), so the user's own
            // microphone lane skips it unless it is the only lane.
            if diarizeSpeakers ?? Self.diarizesByDefault(lane: lane) {
                components?.queryItems?.append(URLQueryItem(name: "diarization", value: "1"))
            }
        case .assemblyAI: components?.queryItems?.append(URLQueryItem(name: "engine", value: "assemblyai"))
        case .assemblyAIEnglish: components?.queryItems?.append(URLQueryItem(name: "engine", value: "assemblyai-english"))
        }
        // Vocabulary hints (STTVocabulary), Soniox and AssemblyAI Pro lanes
        // only: Deepgram bills them as a paid add-on, so its lanes use the free
        // on-device correction instead. The relay re-validates them and keeps
        // the same cap.
        if kind == .soniox || kind == .assemblyAI {
            components?.queryItems?.append(contentsOf: keyterms.prefix(STTVocabulary.maxProviderTerms)
                .map { URLQueryItem(name: "keyterm", value: $0) })
        }
        // Same region as the database: the relay authenticates and opens a
        // usage lease before accepting the socket, and from the nearest region
        // (Mumbai) those two calls crossed to Singapore on every connect and
        // every idle-lane resume.
        components?.queryItems?.append(
            URLQueryItem(name: "forceFunctionRegion", value: SupabaseService.databaseRegion)
        )
        // Last, because touching `queryItems` re-encodes: URLComponents leaves
        // `+` as is, and the relay's URLSearchParams reads it as a space, so
        // "C++" would arrive as "C  ".
        let encodedQuery = components?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        components?.percentEncodedQuery = encodedQuery
        return components?.url
    }

    /// Nova's `multi` mode is the provider-supported streaming mode for
    /// code-switching. It prevents a meeting configured as English from
    /// producing a plausible-but-wrong English phonetic guess when someone
    /// begins speaking another language.
    ///
    /// It covers only ten languages, though. Bangla through `multi` came back
    /// as Spanish and French guesses, so a language outside it is pinned —
    /// Nova-3 transcribes it on its own. Mirrors the relay's
    /// `flux-relay/nova-language.ts`, which is what production streams use.
    nonisolated static let novaMultiLanguages: Set<String> = ["en", "es", "fr", "de", "hi", "ru", "pt", "ja", "it", "nl"]

    ///
    /// The user's own voice is in the language they picked, so the microphone
    /// lane is pinned to it even where `multi` covers it. Left on `multi`,
    /// Bangla-accented English came back in Bengali script in an English
    /// meeting. The speaker lane keeps `multi`, since the other side may
    /// switch languages mid-sentence.
    nonisolated static func streamingLanguage(
        for kind: StreamKind,
        languageHint: String,
        isMicrophone: Bool = false
    ) -> String {
        let language = TranscriptLanguagePolicy.normalize(languageHint)
        guard kind == .nova3 else { return language }
        guard SupportedLanguage.all.contains(where: { $0.code == language }) else { return "multi" }
        return isMicrophone || !novaMultiLanguages.contains(language) ? language : "multi"
    }

    nonisolated static func novaEngine(for source: AudioSource) -> StreamingLaneEngine {
        source == .microphone ? .novaMicrophone : .novaSystemAudio
    }

    nonisolated static func engine(for kind: StreamKind, source: AudioSource) -> StreamingLaneEngine {
        switch kind {
        case .nova3: return novaEngine(for: source)
        case .soniox: return source == .microphone ? .sonioxMicrophone : .sonioxSystemAudio
        case .assemblyAI: return source == .microphone ? .assemblyAIMicrophone : .assemblyAISystemAudio
        case .assemblyAIEnglish: return source == .microphone ? .assemblyAIEnglishMicrophone : .assemblyAIEnglishSystemAudio
        case .flux: return source == .microphone ? .microphone : .systemAudio
        }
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
        queryItems(kind: .flux, languageHint: languageHint)
    }

    nonisolated static func queryItems(kind: StreamKind, languageHint: String) -> [URLQueryItem] {
        if kind == .nova3 {
            return [
                URLQueryItem(name: "model", value: "nova-3"),
                URLQueryItem(name: "encoding", value: "linear16"),
                URLQueryItem(name: "sample_rate", value: String(Int(AppConfig.audioSampleRate))),
                URLQueryItem(name: "language", value: streamingLanguage(for: kind, languageHint: languageHint)),
                URLQueryItem(name: "interim_results", value: "true"),
                URLQueryItem(name: "endpointing", value: "500"),
                URLQueryItem(name: "utterance_end_ms", value: "1000"),
                URLQueryItem(name: "punctuate", value: "true"),
                URLQueryItem(name: "smart_format", value: "true"),
                URLQueryItem(name: "vad_events", value: "true"),
            ]
        }

        let normalizedLanguage = TranscriptLanguagePolicy.fluxLanguageHint(languageHint)
        let model = normalizedLanguage == WhisperModelResolver.automaticLanguageCode
            ? "flux-general-multi"
            : model(for: languageHint)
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
        if model == "flux-general-multi", normalizedLanguage != WhisperModelResolver.automaticLanguageCode {
            items.append(URLQueryItem(name: "language_hint", value: normalizedLanguage))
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
        socketBox.endHandshake()
        connectionGeneration += 1
        isConnected = false
        isSuspended = false
        preRoll.clear()
        novaFinalSegments.removeAll()
        novaSpeechWindow = nil
        socketBox.sent.clear()
    }

    // MARK: - Idle suspension

    /// Close this lane's socket because nobody is speaking into it.
    ///
    /// Deepgram meters connected stream-time, so an open socket over a silent
    /// lane is pure cost. Closing it ends the relay's lease, which bills the
    /// elapsed seconds from server time and stops there.
    ///
    /// This is not a disconnect: no `.disconnected` event is emitted, because
    /// the caller must not treat it as a failure and fall back to the batch
    /// engine. Audio keeps arriving and keeps filling the pre-roll ring.
    public func suspend() {
        guard !isSuspended else { return }
        receiveTask?.cancel()
        receiveTask = nil
        silencePumpTask?.cancel()
        silencePumpTask = nil
        socketBox.current?.cancel(with: .normalClosure, reason: nil)
        socketBox.set(nil)
        // A suspended lane was idle; a resume starts a new account of what
        // the provider has and has not transcribed.
        socketBox.sent.clear()
        connectionGeneration += 1
        isConnected = false
        isSuspended = true
        AppLogger.stt.info("💤 Flux lane suspended — \(self.lane, privacy: .public) idle, meter stopped")
    }

    /// Reopen a suspended lane and replay everything said since it woke.
    ///
    /// Returns only once the relay has accepted the socket. Its admission
    /// (auth, free-tier check, lease) usually takes about a second but has been
    /// measured at 5-20s when the database stalls. The old resume handed the
    /// socket over immediately, so:
    /// - the lane counted as open while the relay was still admitting, and the
    ///   idle audit closed it again before any word came back — the sentence
    ///   that woke it was never transcribed;
    /// - a refused upgrade (409 while an earlier lease was still active) only
    ///   surfaced later as "bad response from the server" on the socket, which
    ///   dropped the whole meeting to batch. The retry below never saw it.
    /// Audio is held in a backlog meanwhile and flushed ahead of newer chunks.
    public func resume(accessToken: String) async throws {
        guard isSuspended else { return }
        let generation = connectionGeneration
        let startedAt = Date()
        socketBox.beginHandshake(draining: preRoll)

        var attempt = 0
        while true {
            attempt += 1
            guard let url = Self.relayURL(kind: kind, lane: lane, languageHint: lastLanguageHint, diarizeSpeakers: lastDiarization) else {
                socketBox.endHandshake()
                throw AppError.transcriptionFailed(reason: "Could not build Deepgram streaming URL")
            }
            var request = URLRequest(url: url)
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            request.setDeviceIdentity()
            request.setValue(SupabaseService.getAnonKey(), forHTTPHeaderField: "apikey")
            #if DEBUG
            if Self.debugRefuseResumes > 0 {
                Self.debugRefuseResumes -= 1
                request.setValue(nil, forHTTPHeaderField: "Authorization")
            }
            #endif

            let task = session.webSocketTask(with: request)
            task.resume()
            do {
                let first = try await Self.firstMessage(on: task, timeout: Self.resumeHandshakeTimeout)
                #if DEBUG
                // After the request reached the relay, so its audio budget
                // runs from arrival exactly as in a real slow admission.
                if attempt == 1, Self.debugResumeStall > 0 {
                    try? await Task.sleep(for: .seconds(Self.debugResumeStall))
                }
                #endif
                guard generation == connectionGeneration else {
                    // Disconnected or suspended while waiting: this socket is
                    // not wanted, and the backlog belongs to nobody.
                    task.cancel(with: .normalClosure, reason: nil)
                    throw CancellationError()
                }
                isSuspended = false
                isConnected = true
                let flushed = socketBox.attach(task)
                handle(first)
                listen(on: task)
                startSilencePump()
                let waitedMs = Int(Date().timeIntervalSince(startedAt) * 1000)
                AppLogger.stt.info(
                    "⚡ Flux lane resumed — \(self.lane, privacy: .public), relay accepted in \(waitedMs, privacy: .public)ms (attempt \(attempt, privacy: .public)), replayed \(flushed, privacy: .public) samples"
                )
                return
            } catch {
                task.cancel(with: .goingAway, reason: nil)
                guard generation == connectionGeneration, !(error is CancellationError),
                      attempt < AppConfig.fluxResumeMaxAttempts else {
                    if generation == connectionGeneration { socketBox.endHandshake() }
                    throw error
                }
                AppLogger.stt.warning(
                    "⚡ Flux lane resume attempt \(attempt, privacy: .public) refused (\(self.lane, privacy: .public)): \(error.localizedDescription, privacy: .public) — retrying"
                )
                // A refusal is usually the relay's one-stream guard: the lease
                // of the socket just closed is not finalized yet. Back off long
                // enough for it to settle; audio keeps accumulating meanwhile.
                try? await Task.sleep(for: .seconds(AppConfig.fluxResumeRetryDelaySeconds * Double(attempt)))
            }
        }
    }

    /// The relay sends `Connected` the moment it upgrades, so the first frame
    /// is the proof of admission; a refused upgrade throws here instead.
    nonisolated static let resumeHandshakeTimeout: TimeInterval = 25

    private static func firstMessage(
        on task: URLSessionWebSocketTask,
        timeout: TimeInterval
    ) async throws -> URLSessionWebSocketTask.Message {
        let watchdog = Task {
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled else { return }
            task.cancel(with: .goingAway, reason: Data("Relay handshake timed out".utf8))
        }
        defer { watchdog.cancel() }
        return try await task.receive()
    }

    #if DEBUG
    /// `meetingflow://debug/relay-stall?ms=N&refuse=K`: the next resumes wait
    /// N ms before opening (a slow relay admission) and the next K upgrades are
    /// refused (sent without a token, so the relay answers 401 before any lease).
    nonisolated(unsafe) static var debugResumeStall: TimeInterval = 0
    nonisolated(unsafe) static var debugRefuseResumes = 0
    /// `connect=N`: a meeting's first sockets answer N ms late, as they do while
    /// the relay's database stalls. Audio still reaches the relay, which holds it.
    nonisolated(unsafe) static var debugConnectStall: TimeInterval = 0
    /// `final=N`: every microphone final takes N ms longer, as a large Whisper
    /// model does on a slow Mac.
    nonisolated(unsafe) static var debugMicFinalDelay: TimeInterval = 0

    /// `meetingflow://debug/lane-fault`: kill this lane's socket now (`drop`),
    /// or keep it open but stop reading what the relay sends (`stall`), which
    /// is how a half-open socket looks.
    private var debugIgnoringReplies = false

    func debugFault(stall: Bool) {
        if stall {
            debugIgnoringReplies = true
            AppLogger.stt.notice("🧪 lane-fault stall \(self.lane, privacy: .public)")
        } else {
            AppLogger.stt.notice("🧪 lane-fault drop \(self.lane, privacy: .public)")
            socketBox.current?.cancel(with: .goingAway, reason: Data("Debug lane fault".utf8))
        }
    }
    #endif

    // MARK: - Gap recovery

    /// Speech this lane sent that the provider never committed, trimmed to the
    /// speech; empty when there is none. Read it when the lane is lost, before
    /// `disconnect()` discards it.
    public nonisolated func takeUncommittedSpeech() -> [Float] {
        socketBox.sent.takeUncommittedSpeech()
    }

    /// Everything sent to a lane that never went live. With no reply the
    /// ledger saw no open turn and returned nothing, which dropped the
    /// meeting's first question whenever the relay was slow to admit.
    public nonisolated func takeUnheardSpeech() -> [Float] {
        socketBox.sent.markStalled()
        return socketBox.sent.takeUncommittedSpeech()
    }

    // MARK: - Audio

    /// Deepgram recommends 80ms linear16 frames for Flux. Capture remains at
    /// 300ms for the rest of the app, so each capture block is sliced here
    /// without changing VAD, batch-STT, or speaker-attribution timing.
    nonisolated static let recommendedFrameSampleCount = Int(AppConfig.audioSampleRate * 0.08)
    /// Immutable PCM silence shared by the nonisolated pump. Reusing it avoids
    /// allocating a fresh 2.5 KB buffer for every idle-lane heartbeat.
    nonisolated static let silenceFrameData = Data(
        count: recommendedFrameSampleCount * MemoryLayout<Int16>.size
    )

    /// Stream one chunk of 16kHz mono float samples.
    ///
    /// Unlike the batch path this is fire-and-forget and carries only the newest
    /// slice — the socket holds the conversation state, so nothing is ever
    /// re-uploaded and the cost does not grow with utterance length.
    public nonisolated func send(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        // Suspended: hold the newest audio in the bounded ring so the resume
        // can replay it — a lane quiet for an hour costs the same memory as one
        // quiet for a second. Resuming: hold all of it until the relay accepts.
        socketBox.sendOrHold(samples, ring: preRoll)
    }

    nonisolated static func enqueue(_ samples: [Float], on socket: URLSessionWebSocketTask) {
        var pcm = [Int16](repeating: 0, count: samples.count)
        for index in samples.indices {
            let clamped = max(-1.0, min(1.0, samples[index]))
            pcm[index] = Int16(clamped * Float(Int16.max)).littleEndian
        }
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
                self.closeIfRepliesStalled()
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
        socket.send(.data(Self.silenceFrameData)) { error in
            guard let error else { return }
            AppLogger.stt.warning("Flux silence pump failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    nonisolated static let silenceFrameDuration: TimeInterval = 0.08

    /// An open socket that takes speech and answers nothing is dead. Closing it
    /// sends the lane down the normal disconnect path — the caller recovers the
    /// open turn and falls back — instead of waiting out the 30s watchdog with
    /// the question unheard.
    nonisolated func closeIfRepliesStalled() {
        let silentFor = socketBox.sent.speechSecondsWithoutReply
        guard silentFor >= AppConfig.streamingReplyStallSpeechSeconds,
              let socket = socketBox.current else { return }
        // Reset first so a second tick cannot close it twice.
        socketBox.sent.markReply()
        socketBox.sent.markStalled()
        AppLogger.stt.error("⚡ \(self.lane, privacy: .public) lane sent \(Int(silentFor), privacy: .public)s of speech with no reply — closing")
        socket.cancel(with: .goingAway, reason: Data("No reply to speech".utf8))
    }

    // MARK: - Receive loop

    private func listen(on task: URLSessionWebSocketTask) {
        receiveTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let watchdog = Task {
                        try? await Task.sleep(for: .seconds(Self.receiveIdleTimeout))
                        guard !Task.isCancelled else { return }
                        task.cancel(
                            with: .goingAway,
                            reason: Data("Relay receive timed out".utf8)
                        )
                    }
                    defer { watchdog.cancel() }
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
        #if DEBUG
        if debugIgnoringReplies { return }
        #endif
        socketBox.sent.markReply()
        let data: Data
        switch message {
        case .data(let payload): data = payload
        case .string(let text): data = Data(text.utf8)
        @unknown default: return
        }
        #if DEBUG
        if lane == "microphone" { Self.logRawMicFrame(data) }
        #endif

        if kind == .nova3 {
            handleNova(data)
        } else if let event = Self.parse(data) {
            emit(event)
        }
    }

    #if DEBUG
    /// Every relay frame on the microphone lane: type, turn event, text, word times.
    private nonisolated static func logRawMicFrame(_ data: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let type = json["type"] as? String ?? "?"
        let event = json["event"] as? String ?? "-"
        let text = (json["transcript"] as? String) ?? novaTranscript(from: json)
        let words = (json["words"] as? [[String: Any]])?.count ?? -1
        let start = (json["speech_start"] as? NSNumber).map { String(format: "%.2f", $0.doubleValue) } ?? "-"
        let end = (json["speech_end"] as? NSNumber).map { String(format: "%.2f", $0.doubleValue) } ?? "-"
        AppLogger.stt.notice("🧪 micFrame type=\(type, privacy: .public) event=\(event, privacy: .public) turn=\(String(describing: json["turn_index"] ?? "-"), privacy: .public) words=\(words, privacy: .public) speech=\(start, privacy: .public)–\(end, privacy: .public) text=\"\(text, privacy: .public)\"")
    }
    #endif

    /// Nova's `is_final` frames are stable segments, while `speech_final`
    /// marks the end of the utterance. Keep the stable segments in the engine
    /// so a long sentence is committed as one turn instead of only its last
    /// 300ms result.
    private func handleNova(_ data: Data) {
        if let event = parseNovaStream(data) { emit(event) }
    }

    private func emit(_ event: Event) {
        switch event {
        // The provider has now transcribed everything sent before it.
        case .turnEnded: socketBox.sent.markCommitted()
        case .turnStarted, .draft, .eagerEnd, .turnResumed: socketBox.sent.markTurnOpen()
        case .connected, .disconnected: break
        }
        onEvent?(event)
    }

    /// Stateful parser used by the real socket and captured-frame regression tests.
    func parseNovaStream(_ data: Data) -> Event? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else { return nil }

        switch type {
        case "Connected":
            return .connected(json["source"] as? String == "relay" ? .relay : .provider)
        case "Metadata":
            return .connected(.provider)
        case "SpeechStarted":
            // A new speech onset can follow a short pause inside the same
            // utterance. Keep stable segments until `speech_final` or
            // `UtteranceEnd` proves that the turn is complete.
            return .turnStarted
        case "Results":
            let text = Self.novaTranscript(from: json)
            let isFinal = json["is_final"] as? Bool == true
            let speechFinal = json["speech_final"] as? Bool == true
            if isFinal && !text.isEmpty {
                novaFinalSegments.append(text)
                if let words = Self.novaSpeechWindow(from: json) {
                    novaSpeechWindow = (novaSpeechWindow?.lowerBound ?? words.lowerBound)...words.upperBound
                }
            }
            let assembled = (novaFinalSegments + (isFinal ? [] : [text])).joined(separator: " ")
            if speechFinal {
                novaFinalSegments.removeAll()
                defer { novaSpeechWindow = nil }
                return assembled.isEmpty ? nil : .turnEnded(text: assembled, confidence: Self.novaConfidence(from: json),
                                                            audioWindow: novaSpeechWindow)
            }
            return assembled.isEmpty ? nil : .draft(assembled)
        case "UtteranceEnd":
            // -1 denotes an already-finalized utterance. An older positive boundary
            // also cannot finalize stable words belonging to the next utterance.
            if let end = json["last_word_end"] as? Double,
               end < 0 || end < (novaSpeechWindow?.upperBound ?? 0) { return nil }
            let text = novaFinalSegments.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            novaFinalSegments.removeAll()
            defer { novaSpeechWindow = nil }
            return text.isEmpty ? nil : .turnEnded(text: text, confidence: 0.95, audioWindow: novaSpeechWindow)
        default:
            return nil
        }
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
        if type == "Connected" {
            return .connected(json["source"] as? String == "relay" ? .relay : .provider)
        }
        guard type == "TurnInfo", let event = json["event"] as? String else { return nil }

        switch event {
        case "StartOfTurn":
            return .turnStarted
        case "TurnResumed":
            return .turnResumed
        case "Update":
            let text = transcript(from: json)
            return text.isEmpty ? nil : .draft(text, audioWindow: audioWindow(from: json))
        case "EagerEndOfTurn":
            let text = transcript(from: json)
            return text.isEmpty ? nil : .eagerEnd(text)
        case "EndOfTurn":
            let text = transcript(from: json)
            guard !text.isEmpty else { return nil }
            return .turnEnded(text: text, confidence: confidence(from: json), speakerID: json["speaker_id"] as? String,
                              audioWindow: audioWindow(from: json))
        default:
            return nil
        }
    }

    /// The relay's translators send `speech_start`/`speech_end`; Flux itself
    /// times every word. Without either the pause before the next turn is
    /// unknown, and a question split at a thinking pause was never rejoined.
    private static func audioWindow(from json: [String: Any]) -> ClosedRange<Double>? {
        if let start = (json["speech_start"] as? NSNumber)?.doubleValue,
           let end = (json["speech_end"] as? NSNumber)?.doubleValue {
            return start <= end ? start...end : nil
        }
        guard let words = json["words"] as? [[String: Any]],
              let start = (words.first?["start"] as? NSNumber)?.doubleValue,
              let end = (words.last?["end"] as? NSNumber)?.doubleValue,
              start <= end else { return nil }
        return start...end
    }

    nonisolated private static func novaTranscript(from json: [String: Any]) -> String {
        guard
            let channel = json["channel"] as? [String: Any],
            let alternatives = channel["alternatives"] as? [[String: Any]],
            let transcript = alternatives.first?["transcript"] as? String
        else { return "" }
        return transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// First word start to last word end of a Results frame, on the stream's
    /// clock. Nova's words, unlike Flux's audio window, exclude the silence.
    nonisolated private static func novaSpeechWindow(from json: [String: Any]) -> ClosedRange<Double>? {
        guard
            let channel = json["channel"] as? [String: Any],
            let alternatives = channel["alternatives"] as? [[String: Any]],
            let words = alternatives.first?["words"] as? [[String: Any]],
            let start = (words.first?["start"] as? NSNumber)?.doubleValue,
            let end = (words.last?["end"] as? NSNumber)?.doubleValue,
            start <= end
        else { return nil }
        return start...end
    }

    nonisolated private static func novaConfidence(from json: [String: Any]) -> Float {
        guard
            let channel = json["channel"] as? [String: Any],
            let alternatives = channel["alternatives"] as? [[String: Any]],
            let alternative = alternatives.first
        else { return 0.95 }

        if let words = alternative["words"] as? [[String: Any]], !words.isEmpty {
            let values = words.compactMap { $0["confidence"] as? Double }
            if !values.isEmpty { return Float(values.reduce(0, +) / Double(values.count)) }
        }
        return Float(alternative["confidence"] as? Double ?? 0.95)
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
