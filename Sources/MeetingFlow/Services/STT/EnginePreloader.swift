import Foundation

/// What the preloader asks of the running service.
@MainActor
protocol EnginePreloadHost: AnyObject {
    var isListening: Bool { get }
    var preloadEngine: TranscriptionEngine { get }
    var preloadsSmartSaver: Bool { get }
    var isCapturingSpeaker: Bool { get }
    var lanesAreLive: Bool { get }
    /// A failed load is retried once by starting a meeting.
    var retriesFailedWhisperLoad: Bool { get }
    var isModelLoading: Bool { get set }
    var isLocalDraftLaneAvailable: Bool { get set }

    func connectLanes(kind: StreamingLaneEngine.StreamKind) async
    func prepareAppleSpeechLanes(announce: Bool) async
    func refreshLocalDraftLaneAvailability()
    /// Transcription is ready: the silence countdown starts now, not at launch.
    func engineIsReady()
}

/// The local Whisper model, as far as warming it up goes.
protocol WhisperModelWarming: Sendable {
    func isLoaded() async -> Bool
    func load(retry: Bool) async throws
}

struct ResolvedWhisperModel: WhisperModelWarming {
    func isLoaded() async -> Bool {
        await WhisperEngine.shared.isLoaded(WhisperModelResolver.resolvedModel())
    }

    func load(retry: Bool) async throws {
        try await WhisperEngine.shared.loadModel(WhisperModelResolver.resolvedModel(), retry: retry)
    }
}

/// Gets the selected STT engine ready before the user speaks.
///
/// **Why this matters**: Without pre-loading, Whisper loads lazily on the
/// FIRST speech segment. That 20–60s blocking window means:
///   1. The first speech is always lost (commit timer fires while model loads).
///   2. `isModelLoading` only appears AFTER the user stops speaking — confusing UX.
@MainActor
struct EnginePreloader {
    private weak var host: (any EnginePreloadHost)?
    private let whisper: any WhisperModelWarming

    init(host: any EnginePreloadHost, whisper: (any WhisperModelWarming)? = nil) {
        self.host = host
        self.whisper = whisper ?? ResolvedWhisperModel()
    }

    private var shouldContinue: Bool {
        host?.isListening == true && !Task.isCancelled
    }

    func preload() async {
        guard shouldContinue, let host else { return }
        let engine = host.preloadEngine
        host.isLocalDraftLaneAvailable = false

        if host.preloadsSmartSaver {
            // The interviewer's lane does not need the microphone's model. It
            // used to wait for it: a cold Whisper load (~28s measured on an M1)
            // pushed the live lane back, and the first question went through
            // the slow batch path. Open it while Whisper loads.
            async let whisperReady: Void = warmWhisperQuietly()
            if host.isCapturingSpeaker {
                // Soniox: 2.4 credits per lane-minute against Nova-3's 9.24,
                // and it keeps foreign speech intact on an English meeting.
                await host.connectLanes(kind: .soniox)
            }
            await whisperReady
            guard shouldContinue else { return }
            host.engineIsReady()
            return
        }

        switch engine {
        case .whisper:
            let alreadyLoaded = await whisper.isLoaded()
            guard shouldContinue else { return }
            guard !alreadyLoaded else {
                AppLogger.stt.info("⚡ Whisper already loaded — skipping pre-load")
                host.engineIsReady()
                return
            }
            AppLogger.stt.info("⏳ Pre-loading Whisper model…")
            host.isModelLoading = true
            do {
                try await whisper.load(retry: host.retriesFailedWhisperLoad)
                host.isModelLoading = false
                guard shouldContinue else { return }
                AppLogger.stt.info("✅ Whisper pre-load complete")
            } catch {
                AppLogger.stt.error("❌ Whisper pre-load failed: \(error.localizedDescription)")
                host.isModelLoading = false
            }
            host.engineIsReady()

        case .appleDictation:
            await host.prepareAppleSpeechLanes(announce: true)
            guard shouldContinue else { return }
            host.engineIsReady()

        case .nova3:
            // Nova-3 now owns the live WebSocket transcript. Keep the Apple
            // lane ready as a bounded fallback if relay admission fails.
            await host.connectLanes(kind: .nova3)
            guard shouldContinue else { return }
            if !host.lanesAreLive {
                await host.prepareAppleSpeechLanes(announce: false)
                guard shouldContinue else { return }
                host.refreshLocalDraftLaneAvailability()
            }
            host.engineIsReady()

        case .deepgramFlux:
            await host.connectLanes(kind: .flux)
            guard shouldContinue else { return }
            host.engineIsReady()

        case .soniox:
            await host.connectLanes(kind: .soniox)
            guard shouldContinue else { return }
            host.engineIsReady()

        case .assemblyAI:
            await host.connectLanes(kind: .assemblyAI)
            guard shouldContinue else { return }
            host.engineIsReady()

        case .assemblyAIEnglish:
            await host.connectLanes(kind: .assemblyAIEnglish)
            guard shouldContinue else { return }
            host.engineIsReady()
        }
    }

    private func warmWhisperQuietly() async {
        guard !(await whisper.isLoaded()) else { return }
        host?.isModelLoading = true
        try? await whisper.load(retry: host?.retriesFailedWhisperLoad ?? false)
        host?.isModelLoading = false
    }
}
