import AppKit
import Foundation
import Network
import Combine
import CryptoKit
import Security

// MARK: - LocalWebServer
//
// A lightweight HTTP + WebSocket server that runs entirely on a random LAN port.
// HTTP: Serves the bundled companion HTML page at GET /.
// WebSocket: Upgrades at GET /ws and pushes real-time AI hint events to the phone.
//
// All connections are local-network only (no internet exposure).

@MainActor
public final class LocalWebServer: ObservableObject {

    // MARK: - Singleton

    public static let shared = LocalWebServer()
    private init() {}

    // MARK: - Published State

    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var localURL: URL? = nil
    @Published public private(set) var connectedDevices: Int = 0

    // MARK: - Private

    private struct PendingConnection {
        let connection: NWConnection
        let timeout: DispatchWorkItem
    }

    private var listener: NWListener?
    private var wsConnections: [NWConnection] = []
    private var webSocketUpgradeReservations = 0
    private var pendingConnections: [ObjectIdentifier: PendingConnection] = [:]
    private var cancellables = Set<AnyCancellable>()
    private var companionHTML: String?

    // Keep the unauthenticated HTTP/upgrade surface bounded. These limits are
    // deliberately generous for a companion device while preventing a LAN
    // peer from pinning an unbounded number of sockets or handshake tasks.
    nonisolated static let maxPendingConnections = 32
    nonisolated static let maxWebSocketConnections = 8
    nonisolated static let handshakeTimeoutNanoseconds: UInt64 = 5_000_000_000

    // Heartbeat: detect dead connections faster than TCP timeout
    private var heartbeatTimer: Timer?

    // Token batching: accumulate rapid-fire tokens, flush every 50ms as one frame
    private var pendingTokens: String = ""
    private var tokenFlushTask: Task<Void, Never>?
    private var pairingKeyData: Data?
    private var pairingKey: String?
    private var pairingChallenge: String?
    /// Unparsed bytes per phone connection: commands can arrive split or batched.
    private var inboundBuffers: [ObjectIdentifier: Data] = [:]
    private var commandDecoder = CompanionCommandDecoder()

    // MARK: - Public API

    /// Start the local server on a random port.
    public func start() {
        guard !isRunning else { return }

        // Pre-load the companion HTML
        loadCompanionHTML()
        let keyData = Self.generateRandomData(byteCount: 32)
        pairingKeyData = keyData
        pairingKey = Self.base64URLEncode(keyData)
        pairingChallenge = Self.generatePairingChallenge()

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        // Do NOT set requiredInterfaceType — leave nil to bind on ALL interfaces (LAN, loopback, etc.)
        guard let listener = try? NWListener(using: params, on: 0) else {
            AppLogger.app.error("LocalWebServer: Failed to create NWListener")
            return
        }

        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor [weak self] in
                self?.handleNewConnection(connection)
            }
        }

        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .ready:
                    let port = listener.port?.rawValue ?? 0
                    self?.isRunning = true
                    self?.localURL = Self.buildLocalURL(port: port, pairingKey: self?.pairingKey)
                    AppLogger.app.info("LocalWebServer: Listening on port \(port, privacy: .public)")
                    // Subscribe to AI events now that we are ready
                    self?.subscribeToEvents()
                case .failed(let error):
                    AppLogger.app.error("LocalWebServer: Listener failed — \(error.localizedDescription)")
                    self?.stop()
                case .cancelled:
                    self?.isRunning = false
                    self?.localURL = nil
                default:
                    break
                }
            }
        }

        self.listener = listener
        listener.start(queue: DispatchQueue.global(qos: .utility))
    }

    /// Stop the server and close all connections.
    public func stop() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        tokenFlushTask?.cancel()
        tokenFlushTask = nil
        pendingTokens = ""
        pairingKeyData = nil
        pairingKey = nil
        pairingChallenge = nil
        pendingConnections.values.forEach { pending in
            pending.timeout.cancel()
            pending.connection.cancel()
        }
        pendingConnections.removeAll()
        wsConnections.forEach { $0.cancel() }
        wsConnections.removeAll()
        webSocketUpgradeReservations = 0
        listener?.cancel()
        listener = nil
        isRunning = false
        localURL = nil
        connectedDevices = 0
        cancellables.removeAll()
        AppLogger.app.info("LocalWebServer: Stopped")
    }

    // MARK: - New Connection Handler

    private func handleNewConnection(_ connection: NWConnection) {
        guard isRunning || listener != nil else {
            connection.cancel()
            return
        }
        guard Self.canAcceptPendingConnection(pendingConnections.count) else {
            AppLogger.app.warning("LocalWebServer: Pending connection limit reached")
            connection.cancel()
            return
        }

        let connectionID = ObjectIdentifier(connection)
        let timeout = DispatchWorkItem { [weak self, weak connection] in
            guard let connection else { return }
            Task { @MainActor [weak self] in
                self?.expirePendingConnection(connection)
            }
        }
        pendingConnections[connectionID] = PendingConnection(connection: connection, timeout: timeout)
        connection.start(queue: DispatchQueue.global(qos: .utility))
        let pairingKeyData = self.pairingKeyData
        let pairingChallenge = self.pairingChallenge
        DispatchQueue.global(qos: .utility).asyncAfter(
            deadline: .now() + .nanoseconds(Int(Self.handshakeTimeoutNanoseconds)),
            execute: timeout,
        )

        // Read the HTTP request
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            Task { @MainActor [weak self] in
                guard let self,
                      self.pendingConnections[ObjectIdentifier(connection)] != nil,
                      let data,
                      error == nil else {
                    self?.closePendingConnection(connection)
                    return
                }
                self.finishPendingConnection(connection)

                let requestStr = String(data: data, encoding: .utf8) ?? ""
                // Safari / mobile browsers send "GET / HTTP/1.1" or
                // "GET /favicon.ico ...". WebSocket upgrades always contain
                // the Upgrade header.
                if requestStr.contains("Upgrade: websocket") || requestStr.contains("upgrade: websocket") {
                    guard Self.isCompanionWebSocketRequest(requestStr),
                          Self.hasLocalHost(requestStr),
                          Self.isSameOriginIfPresent(requestStr),
                          Self.isAuthorizedWebSocket(requestStr, pairingKeyData: pairingKeyData, challenge: pairingChallenge) else {
                        self.sendForbiddenResponse(to: connection)
                        return
                    }
                    self.upgradeToWebSocket(connection, requestStr: requestStr)
                } else if Self.isCompanionPageRequest(requestStr), Self.hasLocalHost(requestStr) {
                    // The pairing key stays in the URL fragment, so a normal
                    // GET / is deliberately unauthenticated. Limit it to that
                    // one documented resource; arbitrary LAN paths must not
                    // inherit the companion response by accident.
                    self.serveHTML(to: connection)
                } else {
                    self.sendNotFoundResponse(to: connection)
                }
            }
        }
    }

    nonisolated static func canAcceptPendingConnection(_ pendingCount: Int) -> Bool {
        pendingCount >= 0 && pendingCount < maxPendingConnections
    }

    nonisolated static func canAcceptWebSocketConnection(
        _ activeCount: Int,
        reservedCount: Int = 0,
    ) -> Bool {
        activeCount >= 0
            && reservedCount >= 0
            && activeCount + reservedCount < maxWebSocketConnections
    }

    private func finishPendingConnection(_ connection: NWConnection) {
        let connectionID = ObjectIdentifier(connection)
        guard let pending = pendingConnections.removeValue(forKey: connectionID) else { return }
        pending.timeout.cancel()
    }

    private func closePendingConnection(_ connection: NWConnection) {
        finishPendingConnection(connection)
        connection.cancel()
    }

    private func expirePendingConnection(_ connection: NWConnection) {
        guard pendingConnections[ObjectIdentifier(connection)] != nil else { return }
        AppLogger.app.debug("LocalWebServer: HTTP handshake timed out")
        closePendingConnection(connection)
    }

    // MARK: - HTTP: Serve Companion HTML

    private func serveHTML(to connection: NWConnection) {
        let html = (companionHTML ?? "<h1>Companion not found.</h1>")
            .replacingOccurrences(of: "__MEETING_FLOW_PAIRING_CHALLENGE__", with: pairingChallenge ?? "")
        let body = html.data(using: .utf8) ?? Data()

        let header = [
            "HTTP/1.1 200 OK",
            "Content-Type: text/html; charset=utf-8",
            "Content-Length: \(body.count)",
            "Connection: close",
            "Cache-Control: no-store",
            "X-Content-Type-Options: nosniff",
            "X-Frame-Options: DENY",
            "Referrer-Policy: no-referrer",
            "Content-Security-Policy: \(Self.companionContentSecurityPolicy)",
            "",  // blank line = end of headers
            ""
        ].joined(separator: "\r\n")

        let headerData = header.data(using: .utf8)!
        var response = headerData
        response.append(body)

        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func sendForbiddenResponse(to connection: NWConnection) {
        let response = [
            "HTTP/1.1 403 Forbidden",
            "Content-Type: text/plain; charset=utf-8",
            "Content-Length: 9",
            "Connection: close",
            "",
            "Forbidden"
        ].joined(separator: "\r\n")

        connection.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func sendNotFoundResponse(to connection: NWConnection) {
        let body = "Not Found"
        let response = [
            "HTTP/1.1 404 Not Found",
            "Content-Type: text/plain; charset=utf-8",
            "Content-Length: \(body.utf8.count)",
            "Connection: close",
            "",
            body
        ].joined(separator: "\r\n")

        connection.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    // MARK: - WebSocket Upgrade

    private func upgradeToWebSocket(_ connection: NWConnection, requestStr: String) {
        guard let acceptKey = websocketAcceptKey(from: requestStr) else {
            connection.cancel()
            return
        }
        guard Self.canAcceptWebSocketConnection(
            wsConnections.count,
            reservedCount: webSocketUpgradeReservations,
        ) else {
            sendBusyResponse(to: connection)
            return
        }
        webSocketUpgradeReservations += 1

        let responseProtocol = Self.webSocketProtocol(from: requestStr)
        let protocolHeader = responseProtocol.map { "Sec-WebSocket-Protocol: \($0)\r\n" } ?? ""
        let response = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(acceptKey)\r\n\(protocolHeader)\r\n"
        if let data = response.data(using: .utf8) {
            connection.send(content: data, completion: .contentProcessed { [weak self] error in
                if error == nil {
                    Task { @MainActor in
                        self?.webSocketUpgradeReservations = max(0, (self?.webSocketUpgradeReservations ?? 1) - 1)
                        self?.wsConnections.append(connection)
                        self?.markActivity(on: connection)
                        self?.connectedDevices = self?.wsConnections.count ?? 0
                        AppLogger.app.info("LocalWebServer: WebSocket connected. Total: \(self?.connectedDevices ?? 0, privacy: .public)")
                        // Push initial state
                        self?.pushJSON(["type": "connected", "message": "MeetingFlow Companion Connected"])
                        // Push existing conversation transcript history so the companion displays past turns immediately
                        let recentTurns = ConversationContextManager.shared.history.suffix(25)
                        let formatter = DateFormatter()
                        formatter.dateFormat = "HH:mm:ss"
                        for turn in recentTurns {
                            let speakerTitle = (turn.speaker == .interviewer) ? "Speaker" : "You"
                            let timeString = formatter.string(from: turn.timestamp)
                            self?.pushJSON([
                                "type": "transcript_final",
                                "id": turn.id.uuidString,
                                "text": turn.text,
                                "speaker": speakerTitle,
                                "time": timeString
                            ])
                        }
                        self?.pushHistory()
                        self?.pushState()
                        self?.startReceivingWebSocket(connection)
                    }
                } else {
                    Task { @MainActor [weak self] in
                        self?.webSocketUpgradeReservations = max(0, (self?.webSocketUpgradeReservations ?? 1) - 1)
                    }
                    connection.cancel()
                }
            })
        }
    }

    private func sendBusyResponse(to connection: NWConnection) {
        let body = "Too many connections"
        let response = [
            "HTTP/1.1 503 Service Unavailable",
            "Content-Type: text/plain; charset=utf-8",
            "Content-Length: \(body.utf8.count)",
            "Connection: close",
            "Retry-After: 5",
            "",
            body
        ].joined(separator: "\r\n")

        connection.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func startReceivingWebSocket(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 2, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let error = error {
                AppLogger.app.debug("LocalWebServer: WS receive error — \(error.localizedDescription)")
                Task { @MainActor in self.removeConnection(connection) }
                return
            }
            if isComplete {
                Task { @MainActor in self.removeConnection(connection) }
                return
            }
            // Any inbound bytes prove the peer is alive. The heartbeat's pong
            // arrives here like anything else the client sends; this loop does
            // not parse frames, and for liveness it does not need to — the
            // distinction that matters is "heard from" versus "silent".
            if let data, !data.isEmpty {
                Task { @MainActor in
                    self.markActivity(on: connection)
                    self.readFrames(data, from: connection)
                }
            }
            // Continue receiving
            Task { @MainActor [weak self] in
                self?.startReceivingWebSocket(connection)
            }
        }
    }

    // MARK: - Commands from the phone

    private func readFrames(_ data: Data, from connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        var buffer = inboundBuffers[id, default: Data()]
        buffer.append(data)
        do {
            while let frame = try WebSocketFrameReader.next(from: &buffer) {
                switch frame.opcode {
                case WebSocketFrameReader.Opcode.text.rawValue:
                    if let text = String(data: frame.payload, encoding: .utf8) { handleCommandText(text) }
                case WebSocketFrameReader.Opcode.close.rawValue:
                    inboundBuffers[id] = nil
                    removeConnection(connection)
                    return
                case WebSocketFrameReader.Opcode.ping.rawValue:
                    var pong = Data([0x8A, UInt8(min(frame.payload.count, 125))])
                    pong.append(frame.payload.prefix(125))
                    connection.send(content: pong, completion: .contentProcessed { _ in })
                default:
                    break
                }
            }
            inboundBuffers[id] = buffer
        } catch {
            AppLogger.app.warning("LocalWebServer: closing a phone connection that sent an invalid frame")
            inboundBuffers[id] = nil
            removeConnection(connection)
        }
    }

    private func handleCommandText(_ text: String) {
        guard let key = pairingKeyData, let command = commandDecoder.decode(text, key: key) else {
            AppLogger.app.debug("LocalWebServer: ignored an unsigned or stale phone command")
            return
        }
        AppLogger.app.info("LocalWebServer: phone command \(String(describing: command), privacy: .public)")
        let responses = ResponseManager.shared
        // Anything on the phone that sends a request to the AI needs a running
        // meeting. The desktop shortcuts are not gated this way; the phone is a
        // remote for the meeting, and a stray tap there should not spend credits.
        if Self.requiresMeeting(command), !STTService.shared.isListening {
            AreaCaptureService.shared.report("Start a meeting on your Mac first. Screenshots and questions from the phone work during a meeting.")
            scheduleStatePush()
            return
        }
        switch command {
        case .answerNow:
            responses.answerLatestSpeech()
        case .refine(let index):
            let intents = InteractionIntent.available(for: ProfileManager.shared.activeProfile.meetingType)
            guard intents.indices.contains(index) else { return }
            responses.generateIntentResponse(intent: intents[index])
        case .ask(let text):
            AreaCaptureService.shared.sendComposed(text)
        case .captureScreen:
            AreaCaptureService.shared.captureFullScreen()
        case .clearAttachment:
            AreaCaptureService.shared.clear()
        case .readStack:
            ScreenCaptureViewModel.shared.analyzeStack()
        case .captureFollowUp(let index):
            ScreenCaptureViewModel.shared.runFollowUp(at: index)
        }
        // Commands that change nothing (no credits, nothing to answer) still
        // get a fresh state, so the phone never waits on a spinner.
        scheduleStatePush()
    }

    /// Phone commands that grab the screen or send an AI request. Answering the
    /// latest speech, refining and clearing need a meeting by their nature.
    static func requiresMeeting(_ command: CompanionCommand) -> Bool {
        switch command {
        case .ask, .captureScreen, .readStack, .captureFollowUp: return true
        case .answerNow, .refine, .clearAttachment: return false
        }
    }

    // MARK: - Meeting state for the phone

    private var statePushTask: Task<Void, Never>?

    private func scheduleStatePush() {
        statePushTask?.cancel()
        statePushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            self?.pushState()
        }
    }

    /// Everything the phone shows besides the transcript and answer text.
    private func pushState() {
        let stt = STTService.shared
        let responses = ResponseManager.shared
        let area = AreaCaptureService.shared
        let intents = InteractionIntent.available(for: ProfileManager.shared.activeProfile.meetingType)
        var state: [String: Any] = [
            "type": "state",
            "meeting": stt.isListening,
            "paused": stt.isListening && stt.isPaused,
            "startedAt": stt.listeningStartedAt.map { Int($0.timeIntervalSince1970 * 1000) } ?? 0,
            "mode": ReplyMode.current.title,
            "chips": intents.map(\.label),
            "generating": responses.isGenerating || responses.isGeneratingIntent,
            "canAnswer": responses.canAnswerLatestSpeech,
            "stealth": UserDefaults.standard.bool(forKey: "isStealthMode"),
            "capturing": area.isSelecting,
        ]
        if let notice = responses.skippedReplyNotice { state["notice"] = notice }
        if let error = area.errorMessage { state["error"] = error }
        let thumbnails = area.attachments.compactMap { Self.phoneThumbnail($0.thumbnail) }
        if !thumbnails.isEmpty {
            state["attachments"] = thumbnails
            state["attachment"] = thumbnails.last
        }
        state["canAddAttachment"] = area.canAddAttachment
        if let screen = Self.screenState(ScreenCaptureViewModel.shared) { state["screen"] = screen }
        pushJSON(state)
    }

    /// The capture panel, for the phone's Screen tab: the reading, and for a
    /// problem the solution, checks and follow-ups. Nil when nothing has been
    /// captured in this meeting.
    static func screenState(_ capture: ScreenCaptureViewModel) -> [String: Any]? {
        guard capture.currentIndex < capture.records.count, !capture.records.isEmpty else { return nil }
        let record = capture.records[capture.currentIndex]
        var screen: [String: Any] = [
            "id": record.id.uuidString,
            "source": record.sourceName,
            "busy": capture.isBusyOnCurrent,
            "status": capture.captureStatus,
            "position": capture.records.count > 1 ? "\(capture.currentIndex + 1) of \(capture.records.count)" : "",
            "reading": capture.screenAnalysis != nil,
            "kind": capture.screenAnalysis?.kind.displayName ?? "Screen",
        ]
        if let analysis = capture.screenAnalysis {
            screen["headline"] = analysis.hasInsight ? analysis.headline : "Couldn't read that"
            screen["say"] = analysis.say
            screen["points"] = analysis.keyPoints
            screen["ask"] = analysis.ask
            screen["watch"] = analysis.watchOut
            screen["problem"] = analysis.code.problemStatement
            screen["examples"] = analysis.code.examples
            screen["debugging"] = capture.isDebugging
            screen["followUps"] = capture.followUpActions.map(\.label)
        }
        if let solution = capture.solution {
            screen["solution"] = [
                "approach": solution.approach,
                "language": solution.language,
                "time": solution.timeComplexity,
                "space": solution.spaceComplexity,
                "code": solution.code,
                "changes": solution.changes,
                "checks": solution.checks,
                "passing": solution.passingCheckCount,
                "edgeCases": solution.edgeCases,
                "explanation": solution.explanation,
                "changedLines": Array(capture.changedSolutionLines).sorted(),
            ] as [String: Any]
        }
        if let note = capture.note {
            screen["note"] = ["label": note.action.label, "text": note.text, "streaming": note.isStreaming] as [String: Any]
        }
        return screen
    }

    /// A small JPEG of the attached capture, enough to recognise it on a phone.
    private static func phoneThumbnail(_ image: NSImage) -> String? {
        let width: CGFloat = 360
        let height = max(1, (image.size.height / max(image.size.width, 1)) * width)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width), pixelsHigh: Int(height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.6])?.base64EncodedString()
    }

    /// Recent answers, so a phone that joins mid-meeting can page through them.
    private func pushHistory() {
        let items: [[String: Any]] = ResponseManager.shared.responseHistory.suffix(15).map { response in
            ["id": response.id.uuidString, "text": response.text,
             "question": response.questionText ?? "", "category": response.questionCategory.displayName]
        }
        pushJSON(["type": "history", "answers": items])
    }

    private func subscribeToState() {
        let stt = STTService.shared
        let responses = ResponseManager.shared
        let area = AreaCaptureService.shared
        let triggers: [AnyPublisher<Void, Never>] = [
            stt.$isListening.map { _ in () }.eraseToAnyPublisher(),
            stt.$isPaused.map { _ in () }.eraseToAnyPublisher(),
            responses.$isGenerating.map { _ in () }.eraseToAnyPublisher(),
            responses.$isGeneratingIntent.map { _ in () }.eraseToAnyPublisher(),
            responses.$skippedReplyNotice.map { _ in () }.eraseToAnyPublisher(),
            area.$attachments.map { _ in () }.eraseToAnyPublisher(),
            area.$errorMessage.map { _ in () }.eraseToAnyPublisher(),
            area.$isSelecting.map { _ in () }.eraseToAnyPublisher(),
            // The Screen tab follows the capture panel, including a streaming solution.
            ScreenCaptureViewModel.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).map { _ in () }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(triggers)
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.scheduleStatePush() }
            .store(in: &cancellables)
    }

    // MARK: - Liveness

    /// Last time each connection sent us anything, keyed by object identity.
    private var lastActivity: [ObjectIdentifier: Date] = [:]

    /// How long a client may stay silent before its slot is reclaimed.
    ///
    /// Three missed heartbeats. A phone that drops Wi-Fi or sleeps does not send
    /// a TCP FIN, so its `NWConnection` stays `.ready` and the socket occupied
    /// indefinitely. With `maxWebSocketConnections` at 8, eight such ghosts
    /// meant every later pairing got a 503 and companion mode stayed broken
    /// until the app was restarted. Pings were already being sent; nothing was
    /// checking whether anything came back.
    private static let peerSilenceTimeout: TimeInterval = 45

    private func markActivity(on connection: NWConnection) {
        lastActivity[ObjectIdentifier(connection)] = Date()
    }

    /// Drop connections that have not been heard from within the timeout.
    private func pruneSilentConnections() {
        let cutoff = Date().addingTimeInterval(-Self.peerSilenceTimeout)
        let silent = wsConnections.filter { connection in
            // A connection with no record yet is treated as just-seen; the
            // upgrade path seeds it, and this avoids reaping on a clock edge.
            guard let seen = lastActivity[ObjectIdentifier(connection)] else { return false }
            return seen < cutoff
        }
        guard !silent.isEmpty else { return }
        AppLogger.app.info("LocalWebServer: reclaiming \(silent.count, privacy: .public) unresponsive WebSocket slot(s)")
        silent.forEach { removeConnection($0) }
    }

    private func removeConnection(_ connection: NWConnection) {
        connection.cancel()
        lastActivity.removeValue(forKey: ObjectIdentifier(connection))
        inboundBuffers.removeValue(forKey: ObjectIdentifier(connection))
        wsConnections.removeAll { $0 === connection }
        connectedDevices = wsConnections.count
        AppLogger.app.info("LocalWebServer: WebSocket disconnected. Total: \(self.connectedDevices, privacy: .public)")
    }

    // MARK: - Push Events to Clients

    /// Drop connections the transport has already given up on.
    ///
    /// This used to test `state == .failed(NWError.posix(.ENOTCONN))`, which
    /// matches exactly one of the many errors `NWConnection` can fail with — a
    /// connection that failed any other way was never pruned, so it stayed in
    /// `wsConnections` being written to for the life of the process. Match the
    /// case, not one specific error inside it.
    private func pruneDeadConnections() {
        let dead = wsConnections.filter { connection in
            switch connection.state {
            case .cancelled, .failed: return true
            default: return false
            }
        }
        dead.forEach { removeConnection($0) }
    }

    private func pushJSON(_ dict: [String: Any]) {
        guard !wsConnections.isEmpty else { return }
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let frameText = encryptedFrameText(for: data) else { return }

        let frame = encodeWebSocketFrame(text: frameText)
        pruneDeadConnections()

        wsConnections.forEach { conn in
            conn.send(content: frame, completion: .contentProcessed { [weak self] error in
                if let error = error {
                    AppLogger.app.debug("LocalWebServer: Send error — \(error.localizedDescription)")
                    Task { @MainActor in self?.removeConnection(conn) }
                }
            })
        }
    }

    // MARK: - EventBus Subscriptions

    private func subscribeToEvents() {
        // Start heartbeat ping to detect dead connections
        startHeartbeat()
        subscribeToState()

        EventBus.shared.subscribeToResponseTokens { [weak self] token, _ in
            Task { @MainActor in
                self?.batchToken(token)
            }
        }
        .store(in: &cancellables)

        EventBus.shared.subscribe(filter: {
            switch $0 {
            case .responseComplete, .responseGenerationStarted,
                 .transcriptionPartial, .transcriptionFinal,
                 .newSessionRequested:
                return true
            default:
                return false
            }
        }) { [weak self] event in
            Task { @MainActor in
                switch event {
                case .responseComplete(let response):
                    // Flush any remaining tokens before sending the complete event
                    self?.flushPendingTokens()
                    self?.pushJSON(["type": "complete", "id": response.id.uuidString, "text": response.text,
                                    "question": response.questionText ?? "",
                                    "category": response.questionCategory.displayName])
                case .responseGenerationStarted:
                    self?.pushJSON(["type": "generating"])
                case .transcriptionPartial(let text, _, let speaker):
                    let speakerTitle = (speaker == .interviewer) ? "Speaker" : "You"
                    self?.pushJSON([
                        "type": "transcript_partial",
                        "text": text,
                        "speaker": speakerTitle
                    ])
                case .transcriptionFinal(let turn):
                    let speakerTitle = (turn.speaker == .interviewer) ? "Speaker" : "You"
                    let formatter = DateFormatter()
                    formatter.dateFormat = "HH:mm:ss"
                    let timeString = formatter.string(from: turn.timestamp)
                    self?.pushJSON([
                        "type": "transcript_final",
                        "id": turn.id.uuidString,
                        "text": turn.text,
                        "speaker": speakerTitle,
                        "time": timeString
                    ])
                case .newSessionRequested:
                    self?.pushJSON(["type": "session_reset"])
                default:
                    break
                }
            }
        }
        .store(in: &cancellables)
    }

    // MARK: - Heartbeat

    /// Send a WebSocket ping frame every 15s to detect dead connections.
    private func startHeartbeat() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.sendPing()
            }
        }
    }

    /// Send a WebSocket ping frame (opcode 0x89) to all clients.
    private func sendPing() {
        guard !wsConnections.isEmpty else { return }
        // RFC 6455 ping frame: FIN=1 opcode=0x9 length=0
        let pingFrame = Data([0x89, 0x00])
        pruneDeadConnections()
        pruneSilentConnections()
        guard !wsConnections.isEmpty else { return }

        wsConnections.forEach { conn in
            conn.send(content: pingFrame, completion: .contentProcessed { [weak self] error in
                if error != nil {
                    Task { @MainActor in self?.removeConnection(conn) }
                }
            })
        }
    }

    // MARK: - Token Batching

    /// Accumulate tokens and flush after a short delay (20ms).
    /// This provides ultra-low latency streaming to mobile while batching high-frequency tokens.
    private func batchToken(_ token: String) {
        pendingTokens += token
        // If no flush is scheduled, schedule one
        if tokenFlushTask == nil {
            tokenFlushTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 20_000_000) // 20ms
                self?.flushPendingTokens()
            }
        }
    }

    private func flushPendingTokens() {
        tokenFlushTask?.cancel()
        tokenFlushTask = nil
        guard !pendingTokens.isEmpty else { return }
        let batch = pendingTokens
        pendingTokens = ""
        pushJSON(["type": "token", "text": batch])
    }

    // MARK: - WebSocket Helpers

    /// Encode a text string into a WebSocket frame (RFC 6455).
    private func encodeWebSocketFrame(text: String) -> Data {
        let payload = Array(text.utf8)
        var frame = [UInt8]()
        frame.append(0x81) // FIN + text opcode
        let length = payload.count
        if length <= 125 {
            frame.append(UInt8(length))
        } else if length <= 65535 {
            frame.append(126)
            frame.append(UInt8((length >> 8) & 0xFF))
            frame.append(UInt8(length & 0xFF))
        } else {
            frame.append(127)
            for i in (0..<8).reversed() {
                frame.append(UInt8((length >> (i * 8)) & 0xFF))
            }
        }
        frame.append(contentsOf: payload)
        return Data(frame)
    }

    /// Compute the RFC 6455 WebSocket accept key using CryptoKit SHA1.
    private func websocketAcceptKey(from request: String) -> String? {
        guard let keyRange = request.range(of: "Sec-WebSocket-Key: ",
                                           options: .caseInsensitive) else { return nil }
        let afterKey = request[keyRange.upperBound...]
        guard let endRange = afterKey.range(of: "\r\n") else { return nil }
        let key = String(afterKey[..<endRange.lowerBound]).trimmingCharacters(in: .whitespaces)
        let magic = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        let combined = (key + magic).data(using: .utf8)!
        let digest = Insecure.SHA1.hash(data: combined)
        return Data(digest).base64EncodedString()
    }

    private func encryptedFrameText(for plaintext: Data) -> String? {
        guard let pairingKeyData else { return nil }
        let nonce = Self.generateRandomData(byteCount: 16)
        let ciphertext = Self.xorWithHMACKeystream(plaintext, keyData: pairingKeyData, nonce: nonce)
        var tagInput = Data("mf-v1-frame".utf8)
        tagInput.append(nonce)
        tagInput.append(ciphertext)
        let tag = Self.hmacSHA256(tagInput, keyData: pairingKeyData)
        let envelope = [
            "type": "encrypted",
            "iv": Self.base64URLEncode(nonce),
            "ciphertext": Self.base64URLEncode(ciphertext),
            "tag": Self.base64URLEncode(tag)
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: envelope) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: - Companion HTML Loading

    private static var cachedCompanionHTML: String?

    private func loadCompanionHTML() {
        if let cached = Self.cachedCompanionHTML {
            self.companionHTML = cached
            return
        }

        let urls = [
            Bundle.safeModule.url(forResource: "companion", withExtension: "html"),
            Bundle.main.url(forResource: "companion", withExtension: "html")
        ]
        if let url = urls.compactMap({ $0 }).first,
           let content = try? String(contentsOf: url, encoding: .utf8) {
            Self.cachedCompanionHTML = content
            self.companionHTML = content
            return
        }
        AppLogger.app.warning("LocalWebServer: companion.html not found in bundle")
        self.companionHTML = "<html><body><h1>MeetingFlow Companion UI not found.</h1></body></html>"
    }

    // MARK: - Hostname Resolution

    static func buildLocalURL(port: UInt16, pairingKey: String?) -> URL? {
        // Find the best reachable IPv4 address on the local network, prioritizing Wi-Fi (en0) / Ethernet (en1)
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0 else { return nil }
        defer { freeifaddrs(ifaddr) }

        var wifiIP: String?
        var ethernetIP: String?
        var fallbackIP: String?

        var current = ifaddr
        while let ptr = current {
            let interface = ptr.pointee
            let flags = Int32(interface.ifa_flags)
            let isUpAndRunning = (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING)
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            if isUpAndRunning && !isLoopback && interface.ifa_addr != nil {
                let family = Int32(interface.ifa_addr.pointee.sa_family)
                if family == AF_INET {
                    let name = String(cString: interface.ifa_name)
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(interface.ifa_addr, socklen_t(interface.ifa_addr.pointee.sa_len),
                                &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                    let ipBytes = hostname.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                    let ip = String(decoding: ipBytes, as: UTF8.self)

                    if ip != "127.0.0.1" && !ip.hasPrefix("169.254.") {
                        if name == "en0" && wifiIP == nil {
                            wifiIP = ip
                        } else if name == "en1" && ethernetIP == nil {
                            ethernetIP = ip
                        } else if name.hasPrefix("en") && fallbackIP == nil {
                            fallbackIP = ip
                        } else if fallbackIP == nil && !name.hasPrefix("utun") && !name.hasPrefix("p2p") && !name.hasPrefix("awdl") {
                            fallbackIP = ip
                        }
                    }
                }
            }
            current = interface.ifa_next
        }

        let selectedIP = wifiIP ?? ethernetIP ?? fallbackIP ?? "127.0.0.1"
        return buildScopedURL(host: selectedIP, port: port, pairingKey: pairingKey)
    }

    nonisolated static func buildScopedURL(host: String, port: UInt16, pairingKey: String?) -> URL? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = Int(port)
        components.path = "/"
        if let pairingKey {
            components.fragment = "key=\(pairingKey)"
        }
        return components.url
    }

    static func generateRandomData(byteCount: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            bytes = (0..<byteCount).map { _ in UInt8.random(in: 0...UInt8.max) }
        }

        return Data(bytes)
    }

    static func generatePairingChallenge() -> String {
        base64URLEncode(generateRandomData(byteCount: 16))
    }

    nonisolated static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .trimmingCharacters(in: CharacterSet(charactersIn: "="))
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
    }

    nonisolated static func verifyPairingProof(_ proof: String, challenge: String, pairingKeyData: Data) -> Bool {
        let prefix = "mf.v1."
        guard proof.hasPrefix(prefix),
              let challengeData = challenge.data(using: .utf8) else {
            return false
        }

        let received = String(proof.dropFirst(prefix.count))
        let expected = base64URLEncode(hmacSHA256(challengeData, keyData: pairingKeyData))
        return Self.constantTimeEquals(received, expected)
    }

    nonisolated static func hmacSHA256(_ data: Data, keyData: Data) -> Data {
        let key = SymmetricKey(data: keyData)
        return Data(HMAC<SHA256>.authenticationCode(for: data, using: key))
    }

    nonisolated static func xorWithHMACKeystream(_ plaintext: Data, keyData: Data, nonce: Data) -> Data {
        let input = Array(plaintext)
        var output = [UInt8](repeating: 0, count: input.count)
        var offset = 0
        var counter: UInt32 = 0

        while offset < input.count {
            var blockInput = Data("mf-v1-stream".utf8)
            blockInput.append(nonce)
            var bigEndianCounter = counter.bigEndian
            withUnsafeBytes(of: &bigEndianCounter) { blockInput.append(contentsOf: $0) }
            let block = Array(hmacSHA256(blockInput, keyData: keyData))

            for byte in block where offset < input.count {
                output[offset] = input[offset] ^ byte
                offset += 1
            }
            counter += 1
        }

        return Data(output)
    }

    nonisolated private static func isAuthorizedWebSocket(_ request: String, pairingKeyData: Data?, challenge: String?) -> Bool {
        guard let pairingKeyData,
              let challenge,
              let proof = webSocketProtocol(from: request) else {
            return false
        }

        return verifyPairingProof(proof, challenge: challenge, pairingKeyData: pairingKeyData)
    }

    nonisolated private static func webSocketProtocol(from request: String) -> String? {
        guard let protocolRange = request.range(of: "Sec-WebSocket-Protocol:", options: .caseInsensitive) else {
            return nil
        }
        let afterHeader = request[protocolRange.upperBound...]
        guard let endRange = afterHeader.range(of: "\r\n") else { return nil }
        return afterHeader[..<endRange.lowerBound]
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("mf.v1.") }
    }

    /// Length-independent, content fixed-time string comparison to avoid leaking the
    /// pairing proof through comparison timing.
    nonisolated private static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let lhs = Array(a.utf8)
        let rhs = Array(b.utf8)
        var diff = lhs.count ^ rhs.count
        let maxCount = max(lhs.count, rhs.count)
        var i = 0
        while i < maxCount {
            let x = i < lhs.count ? Int(lhs[i]) : 0
            let y = i < rhs.count ? Int(rhs[i]) : 0
            diff |= x ^ y
            i += 1
        }
        return diff == 0
    }

    /// The companion page is one self-contained document: inline script and style, a
    /// WebSocket back to the same host, and nothing from anywhere else.
    nonisolated static let companionContentSecurityPolicy =
        "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src 'self' data: blob:; "
        + "connect-src 'self' ws: wss:; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"

    nonisolated static func headerValue(_ name: String, in request: String) -> String? {
        let prefix = name.lowercased() + ":"
        for line in request.components(separatedBy: "\r\n").dropFirst() {
            if line.isEmpty { break }
            if line.lowercased().hasPrefix(prefix) {
                return line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    /// The `Host` header must name this machine by address (the pairing link is always
    /// a numeric IP) or `localhost`. A page on another site that makes the browser
    /// resolve its own hostname to this machine's LAN address (DNS rebinding) arrives
    /// with that hostname, so it is refused.
    nonisolated static func hasLocalHost(_ request: String) -> Bool {
        guard let host = headerValue("Host", in: request), !host.isEmpty else { return false }
        var name = host
        if name.hasPrefix("[") {
            guard let close = name.firstIndex(of: "]") else { return false }
            let inner = String(name[name.index(after: name.startIndex)..<close])
            var address = in6_addr()
            return inet_pton(AF_INET6, inner.components(separatedBy: "%").first ?? inner, &address) == 1
        }
        if let colon = name.lastIndex(of: ":") {
            let port = name[name.index(after: colon)...]
            guard !port.isEmpty, port.allSatisfy(\.isNumber) else { return false }
            name = String(name[..<colon])
        }
        if name.lowercased() == "localhost" { return true }
        var address = in_addr()
        return inet_pton(AF_INET, name, &address) == 1
    }

    /// A browser always sends `Origin` on a WebSocket handshake; a page from another
    /// site must not be able to open one. Native clients send none.
    nonisolated static func isSameOriginIfPresent(_ request: String) -> Bool {
        guard let origin = headerValue("Origin", in: request) else { return true }
        guard let host = headerValue("Host", in: request),
              let url = URL(string: origin), url.scheme == "http", let originHost = url.host else { return false }
        let originAuthority = url.port.map { "\(originHost):\($0)" } ?? originHost
        return originAuthority.lowercased() == host.lowercased()
    }

    nonisolated static func isCompanionPageRequest(_ request: String) -> Bool {
        requestTarget(from: request) == "/"
    }

    nonisolated static func isCompanionWebSocketRequest(_ request: String) -> Bool {
        requestTarget(from: request) == "/ws"
    }

    nonisolated static func requestTarget(from request: String) -> String? {
        guard let requestLine = request.components(separatedBy: "\r\n").first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        return String(parts[1])
    }
}

// MARK: - UInt32 Rotate Helper

private extension UInt32 {
    func rotateLeft(_ n: Int) -> UInt32 {
        return (self << n) | (self >> (32 - n))
    }
}
