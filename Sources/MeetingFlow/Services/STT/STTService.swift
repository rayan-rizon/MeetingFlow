import Combine
import Foundation
import AVFAudio

// MARK: - AudioSource

/// Identifies which audio pipeline produced a chunk of audio.
/// Used for source-based speaker labeling:
///   - `.microphone` → candidate (your voice)
///   - `.systemAudio` → interviewer (Zoom/Meet speaker output)
public enum AudioSource: String, Sendable {
    case microphone
    case systemAudio
}

// MARK: - STTService

/// Speech-to-Text coordinator with dual-pipeline support:
///
/// **Microphone pipeline**: Candidate's voice → labeled `.candidate`
/// **System audio pipeline**: Speaker's voice from Zoom/Meet → labeled `.speaker`
///
/// **Speaker attribution strategy** (when system audio capture is active):
///
/// 1. **Energy tracking** — Every system audio chunk's RMS energy is tracked in
///    real-time (no VAD delay). When system audio has energy, we know the speaker
///    is currently speaking through the system speakers.
///
/// 2. **Mic suppression** — While system audio has energy, the microphone pipeline
///    is suppressed because any mic audio is speaker bleed-through (the speaker's
///    voice picked up by the Mac mic). The system audio pipeline handles transcription.
///
/// 3. **Fallback re-labeling** — If a mic transcription slips through during active
///    system audio, it is re-labeled as `.speaker` instead of `.candidate`.
///
/// 4. **Text de-duplication** — Prevents duplicate entries when both pipelines
///    produce transcriptions for the same speech.
@MainActor
public final class STTService: ObservableObject {

    // MARK: - Published State

    @Published public private(set) var isListening       = false
    /// When the current listening session began, or nil when idle.
    @Published public private(set) var listeningStartedAt: Date?
    @Published public var errorMessage: String?          = nil
    @Published public var warningMessage: String?       = nil
    @Published public internal(set) var partialTranscript = ""
    @Published public internal(set) var speakerPartialTranscript = ""
    @Published public private(set) var currentLanguage   = "en"
    @Published public private(set) var isSpeechDetected  = false
    @Published public private(set) var isModelLoading      = false
    @Published public internal(set) var isCloudTranscribing = false
    @Published public internal(set) var isMicCloudTranscribing = false
    @Published public internal(set) var isSystemCloudTranscribing = false
    @Published public private(set) var isMicTranscribing = false
    @Published public private(set) var isSystemTranscribing = false
    @Published public private(set) var systemAudioLevel: Float = 0.0
    /// Real-time RMS energy of the microphone, updated every audio chunk.
    /// Drives the live audio level bars in the candidate transcript bubble.
    @Published public private(set) var micLevel: Float = 0.0
    /// True when the system audio pipeline has active VAD speech or energy within the 2s window.
    /// Allows the speaker bubble to appear before the first partial word arrives.
    @Published public private(set) var isSpeakerSpeechActive: Bool = false
    /// True when the candidate bubble should be hidden because live mic text is judged
    /// to be speaker bleed-through while the speaker currently has priority.
    @Published public private(set) var isCandidateLiveTranscriptSuppressed: Bool = false
    /// True while a microphone final is waiting for the system-audio pipeline to
    /// prove whether it is the local candidate or speaker bleed-through. The UI
    /// must not render unresolved text in the candidate lane.
    @Published public private(set) var isCandidateAttributionPending: Bool = false
    
    /// Timestamp of the last successful transcription turn commit.
    /// Used by the UI to bridge the 'flicker' gap during history hand-off.
    @Published public private(set) var lastMicCommitTime: Date = .distantPast
    @Published public private(set) var lastSpeakerCommitTime: Date = .distantPast
    
    /// Current state of the candidate's speech delivery (pace and tone).
    public enum DeliveryState: String, Sendable {
        case good
        case tooFast
        case monotone
    }
    @Published public internal(set) var voiceDeliveryState: DeliveryState = .good

    // MARK: - Per-Source Turn Assembly

    var micTurn = TurnAssembly(source: .microphone)
    var systemTurn = TurnAssembly(source: .systemAudio)

    /// Confirmed text from completed VAD segments in the current speaking turn.
    /// Accumulates across pauses until the turn commit timer fires.
    private var confirmedMicTranscript: String {
        get { micTurn.confirmedText }
        set { micTurn.confirmedText = newValue }
    }

    var confirmedSpeakerTranscript: String {
        get { systemTurn.confirmedText }
        set { systemTurn.confirmedText = newValue }
    }

    /// Timer that commits the accumulated turn after a silence period.
    /// If speech resumes before it fires, the turn continues.
    private var turnCommitTask: Task<Void, Never>?
    private var speakerTurnCommitTask: Task<Void, Never>?
    private var candidateAttributionDeferralStartedAt: Date?

    /// When the last speech segment ended (for continuation detection).
    /// If new speech starts within `continuationWindow` of the last segment end,
    /// it's treated as a continuation of the same turn (no transcript reset).
    private var lastMicSpeechEndTime: Date?
    private var lastSpeakerSpeechEndTime: Date?

    /// Window within which new speech is considered a continuation of the previous turn.
    private let continuationWindow: TimeInterval = 5.0

    /// Whether the system audio service has been started by AppDelegate.
    @Published public private(set) var isSystemAudioServiceRunning = false
    
    /// True if > 30 seconds have passed since the last detected speech.
    @Published public internal(set) var isProlongedSilence = false

    // MARK: - Diagnostics

    /// Total system audio chunks received (for debugging).
    @Published public private(set) var totalSystemAudioChunks: Int = 0
    /// Diagnostic status string visible in UI.
    @Published public private(set) var systemAudioDiagnostic: String = "Not started"

    // MARK: - System Audio Energy Tracking (Fast Lane)

    /// When the system audio pipeline last had a chunk with non-trivial energy.
    /// Updated on EVERY system audio chunk — no VAD delay.
    /// This is the primary signal for "the speaker is currently speaking."
    private var lastSystemAudioEnergyTime: Date?

    /// Minimum RMS energy to consider system audio "active" (not silence/noise).
    /// Calibrated to sit above fan/AC noise floor while catching quiet speech.
    /// See AppConfig.systemAudioEnergyThreshold for the tuning rationale.
    private let systemAudioEnergyThreshold: Float = AppConfig.systemAudioEnergyThreshold

    /// How long after the last energetic system audio chunk we consider
    /// the speaker as "still speaking" (covers natural word pauses).
    private let systemAudioActiveWindow: TimeInterval = 2.0

    /// Narrower attribution window used to decide whether mic text is bleed-through.
    private let systemAudioAttributionWindow: TimeInterval = 0.45

    /// Whether system audio is currently playing (speaker is speaking).
    /// Based on raw energy tracking — fires within milliseconds, no VAD delay.
    var isSystemAudioPlayingNow: Bool {
        guard isSystemAudioServiceRunning,
              let lastEnergy = lastSystemAudioEnergyTime else { return false }
        return Date().timeIntervalSince(lastEnergy) < systemAudioActiveWindow
    }

    var isSystemAudioRecentlyActiveForAttribution: Bool {
        guard isSystemAudioServiceRunning,
              let lastEnergy = lastSystemAudioEnergyTime else { return false }
        return Date().timeIntervalSince(lastEnergy) < systemAudioAttributionWindow
    }

    /// Shorter active window used specifically for mic suppression decisions.
    /// Releases suppression faster (0.8s vs 2.0s) so the candidate can respond
    /// promptly after the speaker stops. The full 2.0s window remains for
    /// speaker bubble visibility where lingering is desirable.
    private var isSystemAudioPlayingNowForSuppression: Bool {
        guard isSystemAudioServiceRunning,
              let lastEnergy = lastSystemAudioEnergyTime else { return false }
        return Date().timeIntervalSince(lastEnergy) < AppConfig.systemAudioActiveWindowForSuppression
    }

    // MARK: - Simultaneous Speech — Grace Period

    /// Consecutive system audio chunks above the energy threshold.
    /// Mic flush is deferred until this reaches `AppConfig.systemAudioFlushGraceChunks`.
    /// Prevents a single cough or breath from wiping the candidate's in-progress speech.
    private var systemAudioConsecutiveActiveChunks: Int = 0

    // MARK: - System Audio Flow Tracking (VAD-based)

    /// When the system audio pipeline last detected VAD speech.
    private var lastSystemAudioSpeechTime: Date?

    /// How long system audio "flow" is considered active after last speech (seconds).
    private let systemAudioFlowTimeout: TimeInterval = 10.0

    /// Whether system audio is actually flowing (chunks with speech arrived recently).
    var isSystemAudioFlowing: Bool {
        guard let lastSpeech = lastSystemAudioSpeechTime else { return false }
        return Date().timeIntervalSince(lastSpeech) < systemAudioFlowTimeout
    }

    // MARK: - Text De-duplication

    /// Last final transcription from each pipeline (for cross-pipeline de-dup).
    private var lastSystemAudioTranscription: (text: String, time: Date)?
    private var lastMicTranscription: (text: String, time: Date)?
    
    /// Throttling for high-frequency Apple Speech partial updates (jitter prevention).
    private var lastApplePartialUpdateTime: [AudioSource: Date] = [:]
    private let applePartialThrottleInterval: TimeInterval = 0.166 // ~6Hz updates

    private var isReconcilingCandidateLiveTranscript = false

    /// Window for text-similarity de-duplication.
    private let textDeduplicationWindow: TimeInterval = 8.0

    /// Minimum word overlap to consider two transcriptions as duplicates.
    private let textSimilarityThreshold: Double = 0.50

    // MARK: - Voice Analysis State
    var pitchHistory: [Float] = []
    var lastWPM: Double = 0.0

    // MARK: - System Audio Mode Control

    /// Called by AppDelegate after SystemAudioCaptureService successfully starts (or fails).
    /// Clears a speaker-capture warning once the underlying problem is resolved.
    public func clearSystemAudioWarning() {
        guard warningMessage != nil else { return }
        warningMessage = nil
    }

    public func activateSystemAudioMode(error: String? = nil) {
        if let error = error {
            isSystemAudioServiceRunning = false
            systemAudioDiagnostic = "Failed: \(error)"
            AppLogger.stt.error("🔊 System audio service FAILED — \(error)")
            // A missing Screen Recording grant gets its own banner with a button
            // that opens the right System Settings pane. Setting a second, generic
            // warning here would stack an unactionable message on top of it.
            if isListening, SystemAudioStatus.shared.state != .permissionRequired {
                warningMessage = "⚠️ System Audio Capture Failed: \(error)"
            }
            return
        }

        guard !isSystemAudioServiceRunning else { return }
        isSystemAudioServiceRunning = true
        warningMessage = nil // Clear "No System Audio" warning when it's activated
        systemAudioDiagnostic = "Active — waiting for audio"
        reconcileCandidateLiveTranscriptSuppression()
        AppLogger.stt.info("🔊 System audio service STARTED — isSystemAudioServiceRunning=\(self.isSystemAudioServiceRunning)")
    }

    /// Called by AppDelegate when SystemAudioCaptureService stops.
    public func deactivateSystemAudioMode() {
        guard isSystemAudioServiceRunning else { return }
        isSystemAudioServiceRunning = false
        
        // Restore warning message if we're still listening (meeting active)
        if isListening {
            warningMessage = "⚠️ No System Audio — enable in Settings to capture Speaker."
        }
        
        lastSystemAudioSpeechTime = nil
        lastSystemAudioEnergyTime = nil
        isSpeakerSpeechActive = false
        systemAudioConsecutiveActiveChunks = 0
        lastSystemAudioTranscription = nil
        lastMicTranscription = nil
        systemPipeline.reset()
        systemTurn.reset()
        isCandidateLiveTranscriptSuppressed = false
        isCandidateAttributionPending = false
        AppLogger.stt.info("⚠️ System audio service STOPPED — mic-only mode")
    }

    // MARK: - Per-Source Pipeline State (reference type to avoid copying large speechFrames arrays)

    var micPipeline = STTPipelineState()
    /// System audio pipeline uses a lower VAD threshold + longer hangover:
    /// loopback audio is quieter than mic input and has codec/network gaps.
    var systemPipeline = STTPipelineState(vad: VADProcessor(
        energyThreshold: AppConfig.systemAudioVadThreshold,
        silenceHangoverMs: AppConfig.systemAudioVadHangoverMs
    ))

    // MARK: - Silence Coach
    var silenceTimerTask: Task<Void, Never>?
    var lastSpeechEndTime: Date?

    // MARK: - Private

    private var cancellables = Set<AnyCancellable>()

    // MARK: - Singleton

    public static let shared = STTService()
    private init() {}

    // MARK: - Lifecycle

    public func startListening() {
        guard !isListening else { return }
        isListening = true
        // Single source of truth for "when did this meeting start". The control
        // bar used to hold this in view state, so a session started from the menu
        // bar had no elapsed time and reported a duration of zero.
        listeningStartedAt = Date()
        micPipeline.reset()
        systemPipeline.reset()
        totalSystemAudioChunks = 0
        partialTranscript = ""
        speakerPartialTranscript = ""
        errorMessage = nil
        warningMessage = nil
        micTurn.reset()
        systemTurn.reset()
        cancelTurnCommitTimers()
        isSpeechDetected  = false
        refreshCloudTranscribing()
        micLevel = 0.0
        isSpeakerSpeechActive = false
        isCandidateLiveTranscriptSuppressed = false
        isCandidateAttributionPending = false
        systemAudioConsecutiveActiveChunks = 0
        lastMicSpeechEndTime = nil
        lastSpeakerSpeechEndTime = nil
        lastApplePartialUpdateTime.removeAll()

        if !isSystemAudioServiceRunning {
            warningMessage = "Speaker capture is off. Microphone text is not attributed to you or the speaker; turn on System Audio for speaker transcripts and AI answers."
        }

        // Subscribe to microphone audio
        EventBus.shared.subscribeToAudioChunks { [weak self] chunk in
            guard let self else { return }
            // RMS stays off the main thread; serial EventBus delivery and serial
            // main-queue handoff preserve capture order through the stateful VAD.
            // Precompute RMS here so it never runs on the @MainActor thread.
            let precomputedRMS = STTService.computeRMS(.init(samples: chunk.samples))
            DispatchQueue.main.async { [weak self] in
                self?.handleAudioChunk(chunk, precomputedRMS: precomputedRMS, source: .microphone)
            }
        }
        .store(in: &cancellables)

        // Subscribe to system audio (interviewer via ScreenCaptureKit)
        EventBus.shared.subscribeToSystemAudioChunks { [weak self] chunk in
            guard let self else { return }
            // System chunks use an independent serial source queue, so mic work
            // cannot delay them while each source remains strictly ordered.
            // Precompute RMS here so it never runs on the @MainActor thread.
            let precomputedRMS = STTService.computeRMS(.init(samples: chunk.samples))
            DispatchQueue.main.async { [weak self] in
                self?.handleAudioChunk(chunk, precomputedRMS: precomputedRMS, source: .systemAudio)
            }
        }
        .store(in: &cancellables)

        // Subscribe to pitch for Monotone detection
        EventBus.shared.subscribe { [weak self] event in
            if case .audioPitchReady(let pitch) = event {
                Task { @MainActor in self?.handlePitchUpdate(pitch) }
            } else if case .audioLevel(let rms) = event {
                Task { @MainActor in self?.micLevel = rms }
            }
        }
        .store(in: &cancellables)

        AppLogger.stt.info("✅ STTService: started listening (mic + system audio) — isSystemAudioServiceRunning=\(self.isSystemAudioServiceRunning)")
        
        startSilenceTimer()
        
        // ── Pre-load the selected engine in background ────────────────────
        // Without pre-loading, Whisper loads lazily on the FIRST speech segment
        // (blocking transcription for 20-60s). Pre-loading ensures the engine is
        // warm before the user speaks, and resets the silence clock after load.
        Task { [weak self] in
            await self?.preloadCurrentEngine()
        }
    }

    public func stopListening() {
        guard isListening else { return }
        
        // Commit any accumulated transcript before stopping
        commitPendingTurn(source: .systemAudio, allowAttributionDeferral: false)
        commitPendingTurn(source: .microphone, allowAttributionDeferral: false)
        
        isListening      = false
        listeningStartedAt = nil
        isSpeechDetected = false
        micLevel = 0.0
        isSpeakerSpeechActive = false
        isCandidateLiveTranscriptSuppressed = false
        systemAudioConsecutiveActiveChunks = 0
        cancellables.removeAll()
        micPipeline.reset()
        systemPipeline.reset()
        micTurn.reset()
        systemTurn.reset()
        lastSystemAudioSpeechTime = nil
        lastSystemAudioEnergyTime = nil
        lastSystemAudioTranscription = nil
        lastMicTranscription = nil
        partialTranscript = ""
        speakerPartialTranscript = ""
        cancelTurnCommitTimers()
        systemAudioLevel = 0.0
        lastMicSpeechEndTime = nil
        lastSpeakerSpeechEndTime = nil
        candidateAttributionDeferralStartedAt = nil
        isCandidateAttributionPending = false
        refreshCloudTranscribing()
        stopSilenceTimer()
        AppLogger.stt.info("STTService: stopped listening")
        
        Task {
            await SubscriptionService.shared.refresh()
        }
    }

    // MARK: - Engine Pre-loading
    
    /// Pre-loads the currently selected STT engine before the user speaks.
    /// Called in background from `startListening()`.
    ///
    /// **Why this matters**: Without pre-loading, Whisper loads lazily on the
    /// FIRST speech segment. That 20–60s blocking window means:
    ///   1. The first speech is always lost (commit timer fires while model loads).
    ///   2. `isModelLoading` only appears AFTER the user stops speaking — confusing UX.
    ///
    /// After loading, `lastSpeechEndTime` is reset so the silence countdown starts
    /// from when transcription is actually ready, not from app launch.
    private func preloadCurrentEngine() async {
        let engine = currentTranscriptionEngine()
        
        switch engine {
        case .whisper:
            let alreadyLoaded = await WhisperEngine.shared.isLoaded
            guard !alreadyLoaded else {
                AppLogger.stt.info("⚡ Whisper already loaded — skipping pre-load")
                lastSpeechEndTime = Date()
                return
            }
            AppLogger.stt.info("⏳ Pre-loading Whisper model…")
            isModelLoading = true
            do {
                try await WhisperEngine.shared.loadModel(WhisperModelResolver.resolvedModel())
                AppLogger.stt.info("✅ Whisper pre-load complete")
            } catch {
                AppLogger.stt.error("❌ Whisper pre-load failed: \(error.localizedDescription)")
            }
            isModelLoading = false
            // Reset silence clock — countdown starts from NOW (model ready)
            lastSpeechEndTime = Date()
            
        case .appleDictation:
            let alreadyLoaded = await AppleSpeechEngine.shared.isLoaded
            guard !alreadyLoaded else {
                lastSpeechEndTime = Date()
                return
            }
            AppLogger.stt.info("⏳ Pre-requesting Apple Speech permissions…")
            isModelLoading = true
            try? await AppleSpeechEngine.shared.loadModel()
            isModelLoading = false
            lastSpeechEndTime = Date()
            
        case .gpt4oMiniTranscribe:
            // Cloud finals use local Whisper for live partials and as a recovery
            // path when the proxy is unavailable. Warm it before speech begins.
            let alreadyLoaded = await WhisperEngine.shared.isLoaded
            if !alreadyLoaded {
                AppLogger.stt.info("⏳ Pre-loading local Whisper fallback for cloud STT…")
                isModelLoading = true
                do {
                    try await WhisperEngine.shared.loadModel(WhisperModelResolver.resolvedModel())
                    AppLogger.stt.info("✅ Local Whisper fallback ready")
                } catch {
                    AppLogger.stt.warning("⚠️ Local Whisper fallback pre-load failed: \(error.localizedDescription)")
                }
                isModelLoading = false
            }
            lastSpeechEndTime = Date()
        }
    }

    private func handleVADSpeechStart(pipeline: STTPipelineState, turn: TurnAssembly, source: AudioSource) {
        let srcName = source == .microphone ? "🎤 Mic" : "🔊 System"
        AppLogger.stt.debug("\(srcName): Speech START (chunk #\(pipeline.chunkCount))")
        pipeline.speechStartTime = Date()
        pipeline.partialPeakLength = 0
        pipeline.beginSegment()
        turn.segmentID += 1
        // Preserve the first audio timestamp across short pauses. Cloud/system
        // finals may complete out of order, but the transcript must follow when
        // each person actually spoke rather than when recognition finished.
        if turn.startedAt == nil {
            turn.startedAt = Date()
            if source == .microphone {
                // Use the narrow raw-energy window, not the longer speaker-bubble
                // hangover or cloud-processing state. Otherwise a candidate who
                // answers immediately after the speaker stops is mislabeled.
                turn.startedDuringSystemAudioActivity =
                    isSystemAudioRecentlyActiveForAttribution
            }
        }
        turn.finalState = .streaming

        if source == .microphone {
            turn.speakerOverride = nil
            turnCommitTask?.cancel()
            turnCommitTask = nil
        } else {
            speakerTurnCommitTask?.cancel()
            speakerTurnCommitTask = nil
        }
    }

    // MARK: - Audio Chunk Processing

    private func handleAudioChunk(_ chunk: AudioChunk, precomputedRMS: Float = -1.0, source: AudioSource) {
        if source == .systemAudio {
            processSystemAudioEnergy(from: chunk, precomputedRMS: precomputedRMS)
        }

        if shouldDropMicrophoneChunk(chunk, precomputedRMS: precomputedRMS, source: source) {
            return
        }

        let pipeline = source == .microphone ? micPipeline : systemPipeline
        let turn = turnAssembly(for: source)

        let decision = pipeline.vad.process(chunk)
        pipeline.chunkCount += 1
        handleVADDecision(decision, source: source)

        if decision.isSpeech {
            handleSpeechChunk(chunk, pipeline: pipeline, turn: turn, source: source)
        } else if !pipeline.speechFrames.isEmpty {
            finishSpeechSegment(pipeline: pipeline, turn: turn, source: source)
        } else {
            markSpeechInactive(pipeline: pipeline, source: source)
        }

        finalizeChunkState(pipeline: pipeline, source: source)
    }

    private func shouldDropMicrophoneChunk(
        _ chunk: AudioChunk,
        precomputedRMS: Float,
        source: AudioSource
    ) -> Bool {
        guard source == .microphone else { return false }

        let micRMS = precomputedRMS >= 0 ? precomputedRMS : Self.computeRMS(.init(samples: chunk.samples))
        micLevel = micRMS
        return shouldDropMicrophoneChunkDuringSystemAudio(micRMS: micRMS)
    }

    private func handleVADDecision(_ decision: VADDecision, source: AudioSource) {
        if source == .microphone, let event = decision.event {
            EventBus.shared.publish(event)
        }

        if source == .systemAudio && decision.isSpeech {
            lastSystemAudioSpeechTime = Date()
        }
    }

    private func handleSpeechChunk(
        _ chunk: AudioChunk,
        pipeline: STTPipelineState,
        turn: TurnAssembly,
        source: AudioSource
    ) {
        if !pipeline.isSpeechDetected {
            handleVADSpeechStart(pipeline: pipeline, turn: turn, source: source)
        }

        pipeline.isSpeechDetected = true
        pipeline.speechFrames.append(contentsOf: chunk.samples)

        if source == .microphone {
            isSpeechDetected = true
        }

        scheduleStreamingPartialIfNeeded(for: source)
        let maxSamples = Int(AppConfig.maxWhisperContextSeconds * AppConfig.audioSampleRate)
        pipeline.trimSpeechFrames(maxSamples: maxSamples)
    }

    private func finishSpeechSegment(pipeline: STTPipelineState, turn: TurnAssembly, source: AudioSource) {
        let durationSec = Double(pipeline.speechFrames.count) / AppConfig.audioSampleRate
        let srcName = source == .microphone ? "🎤 Mic" : "🔊 System"
        AppLogger.stt.debug("\(srcName): Speech END — \(String(format: "%.2f", durationSec))s → Whisper")

        markSpeechSegmentEnded(pipeline: pipeline, source: source)

        let finalSamples = pipeline.speechFrames
        pipeline.speechFrames.removeAll()
        pipeline.lastTranscribedFrameCount = 0
        // The final covers the whole segment, so the segment's rolling-window
        // bookkeeping retires with it.
        pipeline.beginSegment()
        turn.lastSegmentRMS = Self.computeRMS(.init(samples: finalSamples))
        turn.finalState = .transcribingFinal

        pipeline.partialProcessingTask?.cancel()
        pipeline.partialProcessingTask = nil

        pipeline.transcriptionGeneration += 1
        let generation = pipeline.transcriptionGeneration
        let capturedSource = source

        beginCloudRequestIfNeeded(samples: finalSamples, source: capturedSource)
        startFinalTranscriptionTask(
            samples: finalSamples,
            pipeline: pipeline,
            source: capturedSource,
            generation: generation
        )
        scheduleTurnCommit(source: source)
    }

    private func markSpeechSegmentEnded(pipeline: STTPipelineState, source: AudioSource) {
        pipeline.isSpeechDetected = false
        pipeline.speechStartTime = nil

        if source == .microphone {
            isSpeechDetected = false
            lastMicSpeechEndTime = Date()
            resetVoiceAnalysisAfterMicSegment()
        } else {
            lastSpeakerSpeechEndTime = Date()
        }
    }

    private func resetVoiceAnalysisAfterMicSegment() {
        pitchHistory.removeAll()
        lastWPM = 0.0
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self = self, !self.isSpeechDetected else { return }
            self.voiceDeliveryState = .good
        }
    }

    private func beginCloudRequestIfNeeded(samples: [Float], source: AudioSource) {
        guard currentTranscriptionEngine() == .gpt4oMiniTranscribe else { return }

        let segmentDuration = Double(samples.count) / AppConfig.audioSampleRate
        let segmentRMS = Self.computeRMS(.init(samples: samples))
        guard Self.shouldRequestCloudTranscription(.init(
            durationSeconds: segmentDuration,
            rms: segmentRMS,
            isFinal: true
        )) else { return }

        beginCloudRequest(for: source)
    }

    private func startFinalTranscriptionTask(
        samples: [Float],
        pipeline: STTPipelineState,
        source: AudioSource,
        generation: Int
    ) {
        let previousTask = pipeline.latestFinalProcessingTask
        let task = Task { @MainActor [weak self] in
            await previousTask?.value
            guard let self else { return }

            if !Task.isCancelled {
                await self.transcribe(samples: samples, isFinal: true, source: source, generation: generation)
            }
            self.finalizeTranscriptionTask(source: source, generation: generation)
        }
        pipeline.finalProcessingTasks[generation] = task
        pipeline.latestFinalProcessingTask = task
        pipeline.latestFinalGeneration = generation
        setTranscribingFlag(true, for: source)
    }

    private func markSpeechInactive(pipeline: STTPipelineState, source: AudioSource) {
        pipeline.isSpeechDetected = false
        if source == .microphone {
            isSpeechDetected = false
        }
    }

    private func finalizeChunkState(pipeline: STTPipelineState, source: AudioSource) {
        if pipeline.isSpeechDetected || isSystemAudioPlayingNow {
            lastSpeechEndTime = Date()
            if isProlongedSilence { isProlongedSilence = false }
        }

        if source == .systemAudio {
            syncSpeakerSpeechActive()
        }

        reconcileCandidateLiveTranscriptSuppression()
    }

    private func finalizeTranscriptionTask(source: AudioSource, generation: Int) {
        if source == .microphone {
            finalizeMicTranscriptionTask(generation: generation)
        } else {
            finalizeSystemTranscriptionTask(generation: generation)
        }
        endCloudRequest(for: source)
    }

    private func finalizeMicTranscriptionTask(generation: Int) {
        micPipeline.finalProcessingTasks[generation] = nil
        if micPipeline.latestFinalGeneration == generation {
            micPipeline.latestFinalProcessingTask = nil
            micPipeline.latestFinalGeneration = nil
        }
        isMicTranscribing = !micPipeline.finalProcessingTasks.isEmpty
        finishDeferredCommitIfReady(source: .microphone)
    }

    private func finalizeSystemTranscriptionTask(generation: Int) {
        systemPipeline.finalProcessingTasks[generation] = nil
        if systemPipeline.latestFinalGeneration == generation {
            systemPipeline.latestFinalProcessingTask = nil
            systemPipeline.latestFinalGeneration = nil
        }
        isSystemTranscribing = !systemPipeline.finalProcessingTasks.isEmpty
        finishDeferredCommitIfReady(source: .systemAudio)
    }

    private func finishDeferredCommitIfReady(source: AudioSource) {
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        let turn = turnAssembly(for: source)
        let context = TurnCommitContext(
            isSpeechActive: pipeline.isSpeechDetected,
            pendingFinalCount: pipeline.finalProcessingTasks.count,
            hasConfirmedText: turn.hasConfirmedText,
            isDeferred: turn.commitDeferredUntilFinalsComplete
        )
        guard context.isDeferred else { return }
        guard !Self.shouldDeferTurnCommit(context) else { return }

        turn.commitDeferredUntilFinalsComplete = false
        guard Self.shouldCommitDeferredTurn(context) else {
            let label = source == .microphone ? "Mic" : "Speaker"
            AppLogger.stt.warning("⚠️ \(label): final transcription completed without usable text")
            return
        }

        let label = source == .microphone ? "Mic" : "Speaker"
        AppLogger.stt.info("⚡ \(label): all queued final segments completed — committing turn")
        commitPendingTurn(source: source)
    }

    private func setTranscribingFlag(_ value: Bool, for source: AudioSource) {
        if source == .microphone {
            isMicTranscribing = value
        } else {
            isSystemTranscribing = value
        }
    }

    private func processSystemAudioEnergy(from chunk: AudioChunk, precomputedRMS: Float) {
        totalSystemAudioChunks += 1
        let chunkRMS = precomputedRMS >= 0 ? precomputedRMS : Self.computeRMS(.init(samples: chunk.samples))

        logSystemAudioChunkIfNeeded(chunkRMS)
        systemAudioLevel = chunkRMS
        EventBus.shared.publish(.systemAudioLevel(rms: chunkRMS))
        updateSystemAudioActiveState(chunkRMS: chunkRMS)
        syncSpeakerSpeechActive()
    }

    private func logSystemAudioChunkIfNeeded(_ chunkRMS: Float) {
        if totalSystemAudioChunks <= 20 || totalSystemAudioChunks % 50 == 0 {
            AppLogger.stt.info("🔊 SYS AUDIO CHUNK #\(self.totalSystemAudioChunks) — RMS=\(String(format: "%.6f", chunkRMS)) threshold=\(String(format: "%.6f", self.systemAudioEnergyThreshold)) isAbove=\(chunkRMS > self.systemAudioEnergyThreshold)")
        }
    }

    private func updateSystemAudioActiveState(chunkRMS: Float) {
        guard chunkRMS > systemAudioEnergyThreshold else {
            updateSystemAudioInactiveDiagnostic()
            return
        }

        updateSystemAudioEnergyDetected(chunkRMS)
    }

    private func updateSystemAudioEnergyDetected(_ chunkRMS: Float) {
        let wasPlaying = isSystemAudioPlayingNow
        lastSystemAudioEnergyTime = Date()
        systemAudioConsecutiveActiveChunks += 1
        systemAudioDiagnostic = "🟢 Energy detected (RMS=\(String(format: "%.4f", chunkRMS)))"

        if !wasPlaying {
            AppLogger.stt.info("🔊 System audio ENERGY detected (RMS=\(String(format: "%.4f", chunkRMS))) — mic suppression ACTIVE")
        }
    }

    private func updateSystemAudioInactiveDiagnostic() {
        systemAudioConsecutiveActiveChunks = 0
        if totalSystemAudioChunks <= 5 {
            systemAudioDiagnostic = "Chunks flowing (\(totalSystemAudioChunks)) — no energy yet"
        }
    }

    /// Decide whether to drop a mic chunk as speaker bleed-through.
    ///
    /// AUDIO IS NEVER DESTROYED LIGHTLY: dropping chunks (or flushing accumulated
    /// frames) permanently loses candidate speech — the old raw-energy gate meant
    /// ANY system sound (music, notification dings, Zoom comfort noise) silenced
    /// the mic pipeline entirely ("doesn't transcribe at all"). Now we require:
    ///   1. The system pipeline's VAD to be actively detecting SPEECH (not just energy), AND
    ///   2. The mic to NOT be dominant (candidate deliberately talking over), AND
    ///   3. No candidate speech already in progress (never wipe mid-sentence).
    /// Everything else flows through: transcription + text-dedup + relabeling
    /// handle residual bleed-through reversibly downstream.
    private func shouldDropMicrophoneChunkDuringSystemAudio(micRMS: Float) -> Bool {
        guard isSystemAudioServiceRunning,
              systemPipeline.isSpeechDetected,
              isSystemAudioPlayingNow else { return false }

        let micIsDeliberatelySpeaking = Self.isMicDominantForSpeakerPriority(.init(
            micLevel: micRMS,
            systemAudioLevel: systemAudioLevel
        ))
        guard !micIsDeliberatelySpeaking else { return false }

        // Candidate mid-sentence? Keep collecting — dedup handles overlap later.
        let micHasSpeechInProgress = micPipeline.isSpeechDetected || !micPipeline.speechFrames.isEmpty
        guard !micHasSpeechInProgress else { return false }

        reconcileCandidateLiveTranscriptSuppression()
        return true
    }

    private func syncSpeakerSpeechActive() {
        let isActive = systemPipeline.isSpeechDetected ||
            isSystemAudioPlayingNow ||
            isSystemCloudTranscribing ||
            isSystemTranscribing ||
            !speakerPartialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if isSpeakerSpeechActive != isActive {
            isSpeakerSpeechActive = isActive
        }
    }

    // MARK: - Transcription

    /// - Parameter generation: The transcription generation counter at the time this task was created.
    ///   For partials, if the current pipeline generation has advanced past this value by the time
    ///   the result arrives, the result is discarded (stale). Finals are always applied.
    private func transcribe(samples: [Float], isFinal: Bool, source: AudioSource, generation: Int = 0) async {
        let durationSeconds = Double(samples.count) / AppConfig.audioSampleRate
        guard Self.shouldAttemptTranscription(.init(seconds: durationSeconds)) else { return }

        let srcName = source == .microphone ? "🎤" : "🔊"
        let turn = turnAssembly(for: source)

        AppLogger.stt.info("\(srcName) Transcribing \(String(format: "%.2f", durationSeconds), privacy: .public)s…")

        do {
            guard let rawEnvelope = try await transcriptionEnvelope(
                samples: samples,
                isFinal: isFinal,
                source: source,
                durationSeconds: durationSeconds
            ) else {
                return
            }

            // Last gate before anything reaches the transcript. The local
            // decoder is pinned to the meeting language, so text in another
            // script coming back from it is a hallucination — the classic
            // Whisper near-silence artifact — and must not be shown.
            guard let envelope = await reconcileLanguage(
                of: rawEnvelope,
                samples: samples,
                isFinal: isFinal,
                source: source,
                origin: rawEnvelope.engine == .whisper ? .pinnedLocal : .autoDetecting,
                pinnedFallback: nil
            ) else {
                return
            }

            AppLogger.stt.info("📝 \(srcName) Transcribed \(envelope.text.count, privacy: .public) chars conf=\(envelope.confidence, privacy: .public)")

            guard !Task.isCancelled else { return }
            guard shouldApplyTranscriptionResult(isFinal: isFinal, source: source, generation: generation),
                  let processedText = processedTranscriptionText(from: envelope) else {
                return
            }

            let appliedFinal = applyTranscriptionResult(TranscriptionApplication(
                text: processedText,
                envelope: envelope,
                isFinal: isFinal,
                source: source,
                turn: turn
            ))
            guard appliedFinal else { return }
            guard recordFinalTranscriptionForDeduplication(processedText, source: source) else { return }

            AppLogger.stt.info("📝 \(srcName) Segment appended to accumulated transcript (\(source == .microphone ? self.confirmedMicTranscript.count : self.confirmedSpeakerTranscript.count) chars total)")

        } catch is CancellationError {
            // A superseded partial must leave the visible transcript completely
            // alone. Writing `confirmedText` back here blanked the live row
            // whenever the first partial of a turn was cancelled — the words the
            // user had just seen were replaced by an empty string, and the row
            // stayed frozen until the final landed.
            guard isFinal else { return }
            guard !turn.confirmedText.isEmpty else { return }
            setPartialTranscript(turn.confirmedText, for: source)
        } catch {
            AppLogger.stt.error("❌ STTService error: \(error.localizedDescription, privacy: .public)")
            AppLogger.logError(error, context: "STTService.transcribe", logger: AppLogger.stt)
            let appError = error as? AppError ?? .transcriptionFailed(reason: error.localizedDescription)
            EventBus.shared.publish(.errorOccurred(appError))

            // Only a failed *final* is worth interrupting the live row for. A
            // failed partial is retried within ~0.3s, so flashing a warning and
            // then blanking the bubble is pure flicker.
            guard isFinal else { return }

            let fallback = turn.confirmedText
            setPartialTranscript(
                fallback.isEmpty ? "⚠️ \(appError.localizedDescription)" : fallback + " ⚠️",
                for: source
            )
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if !Task.isCancelled {
                setPartialTranscript(turn.confirmedText, for: source)
            }
        }
    }

    private struct TranscriptionApplication {
        let text: String
        let envelope: TranscriptionEnvelope
        let isFinal: Bool
        let source: AudioSource
        let turn: TurnAssembly
    }

    private func shouldApplyTranscriptionResult(isFinal: Bool, source: AudioSource, generation: Int) -> Bool {
        guard !isFinal else { return true }

        let currentGen = source == .microphone
            ? micPipeline.transcriptionGeneration
            : systemPipeline.transcriptionGeneration
        let currentPartial = partialTranscript(for: source)
        if generation != currentGen && !currentPartial.isEmpty {
            AppLogger.stt.debug("🗑 Discarding stale partial (gen \(generation) < current \(currentGen)) — transcript already visible")
            return false
        }

        return true
    }

    private func applyTranscriptionResult(_ application: TranscriptionApplication) -> Bool {
        application.turn.detectedLanguage = application.envelope.detectedLanguage
        application.turn.confidence = application.envelope.confidence
        currentLanguage = application.envelope.detectedLanguage

        if application.isFinal {
            return applyFinalTranscription(application)
        }

        applyPartialTranscription(application.text, source: application.source, turn: application.turn)
        return false
    }

    private func applyPartialTranscription(_ processedText: String, source: AudioSource, turn: TurnAssembly) {
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        pipeline.lastPartialText = processedText

        // Live text = the turn's finalised segments, plus the recognizer's
        // current hypothesis for the segment in progress.
        let prefix = turn.confirmedText.isEmpty ? "" : turn.confirmedText + " "
        applyStreamingPartial(
            fullPartial: prefix + processedText,
            processedText: processedText,
            source: source
        )
        turn.finalState = .streaming
    }

    private func applyFinalTranscription(_ application: TranscriptionApplication) -> Bool {
        let pipeline = application.source == .microphone ? micPipeline : systemPipeline
        pipeline.resetPartialPeak()
        application.turn.appendConfirmedText(application.text)
        setPartialTranscript(application.turn.confirmedText, for: application.source)

        if application.source == .microphone {
            updateMicSpeakerOverride(
                text: application.text,
                confidence: application.envelope.confidence,
                turn: application.turn
            )
        } else {
            application.turn.speakerOverride = .interviewer
        }

        scheduleTurnCommit(source: application.source, delayOverride: AppConfig.postTranscriptionCommitDelay)
        application.turn.finalState = .finalReady
        return true
    }

    private func updateMicSpeakerOverride(text: String, confidence: Float, turn: TurnAssembly) {
        let similarityToSystem = lastSystemAudioTranscription.map {
            Self.textSimilarity(.init(lhs: $0.text, rhs: text))
        } ?? 0
        let context = RelabelContext(
            systemAudioEnabled: isSystemAudioServiceRunning,
            recentSystemActivity: isSystemAudioRecentlyActiveForAttribution || isSystemAudioFlowing,
            textSimilarity: similarityToSystem,
            micRMS: turn.lastSegmentRMS,
            systemAudioLevel: max(systemAudioLevel, AppConfig.systemAudioEnergyThreshold),
            confidence: confidence
        )

        if Self.shouldRelabelMicAsInterviewer(context: context) {
            turn.speakerOverride = .interviewer
            AppLogger.stt.info("🔄 Mic transcription re-labeled as INTERVIEWER (system audio overlap)")
        } else {
            turn.speakerOverride = nil
        }
    }

    private func recordFinalTranscriptionForDeduplication(_ text: String, source: AudioSource) -> Bool {
        if source == .microphone {
            guard recordMicFinalTranscription(text) else {
                return false
            }
        }

        if source == .systemAudio {
            recordSystemFinalTranscription(text)
        }

        return true
    }

    private func recordMicFinalTranscription(_ text: String) -> Bool {
        if let lastSys = lastSystemAudioTranscription,
           Date().timeIntervalSince(lastSys.time) < textDeduplicationWindow,
           Self.textSimilarity(.init(lhs: lastSys.text, rhs: text)) >= textSimilarityThreshold {
            AppLogger.stt.info("🔇 Suppressing duplicate mic transcription (matches recent system audio)")
            rollbackDuplicate(for: .microphone, text: text)
            return false
        }

        lastMicTranscription = (text: text, time: Date())
        return true
    }

    private func recordSystemFinalTranscription(_ text: String) {
        if let lastMic = lastMicTranscription,
           Date().timeIntervalSince(lastMic.time) < textDeduplicationWindow,
           Self.textSimilarity(.init(lhs: lastMic.text, rhs: text)) >= textSimilarityThreshold {
            AppLogger.stt.info("🔇 Replacing duplicate mic transcription with system audio")
            rollbackDuplicate(for: .microphone, text: lastMic.text)
            lastMicTranscription = nil
        }

        lastSystemAudioTranscription = (text: text, time: Date())
    }

    private func transcriptionEnvelope(
        samples: [Float],
        isFinal: Bool,
        source: AudioSource,
        durationSeconds: Double
    ) async throws -> TranscriptionEnvelope? {
        let transcriptionEngineRaw = UserDefaults.standard.string(forKey: "transcriptionEngine") ?? TranscriptionEngine.whisper.rawValue
        let selectedEngine = TranscriptionEngine(rawValue: transcriptionEngineRaw) ?? .whisper
        let engine = Self.executionEngine(selectedEngine: selectedEngine, isFinal: isFinal)

        AppLogger.stt.info("⚙️ Selected Engine: \(selectedEngine.rawValue), execution: \(engine.rawValue)")

        switch engine {
        case .appleDictation:
            return try await appleTranscriptionEnvelope(samples: samples, source: source)

        case .gpt4oMiniTranscribe:
            return try await cloudFinalTranscriptionEnvelope(
                samples: samples,
                durationSeconds: durationSeconds,
                source: source
            )

        case .whisper:
            try await ensureWhisperModelLoaded()
            return try await transcribeWithWhisperHybrid(samples: samples, isFinal: isFinal, source: source)
        }
    }

    private func cloudFinalTranscriptionEnvelope(
        samples: [Float],
        durationSeconds: Double,
        source: AudioSource
    ) async throws -> TranscriptionEnvelope {
        let rms = Self.computeRMS(.init(samples: samples))
        let shouldUseCloud = Self.shouldRequestCloudTranscription(.init(
            durationSeconds: durationSeconds,
            rms: rms,
            isFinal: true
        ))

        guard shouldUseCloud else {
            return try await localFallbackEnvelope(
                samples: samples,
                reason: "cloud_audio_gate",
                source: source
            )
        }

        do {
            let result = try await OpenAITranscriptionEngine.shared.transcribe(samples, isFinal: true)
            let cloudEnvelope = TranscriptionEnvelope(result: result, engine: .gpt4oMiniTranscribe)
            guard cloudEnvelope.isUsable else {
                return try await localFallbackEnvelope(
                    samples: samples,
                    reason: "empty_cloud_result",
                    source: source
                )
            }
            // The cloud model detects language from the audio, so it will happily
            // return a language the meeting is not configured for.
            let reconciled = await reconcileLanguage(
                of: cloudEnvelope,
                samples: samples,
                isFinal: true,
                source: source,
                origin: .autoDetecting,
                pinnedFallback: nil
            )
            guard let reconciled else {
                return try await localFallbackEnvelope(
                    samples: samples,
                    reason: "off_language_cloud_result",
                    source: source
                )
            }
            return reconciled
        } catch is CancellationError {
            throw CancellationError()
        } catch let cloudError {
            AppLogger.stt.warning("☁️ Cloud final failed; using local fallback: \(cloudError.localizedDescription, privacy: .public)")
            do {
                return try await localFallbackEnvelope(
                    samples: samples,
                    reason: "cloud_request_failed",
                    source: source
                )
            } catch let fallbackError {
                AppLogger.stt.error("❌ Local STT fallback also failed: \(fallbackError.localizedDescription, privacy: .public)")
                throw cloudError
            }
        }
    }

    private func localFallbackEnvelope(
        samples: [Float],
        reason: String,
        source: AudioSource
    ) async throws -> TranscriptionEnvelope {
        try await ensureWhisperModelLoaded()
        let result = try await WhisperEngine.shared.transcribe(
            samples,
            isFinal: true,
            lane: Self.whisperLane(for: source)
        )
        AppLogger.stt.info("🛟 Local Whisper fallback completed (\(reason, privacy: .public))")
        return TranscriptionEnvelope(result: result, engine: .whisper, failureReason: reason)
    }

    private func appleTranscriptionEnvelope(samples: [Float], source: AudioSource) async throws -> TranscriptionEnvelope {
        try await ensureAppleSpeechModelLoaded()
        await installApplePartialCallback(source: source)
        let result = try await AppleSpeechEngine.shared.transcribe(samples)
        await AppleSpeechEngine.shared.setOnPartial(nil)
        return TranscriptionEnvelope(result: result, engine: .appleDictation)
    }

    private func ensureAppleSpeechModelLoaded() async throws {
        let loaded = await AppleSpeechEngine.shared.isLoaded
        guard !loaded else { return }

        AppLogger.stt.info("⏳ Requesting Apple Dictation permissions…")
        isModelLoading = true
        defer { isModelLoading = false }
        try await AppleSpeechEngine.shared.loadModel()
    }

    private func installApplePartialCallback(source: AudioSource) async {
        let capturedSource = source
        await AppleSpeechEngine.shared.setOnPartial { @Sendable [weak self] partialText in
            Task { @MainActor in
                self?.handleApplePartial(partialText, source: capturedSource)
            }
        }
    }

    private func handleApplePartial(_ partialText: String, source: AudioSource) {
        if let last = lastApplePartialUpdateTime[source],
           Date().timeIntervalSince(last) < applePartialThrottleInterval {
            return
        }
        lastApplePartialUpdateTime[source] = Date()

        let turn = turnAssembly(for: source)
        let prefix = turn.confirmedText.isEmpty ? "" : turn.confirmedText + " "
        let fullPartial = prefix + partialText

        if !partialText.isEmpty {
            applyStreamingPartial(
                fullPartial: fullPartial,
                processedText: partialText,
                source: source
            )
        }
    }

    private func ensureWhisperModelLoaded() async throws {
        let loaded = await WhisperEngine.shared.isLoaded
        guard !loaded else { return }

        AppLogger.stt.info("⏳ Loading Whisper model…")
        isModelLoading = true
        defer { isModelLoading = false }

        try? await Task.sleep(nanoseconds: 50_000_000)
        try await WhisperEngine.shared.loadModel(WhisperModelResolver.resolvedModel())
    }

    // MARK: - Utilities

    private func scheduleStreamingPartialIfNeeded(for source: AudioSource) {
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        guard pipeline.isSpeechDetected, !pipeline.speechFrames.isEmpty else {
            pipeline.partialRefreshQueued = false
            return
        }

        guard shouldStartStreamingPartial(pipeline: pipeline) else {
            return
        }

        startStreamingPartialTask(pipeline: pipeline, source: source)
    }

    private func shouldStartStreamingPartial(pipeline: STTPipelineState) -> Bool {
        guard pipeline.hasEnoughNewAudioForStreamingPartial(
            minTotalSeconds: AppConfig.minPartialAudioSeconds,
            minNewSeconds: AppConfig.streamingInterval,
            sampleRate: AppConfig.audioSampleRate
        ) else {
            return false
        }

        if let task = pipeline.partialProcessingTask, !task.isCancelled {
            pipeline.partialRefreshQueued = true
            return false
        }

        return true
    }

    private func startStreamingPartialTask(pipeline: STTPipelineState, source: AudioSource) {
        pipeline.partialRefreshQueued = false
        pipeline.transcriptionGeneration += 1
        let generation = pipeline.transcriptionGeneration

        let maxPartialSamples = Int(AppConfig.maxPartialAudioSeconds * AppConfig.audioSampleRate)
        let samplesToTranscribe = pipeline.partialWindowSamples(maxSamples: maxPartialSamples)
        pipeline.lastTranscribedFrameCount = pipeline.speechFrames.count

        pipeline.partialProcessingTask = Task { [weak self] in
            await self?.transcribe(samples: samplesToTranscribe, isFinal: false, source: source, generation: generation)
            await MainActor.run { [weak self] in
                self?.finishStreamingPartialTask(source: source, generation: generation)
            }
        }
    }

    private func finishStreamingPartialTask(source: AudioSource, generation: Int) {
        let activePipeline = source == .microphone ? micPipeline : systemPipeline
        guard activePipeline.transcriptionGeneration == generation else { return }

        activePipeline.partialProcessingTask = nil

        if activePipeline.partialRefreshQueued {
            scheduleStreamingPartialIfNeeded(for: source)
        }
    }

    /// Maps a capture source onto its dedicated Whisper inference lane. Keeping
    /// the two sources in separate lanes is what allows the speaker transcript to
    /// keep streaming while the candidate is also being transcribed.
    nonisolated static func whisperLane(for source: AudioSource) -> WhisperEngine.Lane {
        source == .microphone ? .microphone : .systemAudio
    }

    private func transcribeWithWhisperHybrid(
        samples: [Float],
        isFinal: Bool,
        source: AudioSource
    ) async throws -> TranscriptionEnvelope {
        let localResult = try await WhisperEngine.shared.transcribe(
            samples,
            isFinal: isFinal,
            lane: Self.whisperLane(for: source)
        )
        let localEnvelope = TranscriptionEnvelope(result: localResult, engine: .whisper)

        guard let rescueReason = whisperCloudRescueReason(
            localEnvelope: localEnvelope,
            samples: samples,
            isFinal: isFinal,
            source: source
        ) else {
            return localEnvelope
        }

        beginCloudRequest(for: source)
        defer { endCloudRequest(for: source) }

        do {
            let cloudResult = try await OpenAITranscriptionEngine.shared.transcribe(samples, isFinal: isFinal)
            if cloudResult.isUsable {
                let cloudEnvelope = TranscriptionEnvelope(
                    result: cloudResult,
                    engine: .gpt4oMiniTranscribe,
                    failureReason: rescueReason
                )
                // The cloud model auto-detects language, so a rescue is the one
                // path that can smuggle a language the meeting is not set to
                // into the transcript. Reconcile before adopting it.
                let reconciled = await reconcileLanguage(
                    of: cloudEnvelope,
                    samples: samples,
                    isFinal: isFinal,
                    source: source,
                    origin: .autoDetecting,
                    pinnedFallback: localEnvelope
                )
                AppLogger.stt.info("☁️ Whisper cloud rescue succeeded (\(rescueReason, privacy: .public))")
                return reconciled ?? localEnvelope
            }
        } catch {
            AppLogger.stt.warning("☁️ Whisper cloud rescue failed: \(error.localizedDescription, privacy: .public)")
        }

        return localEnvelope
    }

    // MARK: - Language enforcement

    /// Keeps the transcript in the configured meeting language.
    ///
    /// - Parameter pinnedFallback: a result for the same audio already decoded in
    ///   the configured language, when one exists.
    /// - Returns: the envelope to use, or `nil` when the text must not be shown
    ///   at all and there is no usable alternative.
    private func reconcileLanguage(
        of envelope: TranscriptionEnvelope,
        samples: [Float],
        isFinal: Bool,
        source: AudioSource,
        origin: TranscriptLanguagePolicy.Origin,
        pinnedFallback: TranscriptionEnvelope?
    ) async -> TranscriptionEnvelope? {
        let configured = WhisperModelResolver.currentLanguageCode()
        let decision = TranscriptLanguagePolicy.decide(.init(
            configuredLanguage: configured,
            resultLanguage: envelope.detectedLanguage,
            resultText: envelope.normalizedText,
            origin: origin,
            hasPinnedAlternative: pinnedFallback?.isUsable == true
        ))

        switch decision {
        case .accept:
            return envelope

        case .reject:
            AppLogger.stt.info(
                "🌐 Dropped off-language result (reported=\(envelope.detectedLanguage, privacy: .public), meeting=\(configured, privacy: .public))"
            )
            return pinnedFallback

        case .translate:
            // Translation is a second full recognizer pass. Finals are worth it;
            // a partial is superseded within a fraction of a second, so dropping
            // it costs nothing visible.
            guard isFinal else { return pinnedFallback }

            AppLogger.stt.info(
                "🌐 Translating \(envelope.detectedLanguage, privacy: .public) speech into \(configured, privacy: .public)"
            )
            let translated = await translatedEnvelope(
                samples: samples,
                isFinal: isFinal,
                source: source,
                detectedLanguage: envelope.detectedLanguage
            )
            // A translation that itself comes back off-script is another
            // hallucination — do not launder it through.
            if let translated,
               !TranscriptLanguagePolicy.isScriptMismatch(
                   configuredLanguage: configured,
                   text: translated.normalizedText
               ) {
                return translated
            }
            return pinnedFallback
        }
    }

    /// Re-runs the local recognizer in translate mode so foreign speech reaches
    /// the transcript — and the AI prompt — in the configured language.
    private func translatedEnvelope(
        samples: [Float],
        isFinal: Bool,
        source: AudioSource,
        detectedLanguage: String
    ) async -> TranscriptionEnvelope? {
        do {
            try await ensureWhisperModelLoaded()
            let result = try await WhisperEngine.shared.transcribe(
                samples,
                isFinal: isFinal,
                lane: Self.whisperLane(for: source),
                translateToEnglish: true
            )
            let envelope = TranscriptionEnvelope(
                result: result,
                engine: .whisper,
                failureReason: "translated_from_\(detectedLanguage)"
            )
            return envelope.isUsable ? envelope : nil
        } catch {
            AppLogger.stt.warning("🌐 Translation pass failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func whisperCloudRescueReason(
        localEnvelope: TranscriptionEnvelope,
        samples: [Float],
        isFinal: Bool,
        source: AudioSource
    ) -> String? {
        guard isFinal else { return nil }
        guard SupabaseService.shared.isAuthenticated else { return nil }
        guard SubscriptionService.shared.canStartBillableRequest else { return nil }

        let durationSeconds = Double(samples.count) / AppConfig.audioSampleRate
        guard durationSeconds >= AppConfig.cloudMinAudioDurationSeconds else { return nil }

        let audioRMS = Self.computeRMS(.init(samples: samples))
        guard audioRMS >= AppConfig.cloudMinRMSThreshold else { return nil }

        if !localEnvelope.isUsable {
            return "empty_local_result"
        }

        if localEnvelope.confidence < 0.55 {
            return "low_confidence"
        }

        if source == .microphone,
           isSystemAudioServiceRunning,
           (isSystemAudioRecentlyActiveForAttribution || isSystemAudioFlowing) {
            return "speaker_conflict"
        }

        if likelyTechnicalTranscript(localEnvelope.normalizedText),
           localEnvelope.confidence < 0.78 {
            return "technical_terms"
        }

        // Rescue non-Latin languages if local model produced romanized (Latin) output.
        // Smaller Whisper models cannot output Bengali/Hindi/Arabic/etc. script — they
        // only produce Latin romanization. The cloud model (GPT-4o-mini) handles this correctly.
        if WhisperModelResolver.isNonLatinLanguage() {
            let text = localEnvelope.normalizedText
            let latinRatio = Self.latinCharacterRatio(.init(value: text))
            if latinRatio > 0.7 {
                AppLogger.stt.info("☁️ Detected romanized output for non-Latin language (\(String(format: "%.0f", latinRatio * 100))% Latin) — triggering cloud rescue")
                return "romanized_non_latin"
            }
        }

        return nil
    }

    private func rollbackDuplicate(for source: AudioSource, text: String) {
        let turn = turnAssembly(for: source)
        turn.removeTrailingSegment(text)
        setPartialTranscript(turn.confirmedText, for: source)
    }

    func liveSystemTranscriptCandidates() -> [String] {
        var texts: [String] = []
        texts.append(speakerPartialTranscript)
        texts.append(confirmedSpeakerTranscript)
        if let lastSystemAudioTranscription {
            texts.append(lastSystemAudioTranscription.text)
        }
        return texts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private func provenSystemTranscriptCandidates() -> [String] {
        var texts: [String] = []
        texts.append(confirmedSpeakerTranscript)
        if let lastSystemAudioTranscription {
            texts.append(lastSystemAudioTranscription.text)
        }
        return texts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    func reconcileCandidateLiveTranscriptSuppression() {
        guard !isReconcilingCandidateLiveTranscript else { return }
        isReconcilingCandidateLiveTranscript = true
        defer { isReconcilingCandidateLiveTranscript = false }

        applyCandidateLiveSuppressionFlag()
        rollbackConfirmedMicDuplicateIfNeeded()
    }

    private func applyCandidateLiveSuppressionFlag() {
        let shouldSuppressLiveTranscript = shouldSuppressCandidateLiveTranscriptNow()
        if isCandidateLiveTranscriptSuppressed != shouldSuppressLiveTranscript {
            isCandidateLiveTranscriptSuppressed = shouldSuppressLiveTranscript
        }

        if shouldSuppressLiveTranscript && !partialTranscript.isEmpty {
            partialTranscript = ""
            AppLogger.stt.debug("🔇 Candidate live transcript hidden while speaker owns the turn")
        }
    }

    private func shouldSuppressCandidateLiveTranscriptNow() -> Bool {
        if isCandidateAttributionPending {
            return true
        }

        return Self.shouldSuppressCandidateLiveTranscript(context: .init(
            match: .init(
                candidateText: partialTranscript,
                speakerTexts: liveSystemTranscriptCandidates()
            ),
            systemAudioEnabled: isSystemAudioServiceRunning,
            speakerActivityConfirmed: speakerIsActiveForLiveSuppression()
        ))
    }

    private func speakerIsActiveForLiveSuppression() -> Bool {
        isSystemAudioServiceRunning && (
            systemPipeline.isSpeechDetected ||
            isSystemAudioPlayingNow ||
            isSystemCloudTranscribing ||
            isSystemTranscribing ||
            !speakerPartialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
    }

    private func rollbackConfirmedMicDuplicateIfNeeded() {
        guard let lastMicTranscription else { return }
        guard Self.shouldRollbackCandidateConfirmedTranscript(context: .init(
            match: .init(
                candidateText: lastMicTranscription.text,
                speakerTexts: provenSystemTranscriptCandidates()
            ),
            systemAudioEnabled: isSystemAudioServiceRunning,
            speakerActivityConfirmed: true
        )) else {
            return
        }

        rollbackDuplicate(for: .microphone, text: lastMicTranscription.text)
        self.lastMicTranscription = nil
        AppLogger.stt.info("🔇 Rolled back confirmed mic transcript after speaker confirmation")
    }

    private func applyStreamingPartial(
        fullPartial: String,
        processedText: String,
        source: AudioSource
    ) {
        if source == .systemAudio {
            // Speaker live transcription must keep moving even if the recognizer
            // revises the sentence to something shorter. Applying the candidate-side
            // monotonic anti-shrink rule here causes the speaker bubble to freeze
            // after the first longer revision until the final transcript arrives.
            systemPipeline.partialPeakLength = max(systemPipeline.partialPeakLength, processedText.count)
            systemPipeline.partialPeakLastUpdateTime = Date()
            setPartialTranscript(fullPartial, for: source)
            EventBus.shared.publish(.transcriptionPartial(
                fullPartial,
                confidence: systemTurn.confidence,
                speaker: .interviewer
            ))
            return
        }

        // Candidate partials keep the anti-shrink guard to avoid obvious jumpiness.
        if let lastUpdate = micPipeline.partialPeakLastUpdateTime,
           Date().timeIntervalSince(lastUpdate) > 3.0 {
            micPipeline.partialPeakLength = micPipeline.partialPeakLength / 2
            micPipeline.partialPeakLastUpdateTime = Date()
        }

        let peakTolerance = max(15, micPipeline.partialPeakLength / 3)
        if processedText.count >= micPipeline.partialPeakLength - peakTolerance {
            micPipeline.partialPeakLength = max(micPipeline.partialPeakLength, processedText.count)
            micPipeline.partialPeakLastUpdateTime = Date()
            setPartialTranscript(fullPartial, for: source)
            calculateWPM(text: processedText)
        }
    }

    // MARK: - Turn Commit (Accumulated Transcript → ConversationTurn)

    /// Schedule a delayed commit of the accumulated transcript.
    /// If speech resumes before the timer fires, the timer is cancelled (in handleAudioChunk).
    /// Cloud engines get a longer window to allow the API round-trip to complete before
    /// the timer fires with an empty buffer.
    private func scheduleTurnCommit(source: AudioSource, delayOverride: TimeInterval? = nil) {
        let turn = turnAssembly(for: source)
        let delay = delayOverride ?? Self.commitDelay(.init(
            engine: currentTranscriptionEngine(),
            hasConfirmedText: turn.hasConfirmedText
        ))

        if source == .microphone {
            turnCommitTask = makeTurnCommitTask(source: .microphone, delay: delay, replacing: turnCommitTask)
        } else {
            speakerTurnCommitTask = makeTurnCommitTask(source: .systemAudio, delay: delay, replacing: speakerTurnCommitTask)
        }
    }

    private func makeTurnCommitTask(
        source: AudioSource,
        delay: TimeInterval,
        replacing existingTask: Task<Void, Never>?
    ) -> Task<Void, Never> {
        existingTask?.cancel()
        return Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.commitPendingTurn(source: source)
        }
    }

    /// Commit the accumulated transcript as a final ConversationTurn and clear the buffer.
    private func commitPendingTurn(
        source: AudioSource,
        allowAttributionDeferral: Bool = true
    ) {
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        let turn = turnAssembly(for: source)
        let context = TurnCommitContext(
            isSpeechActive: pipeline.isSpeechDetected,
            pendingFinalCount: pipeline.finalProcessingTasks.count,
            hasConfirmedText: turn.hasConfirmedText,
            isDeferred: turn.commitDeferredUntilFinalsComplete
        )
        guard !Self.shouldDeferTurnCommit(context) else {
            markCommitDeferred(for: source)
            return
        }


        if source == .microphone, allowAttributionDeferral {
            let startedAt = candidateAttributionDeferralStartedAt ?? Date()
            candidateAttributionDeferralStartedAt = startedAt
            let attributionContext = CandidateAttributionDeferralContext(
                systemAudioEnabled: isSystemAudioServiceRunning,
                hasSpeakerOverride: turn.speakerOverride != nil,
                micClearlyDominant: Self.isMicClearlyDominantForAttribution(.init(
                    micLevel: turn.lastSegmentRMS,
                    systemAudioLevel: max(systemTurn.lastSegmentRMS, systemAudioLevel)
                )),
                systemSpeechActive: systemPipeline.isSpeechDetected || isSpeakerSpeechActive,
                systemFinalPending: !systemPipeline.finalProcessingTasks.isEmpty,
                systemTranscribing: isSystemTranscribing || isSystemCloudTranscribing,
                recentSystemActivity: isSystemAudioRecentlyActiveForAttribution,
                elapsed: Date().timeIntervalSince(startedAt),
                startedDuringSystemAudioActivity: turn.startedDuringSystemAudioActivity
            )
            if Self.shouldDeferCandidateAttribution(attributionContext) {
                isCandidateAttributionPending = true
                reconcileCandidateLiveTranscriptSuppression()
                AppLogger.stt.debug("⏳ Mic attribution held for system-audio reconciliation")
                scheduleTurnCommit(
                    source: .microphone,
                    delayOverride: AppConfig.speakerAttributionPollInterval
                )
                return
            }

            // A bounded wait must not fall through to the candidate lane while
            // system speech is still unresolved. When the timer expires, use the
            // microphone transcript as an interviewer fallback unless the local
            // mic was clearly dominant. A later system final is de-duplicated by
            // ConversationContextManager.
            if Self.shouldResolveCandidateAsInterviewerAfterDeferral(attributionContext) {
                turn.speakerOverride = .interviewer
                AppLogger.stt.info("🔄 Mic attribution timeout resolved as INTERVIEWER")
            }
        }
        if source == .microphone {
            candidateAttributionDeferralStartedAt = nil
            isCandidateAttributionPending = false
        }

        turn.commitDeferredUntilFinalsComplete = false
        let text = drainConfirmedTranscript(for: source)
        guard !text.isEmpty else {
            resetTurnTiming(turn)
            return
        }

        guard !suppressDuplicateMicTurnIfNeeded(text: text, source: source, turn: turn) else {
            resetTurnTiming(turn)
            return
        }

        let conversationTurn = buildConversationTurn(text: text, source: source, turn: turn)
        logCommittedTurn(conversationTurn, source: source)
        analyzeCandidateDeliveryIfNeeded(conversationTurn, source: source)
        markLiveTranscriptCommit(source: source)

        EventBus.shared.publish(.transcriptionFinal(conversationTurn))
        scheduleLiveTextClearIfNeeded(text: text, source: source)
        finishCommittedTurn(source: source, turn: turn)
    }

    private func drainConfirmedTranscript(for source: AudioSource) -> String {
        if source == .microphone {
            let text = confirmedMicTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
            confirmedMicTranscript = ""
            turnCommitTask?.cancel()
            turnCommitTask = nil
            return text
        }

        let text = confirmedSpeakerTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        confirmedSpeakerTranscript = ""
        speakerTurnCommitTask?.cancel()
        speakerTurnCommitTask = nil
        return text
    }

    private func markCommitDeferred(for source: AudioSource) {
        turnAssembly(for: source).commitDeferredUntilFinalsComplete = true
        let label = source == .microphone ? "Mic" : "Speaker"
        AppLogger.stt.info("⏳ \(label): commit deferred while speech or final transcription is active")
    }

    private func suppressDuplicateMicTurnIfNeeded(
        text: String,
        source: AudioSource,
        turn: TurnAssembly
    ) -> Bool {
        guard source == .microphone else { return false }

        let hasLiveSpeakerText = !speakerPartialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let recentSpeakerActivity = isSystemAudioRecentlyActiveForAttribution ||
            isSystemAudioFlowing ||
            hasLiveSpeakerText ||
            isSystemCloudTranscribing ||
            isSystemTranscribing

        guard Self.shouldSuppressMicDuplicateInterviewer(context: .init(
            match: .init(
                candidateText: text,
                speakerTexts: liveSystemTranscriptCandidates()
            ),
            systemAudioEnabled: isSystemAudioServiceRunning,
            speakerActivityConfirmed: recentSpeakerActivity
        )) else {
            return false
        }

        partialTranscript = ""
        turn.speakerOverride = .interviewer
        turn.finalState = .committed
        AppLogger.stt.info("🔇 Suppressed mic turn that overlaps live speaker/system transcript")
        return true
    }

    private func buildConversationTurn(
        text: String,
        source: AudioSource,
        turn: TurnAssembly
    ) -> ConversationTurn {
        let analysis = QuestionClassifier.shared.analyze(text)
        let category = analysis.category
        let speaker = Self.inferredSpeaker(
            source: source,
            speakerOverride: turn.speakerOverride
        )

        return ConversationTurn(
            speaker: speaker,
            text: text,
            timestamp: turn.startedAt ?? Date(),
            confidence: turn.confidence,
            detectedLanguage: turn.detectedLanguage,
            questionCategory: category,
            utteranceIntent: analysis.intent,
            transcriptSource: source == .systemAudio
                ? .systemAudio
                : (isSystemAudioServiceRunning ? .microphone : .microphoneOnly)
        )
    }

    private func analyzeCandidateDeliveryIfNeeded(_ conversationTurn: ConversationTurn, source: AudioSource) {
        guard conversationTurn.speaker == .candidate else { return }

        let pipeline = source == .microphone ? micPipeline : systemPipeline
        let duration = pipeline.speechStartTime.map { Date().timeIntervalSince($0) }
        SpeechConfidenceAnalyzer.shared.analyze(segment: conversationTurn.text, speakingDuration: duration)
    }

    private func markLiveTranscriptCommit(source: AudioSource) {
        if source == .microphone {
            lastMicCommitTime = Date()
        } else {
            lastSpeakerCommitTime = Date()
        }
    }

    private func scheduleLiveTextClearIfNeeded(text: String, source: AudioSource) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(140))
            guard let self else { return }
            guard self.partialTranscript(for: source)
                .trimmingCharacters(in: .whitespacesAndNewlines) == text else { return }

            let pipeline = source == .microphone ? self.micPipeline : self.systemPipeline
            guard !pipeline.isSpeechDetected else { return }
            self.setPartialTranscript("", for: source)
        }
    }

    private func finishCommittedTurn(source: AudioSource, turn: TurnAssembly) {
        reconcileCandidateLiveTranscriptSuppression()
        turn.speakerOverride = nil
        resetTurnTiming(turn)
        turn.finalState = .committed
        AppLogger.stt.debug("💬 Turn committed — live bubble handoff scheduled")
    }

    private func resetTurnTiming(_ turn: TurnAssembly) {
        turn.startedAt = nil
        turn.startedDuringSystemAudioActivity = false
    }

    /// Cancel all pending turn commit tasks.
    private func cancelTurnCommitTimers() {
        turnCommitTask?.cancel()
        turnCommitTask = nil
        speakerTurnCommitTask?.cancel()
        speakerTurnCommitTask = nil
        candidateAttributionDeferralStartedAt = nil
        isCandidateAttributionPending = false
    }

}
