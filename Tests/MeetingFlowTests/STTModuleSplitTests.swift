import XCTest
@testable import MeetingFlow

/// The modules split out of `STTService`, driven through their seams with no
/// meeting, model or socket.
@MainActor
final class STTModuleSplitTests: XCTestCase {

    // MARK: - Language gate

    private func envelope(_ text: String, language: String) -> TranscriptionEnvelope {
        TranscriptionEnvelope(
            result: TranscriptionResult(text: text, confidence: 0.9, detectedLanguage: language, isFinal: true),
            engine: .nova3
        )
    }

    private func gate(
        meeting: String = "en",
        translate: @escaping ([Float], Bool, AudioSource) async throws -> TranscriptionResult
    ) -> TranscriptLanguageGate {
        TranscriptLanguageGate(translate: translate, configuredLanguage: { meeting })
    }

    private func request(
        _ envelope: TranscriptionEnvelope,
        isFinal: Bool = true,
        pinned: TranscriptionEnvelope? = nil,
        origin: TranscriptLanguagePolicy.Origin = .autoDetecting
    ) -> TranscriptLanguageGate.Request {
        .init(envelope: envelope, samples: [0], isFinal: isFinal, source: .systemAudio, origin: origin, pinnedFallback: pinned)
    }

    func testMeetingLanguagePassesWithoutASecondPass() async {
        let result = await gate { _, _, _ in XCTFail("no translation"); throw CancellationError() }
            .reconcile(request(envelope("Tell me about yourself.", language: "en")))
        XCTAssertEqual(result?.text, "Tell me about yourself.")
    }

    func testAPartialIsNeverWorthATranslationPass() async {
        let pinned = envelope("kept", language: "en")
        let result = await gate { _, _, _ in XCTFail("no translation"); throw CancellationError() }
            .reconcile(request(envelope("Cuéntame sobre tu experiencia profesional.", language: "es"), isFinal: false, pinned: pinned))
        XCTAssertEqual(result?.text, "kept")
    }

    func testAFailedTranslationFallsBackToThePinnedResult() async {
        let pinned = envelope("kept", language: "en")
        let result = await gate { _, _, _ in throw CancellationError() }
            .reconcile(request(envelope("Cuéntame sobre tu experiencia profesional.", language: "es"), pinned: pinned))
        XCTAssertEqual(result?.text, "kept")
    }

    // MARK: - Segment transcriber

    private final class TranscriberHost: SegmentTranscriptionHost {
        var engine: TranscriptionEngine = .nova3
        var isLocalDraftLaneAvailable = true
        var cloudRequests = 0
        func selectedEngine(for source: AudioSource) -> TranscriptionEngine { engine }
        func beginCloudRequest(for source: AudioSource) { cloudRequests += 1 }
        func endCloudRequest(for source: AudioSource) { cloudRequests -= 1 }
    }

    private func result(_ text: String) -> TranscriptionResult {
        TranscriptionResult(text: text, confidence: 0.9, detectedLanguage: "en", isFinal: true)
    }

    private func recognizers(
        batch: String = "batch",
        apple: @escaping () async throws -> TranscriptionEnvelope = { throw URLError(.badURL) }
    ) -> SegmentRecognizers {
        SegmentRecognizers(
            batch: { [text = batch] _, _ in
                TranscriptionResult(text: text, confidence: 0.9, detectedLanguage: "en", isFinal: true)
            },
            whisper: { [weak self] _, _, _ in self?.result("whisper") ?? TranscriptionResult(text: "", confidence: 0, isFinal: true) },
            apple: { _, _, _ in try await apple() },
            loadWhisper: {}
        )
    }

    private let speech = [Float](repeating: 0.2, count: Int(AppConfig.audioSampleRate * 3))

    func testASocketThatIsDownFallsBackToBatchSoTheSegmentIsNotLost() async throws {
        let host = TranscriberHost()
        host.engine = .soniox
        let envelope = try await SegmentTranscriber(host: host, recognizers: recognizers())
            .transcribe(samples: speech, isFinal: true, source: .systemAudio, durationSeconds: 3)
        XCTAssertEqual(envelope?.text, "batch")
        XCTAssertEqual(envelope?.engine, .nova3)
        XCTAssertEqual(host.cloudRequests, 0, "every request is closed")
    }

    func testWhisperStaysOnDevice() async throws {
        let host = TranscriberHost()
        host.engine = .whisper
        let envelope = try await SegmentTranscriber(host: host, recognizers: recognizers())
            .transcribe(samples: speech, isFinal: true, source: .microphone, durationSeconds: 3)
        XCTAssertEqual(envelope?.engine, .whisper)
        XCTAssertEqual(host.cloudRequests, 0)
    }

    func testAFailedDraftLaneIsTurnedOffAndTheSelectedEngineAnswers() async throws {
        let host = TranscriberHost()
        let envelope = try await SegmentTranscriber(host: host, recognizers: recognizers())
            .transcribe(samples: speech, isFinal: false, source: .microphone, durationSeconds: 3)
        XCTAssertFalse(host.isLocalDraftLaneAvailable)
        XCTAssertEqual(envelope?.text, "batch")
    }

    // MARK: - Engine preloader

    private final class FakeHost: EnginePreloadHost {
        var isListening = true
        var preloadEngine: TranscriptionEngine = .whisper
        var preloadsSmartSaver = false
        var isCapturingSpeaker = true
        var lanesAreLive = true
        var retriesFailedWhisperLoad = false
        var isModelLoading = false
        var isLocalDraftLaneAvailable = true
        var steps: [String] = []

        func connectLanes(kind: StreamingLaneEngine.StreamKind) async { steps.append("connect \(kind)") }
        func prepareAppleSpeechLanes(announce: Bool) async { steps.append("apple \(announce)") }
        func refreshLocalDraftLaneAvailability() { steps.append("refresh") }
        func engineIsReady() { steps.append("ready") }
    }

    /// Finishes loading only when told to.
    private actor GatedWhisper: WhisperModelWarming {
        private var gate: CheckedContinuation<Void, Never>?
        private var opened = false
        private(set) var loads = 0

        func isLoaded() -> Bool { false }
        func load(retry: Bool) async {
            loads += 1
            guard !opened else { return }
            await withCheckedContinuation { gate = $0 }
        }
        func open() { opened = true; gate?.resume(); gate = nil }
    }

    private struct LoadedWhisper: WhisperModelWarming {
        func isLoaded() async -> Bool { true }
        func load(retry: Bool) async throws { XCTFail("already loaded") }
    }

    func testSmartSaverOpensTheSpeakerLaneWithoutWaitingForWhisper() async {
        let host = FakeHost()
        host.preloadsSmartSaver = true
        let whisper = GatedWhisper()
        let preload = Task { await EnginePreloader(host: host, whisper: whisper).preload() }
        while !host.steps.contains("connect soniox") { await Task.yield() }
        XCTAssertFalse(host.steps.contains("ready"), "not ready until Whisper has loaded")
        await whisper.open()
        await preload.value
        XCTAssertEqual(host.steps, ["connect soniox", "ready"])
        XCTAssertFalse(host.isModelLoading)
    }

    func testNovaFallsBackToTheAppleLaneWhenTheSocketIsNotLive() async {
        let host = FakeHost()
        host.preloadEngine = .nova3
        host.lanesAreLive = false
        await EnginePreloader(host: host, whisper: LoadedWhisper()).preload()
        XCTAssertEqual(host.steps, ["connect nova3", "apple false", "refresh", "ready"])
        XCTAssertFalse(host.isLocalDraftLaneAvailable)
    }

    func testNothingStartsOnceTheMeetingHasStopped() async {
        let host = FakeHost()
        host.isListening = false
        await EnginePreloader(host: host, whisper: LoadedWhisper()).preload()
        XCTAssertTrue(host.steps.isEmpty)
    }

    // MARK: - Lane suspension

    private final class FakeSocket: SuspendableLaneSocket, @unchecked Sendable {
        var failsResume = false
        func suspend() async {}
        func resume() async throws {
            if failsResume { throw URLError(.cannotConnectToHost) }
        }
    }

    private final class LaneHost: LaneSuspensionHost {
        var lanes = StreamingLaneSet()
        var lanesAreShuttingDown = false
        var engineDetectsEndOfTurn = true
        var preservesConversationContext = false
        var openTurns = Set<AudioSource>()
        var abandoned = false
        let socket = FakeSocket()

        func turnIsOpen(on source: AudioSource) -> Bool { openTurns.contains(source) }
        func laneSocket(for source: AudioSource) -> any SuspendableLaneSocket { socket }
        func abandonLanes() { abandoned = true }
    }

    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000)

    private func liveLanes() -> LaneHost {
        let host = LaneHost()
        host.lanes.begin([.microphone, .systemAudio], at: t0)
        _ = host.lanes.confirm(.microphone)
        _ = host.lanes.confirm(.systemAudio)
        return host
    }

    func testAQuietLaneClosesButOneInATurnStaysOpen() {
        let host = liveLanes()
        host.openTurns = [.systemAudio]
        let controller = LaneSuspensionController(host: host)
        controller.audit(now: t0.addingTimeInterval(AppConfig.fluxIdleSuspendSeconds + 1))
        XCTAssertEqual(host.lanes.suspended, [.microphone])
    }

    func testNothingClosesDuringTeardown() {
        let host = liveLanes()
        host.lanesAreShuttingDown = true
        LaneSuspensionController(host: host).audit(now: t0.addingTimeInterval(AppConfig.fluxIdleSuspendSeconds + 1))
        XCTAssertTrue(host.lanes.suspended.isEmpty)
    }

    func testSonioxKeepsTheSpeakerContextWhileTheCandidateAnswersThenClosesAfterSilence() {
        let host = liveLanes()
        host.preservesConversationContext = true
        _ = host.lanes.hearSpeech(on: .systemAudio, at: t0.addingTimeInterval(6))
        _ = host.lanes.hearSpeech(on: .microphone, at: t0.addingTimeInterval(24))
        let controller = LaneSuspensionController(host: host)
        controller.audit(now: t0.addingTimeInterval(31))
        XCTAssertTrue(host.lanes.suspended.isEmpty, "the follow-up question needs the same Soniox session")
        controller.audit(now: t0.addingTimeInterval(40))
        XCTAssertEqual(host.lanes.suspended, [.microphone, .systemAudio], "genuine conversation silence still stops both meters")
    }

    func testOtherEnginesStillSuspendAnIdleSpeakerLaneDuringTheCandidateAnswer() {
        let host = liveLanes()
        _ = host.lanes.hearSpeech(on: .systemAudio, at: t0.addingTimeInterval(6))
        _ = host.lanes.hearSpeech(on: .microphone, at: t0.addingTimeInterval(24))
        LaneSuspensionController(host: host).audit(now: t0.addingTimeInterval(31))
        XCTAssertEqual(host.lanes.suspended, [.systemAudio])
    }

    func testAFailedResumeAbandonsTheLanes() async {
        let host = liveLanes()
        host.socket.failsResume = true
        let controller = LaneSuspensionController(host: host)
        controller.audit(now: t0.addingTimeInterval(AppConfig.fluxIdleSuspendSeconds + 1))
        controller.resume(.microphone)
        while !host.abandoned { await Task.yield() }
        XCTAssertFalse(host.lanes.resuming.contains(.microphone))
    }
}
