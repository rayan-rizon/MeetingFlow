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
    @Published public var errorMessage: String?          = nil
    @Published public var warningMessage: String?       = nil
    @Published public private(set) var partialTranscript = ""
    @Published public private(set) var speakerPartialTranscript = ""
    @Published public private(set) var currentLanguage   = "en"
    @Published public private(set) var isSpeechDetected  = false
    @Published public private(set) var isModelLoading      = false
    @Published public private(set) var isCloudTranscribing = false
    @Published public private(set) var isMicCloudTranscribing = false
    @Published public private(set) var isSystemCloudTranscribing = false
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
    @Published public private(set) var voiceDeliveryState: DeliveryState = .good

    // MARK: - Per-Source Turn Assembly

    private var micTurn = TurnAssembly(source: .microphone)
    private var systemTurn = TurnAssembly(source: .systemAudio)

    /// Confirmed text from completed VAD segments in the current speaking turn.
    /// Accumulates across pauses until the turn commit timer fires.
    private var confirmedMicTranscript: String {
        get { micTurn.confirmedText }
        set { micTurn.confirmedText = newValue }
    }

    private var confirmedSpeakerTranscript: String {
        get { systemTurn.confirmedText }
        set { systemTurn.confirmedText = newValue }
    }

    /// Timer that commits the accumulated turn after a silence period.
    /// If speech resumes before it fires, the turn continues.
    private var turnCommitTask: Task<Void, Never>?
    private var speakerTurnCommitTask: Task<Void, Never>?

    // MARK: - Deferred Commit Flags (P0 race-condition fix)

    /// Set when the commit timer fires before a final transcription result has arrived.
    /// When the result eventually arrives, it triggers an immediate commit.
    /// This prevents transcripts from silently vanishing when cloud API latency
    /// exceeds the commit timer window.
    private var micCommitDeferredPending: Bool {
        get { micTurn.deferredCommitRequestID != nil }
        set { micTurn.deferredCommitRequestID = newValue ? micTurn.requestID : nil }
    }

    private var speakerCommitDeferredPending: Bool {
        get { systemTurn.deferredCommitRequestID != nil }
        set { systemTurn.deferredCommitRequestID = newValue ? systemTurn.requestID : nil }
    }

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
    @Published public private(set) var isProlongedSilence = false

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
    private var isSystemAudioPlayingNow: Bool {
        guard isSystemAudioServiceRunning,
              let lastEnergy = lastSystemAudioEnergyTime else { return false }
        return Date().timeIntervalSince(lastEnergy) < systemAudioActiveWindow
    }

    private var isSystemAudioRecentlyActiveForAttribution: Bool {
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
    private var isSystemAudioFlowing: Bool {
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

    /// Throttle timestamp for system audio cloud partials.
    /// Limits cloud API calls to at most 1 partial every 2 seconds for the speaker pipeline.
    private var lastSystemCloudPartialTime: Date?
    private var isReconcilingCandidateLiveTranscript = false

    /// Window for text-similarity de-duplication.
    private let textDeduplicationWindow: TimeInterval = 8.0

    /// Minimum word overlap to consider two transcriptions as duplicates.
    private let textSimilarityThreshold: Double = 0.50

    // MARK: - Voice Analysis State
    private var pitchHistory: [Float] = []
    private var lastWPM: Double = 0.0

    // MARK: - System Audio Mode Control

    /// Called by AppDelegate after SystemAudioCaptureService successfully starts (or fails).
    public func activateSystemAudioMode(error: String? = nil) {
        if let error = error {
            isSystemAudioServiceRunning = false
            systemAudioDiagnostic = "Failed: \(error)"
            AppLogger.stt.error("🔊 System audio service FAILED — \(error)")
            if isListening {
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
        AppLogger.stt.info("⚠️ System audio service STOPPED — mic-only mode")
    }

    // MARK: - Per-Source Pipeline State (reference type to avoid copying large speechFrames arrays)

    @MainActor
    private final class PipelineState {
        var vad = VADProcessor()
        var speechFrames: [Float] = []
        var lastTranscribedFrameCount: Int = 0
        var isSpeechDetected: Bool = false
        var chunkCount: Int = 0
        var partialProcessingTask: Task<Void, Never>?
        var finalProcessingTask: Task<Void, Never>?

        /// Monotonically increasing counter incremented on every new transcription task.
        /// Used to detect and discard stale partial results — fixes the race condition
        /// where a cancelled task's nil-out clears a newer task's reference.
        var transcriptionGeneration: Int = 0

        /// When the current speech segment began.
        var speechStartTime: Date?

        /// Tracks the longest partial transcript length seen in the current turn
        /// to prevent bubble "shrink-grow" jitter during re-transcription.
        var partialPeakLength: Int = 0
        /// When the peak was last increased. Used for time-based decay
        /// to prevent a stale peak from permanently blocking shorter valid text.
        var partialPeakLastUpdateTime: Date?

        func reset() {
            vad.reset()
            speechFrames.removeAll()
            lastTranscribedFrameCount = 0
            isSpeechDetected = false
            chunkCount = 0
            partialProcessingTask?.cancel()
            partialProcessingTask = nil
            finalProcessingTask?.cancel()
            finalProcessingTask = nil
            transcriptionGeneration = 0
            speechStartTime = nil
            partialPeakLength = 0
            partialPeakLastUpdateTime = nil
        }

        /// Discard buffered speech without full VAD reset.
        func flushSpeech() {
            speechFrames.removeAll()
            lastTranscribedFrameCount = 0
            isSpeechDetected = false
            partialProcessingTask?.cancel()
            partialProcessingTask = nil
            finalProcessingTask?.cancel()
            finalProcessingTask = nil
            transcriptionGeneration = 0
            speechStartTime = nil
            partialPeakLength = 0
            partialPeakLastUpdateTime = nil
        }
    }

    private var micPipeline = PipelineState()
    private var systemPipeline = PipelineState()

    // MARK: - Silence Coach
    private var silenceTimerTask: Task<Void, Never>?
    private var lastSpeechEndTime: Date?

    // MARK: - Private

    private var cancellables = Set<AnyCancellable>()

    // MARK: - Singleton

    public static let shared = STTService()
    private init() {}

    // MARK: - Lifecycle

    public func startListening() {
        guard !isListening else { return }
        isListening = true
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
        systemAudioConsecutiveActiveChunks = 0
        lastMicSpeechEndTime = nil
        lastSpeakerSpeechEndTime = nil
        lastApplePartialUpdateTime.removeAll()
        lastSystemCloudPartialTime = nil

        // Subscribe to microphone audio
        EventBus.shared.subscribeToAudioChunks { [weak self] chunk in
            guard let self else { return }
            // subscribeToAudioChunks delivers on .userInteractive global queue (not main).
            // Precompute RMS here so it never runs on the @MainActor thread.
            let precomputedRMS = STTService.computeRMS(chunk.samples)
            Task { @MainActor in await self.handleAudioChunk(chunk, precomputedRMS: precomputedRMS, source: .microphone) }
        }
        .store(in: &cancellables)

        // Subscribe to system audio (interviewer via ScreenCaptureKit)
        EventBus.shared.subscribeToSystemAudioChunks { [weak self] chunk in
            guard let self else { return }
            // subscribeToSystemAudioChunks delivers on .userInteractive global queue (not main).
            // Precompute RMS here so it never runs on the @MainActor thread.
            let precomputedRMS = STTService.computeRMS(chunk.samples)
            Task { @MainActor in
                await self.handleAudioChunk(chunk, precomputedRMS: precomputedRMS, source: .systemAudio)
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
        commitPendingTurn(source: .microphone)
        commitPendingTurn(source: .systemAudio)
        
        isListening      = false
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
        lastSystemCloudPartialTime = nil
        refreshCloudTranscribing()
        stopSilenceTimer()
        AppLogger.stt.info("STTService: stopped listening")
        
        Task {
            await SubscriptionService.shared.refresh()
        }
    }

    // MARK: - Silence Tracking

    private func startSilenceTimer() {
        stopSilenceTimer()
        lastSpeechEndTime = Date()
        isProlongedSilence = false
        silenceTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { break }
                guard let self, self.isListening, !self.isSpeechDetected else { continue }

                if self.isModelLoading {
                    self.lastSpeechEndTime = Date()
                    continue
                }

                if self.micPipeline.isSpeechDetected || self.systemPipeline.isSpeechDetected || self.isSystemAudioPlayingNow {
                    self.lastSpeechEndTime = Date()
                    if self.isProlongedSilence {
                        self.isProlongedSilence = false
                    }
                    continue
                }

                if let lastSpeech = self.lastSpeechEndTime, Date().timeIntervalSince(lastSpeech) > 30.0 {
                    if !self.isProlongedSilence {
                        self.isProlongedSilence = true
                        AppLogger.stt.info("🤫 Prolonged silence detected (>30s)")
                    }
                }
            }
        }
    }

    private func stopSilenceTimer() {
        silenceTimerTask?.cancel()
        silenceTimerTask = nil
        isProlongedSilence = false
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
            // Cloud engine has no model to load — just reset the silence clock
            // so the countdown starts from when listening is ready.
            lastSpeechEndTime = Date()
        }
    }

    // MARK: - Audio Chunk Processing

    private func handleAudioChunk(_ chunk: AudioChunk, precomputedRMS: Float = -1.0, source: AudioSource) async {

        // ════════════════════════════════════════════════════════════════
        // FAST LANE: System audio energy tracking (fires EVERY chunk)
        // ════════════════════════════════════════════════════════════════
        if source == .systemAudio {
            totalSystemAudioChunks += 1
            let chunkRMS = precomputedRMS >= 0 ? precomputedRMS : Self.computeRMS(chunk.samples)

            if totalSystemAudioChunks <= 20 || totalSystemAudioChunks % 50 == 0 {
                AppLogger.stt.info("🔊 SYS AUDIO CHUNK #\(self.totalSystemAudioChunks) — RMS=\(String(format: "%.6f", chunkRMS)) threshold=\(String(format: "%.6f", self.systemAudioEnergyThreshold)) isAbove=\(chunkRMS > self.systemAudioEnergyThreshold)")
            }

            systemAudioLevel = chunkRMS
            EventBus.shared.publish(.systemAudioLevel(rms: chunkRMS))

            if chunkRMS > systemAudioEnergyThreshold {
                let wasPlaying = isSystemAudioPlayingNow
                lastSystemAudioEnergyTime = Date()
                systemAudioConsecutiveActiveChunks += 1
                systemAudioDiagnostic = "🟢 Energy detected (RMS=\(String(format: "%.4f", chunkRMS)))"

                if !wasPlaying {
                    AppLogger.stt.info("🔊 System audio ENERGY detected (RMS=\(String(format: "%.4f", chunkRMS))) — mic suppression ACTIVE")
                }

                // ── Grace period before mic flush ──────────────────────────────────
                // Only flush the mic pipeline after sustained system audio activity.
                // This prevents a single cough, breath, or UI keyclick from wiping
                // the candidate's in-progress partial mid-sentence.
            } else {
                // Energy dropped — reset the consecutive counter.
                systemAudioConsecutiveActiveChunks = 0
                if totalSystemAudioChunks <= 5 {
                    systemAudioDiagnostic = "Chunks flowing (\(totalSystemAudioChunks)) — no energy yet"
                }
            }

            // Update speaker-speech-active state for UI (drives bubble visibility).
            // Keep active while speaker pipeline is still transcribing to avoid
            // candidate-side false "transcribing" after speaker turn completion.
            let speakerActive = systemPipeline.isSpeechDetected ||
                isSystemAudioPlayingNow ||
                isSystemCloudTranscribing ||
                isSystemTranscribing ||
                !speakerPartialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if isSpeakerSpeechActive != speakerActive {
                isSpeakerSpeechActive = speakerActive
            }

        }

        // ════════════════════════════════════════════════════════════════
        // MIC LEVEL: update real-time RMS for the candidate bubble waveform
        // ════════════════════════════════════════════════════════════════
        if source == .microphone {
            let micRMS = precomputedRMS >= 0 ? precomputedRMS : Self.computeRMS(chunk.samples)
            micLevel = micRMS

            // ── Mic suppression when system audio is dominant ──────────────────
            // When the interviewer is speaking through system audio, the mic picks
            // up bleed-through from the speakers. Suppress mic audio collection
            // entirely (don't even accumulate frames) unless the mic is significantly
            // louder than the system audio (user deliberately speaking over interviewer).
            // This is the EARLIEST possible suppression point — prevents bleed-through
            // from reaching VAD, transcription, or the UI.
            if isSystemAudioServiceRunning && isSystemAudioPlayingNow {
                // Absolute threshold: candidate speaking at normal mic volume regardless of
                // system audio level (handles simultaneous speech — both talking at once).
                let micIsDeliberatelySpeaking = Self.isMicDominantForSpeakerPriority(
                    micLevel: micRMS,
                    systemAudioLevel: systemAudioLevel
                )
                if !micIsDeliberatelySpeaking {
                    // Only flush the mic pipeline after SUSTAINED system audio activity.
                    // AppConfig.systemAudioFlushGraceChunks (= 2, ≈ 0.6 s) was defined for
                    // this purpose but was never checked here — fixing that now.
                    // This prevents a single system-audio chunk (cough, keystroke, brief audio)
                    // from wiping the candidate's in-progress partial mid-sentence.
                    if systemAudioConsecutiveActiveChunks >= AppConfig.systemAudioFlushGraceChunks {
                        // Don't flush if the candidate already has confirmed text in this turn —
                        // they started speaking before the speaker, so this is genuine simultaneous speech.
                        let hasMicConfirmedText = !confirmedMicTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        if !hasMicConfirmedText && (micPipeline.isSpeechDetected || !micPipeline.speechFrames.isEmpty) {
                            micPipeline.flushSpeech()
                            partialTranscript = ""
                            isSpeechDetected = false
                            AppLogger.stt.debug("🎤 Mic flushed — sustained system audio (chunks=\(self.systemAudioConsecutiveActiveChunks) mic=\(String(format: "%.4f", micRMS)) sys=\(String(format: "%.4f", self.systemAudioLevel)))")
                        }
                    }
                    reconcileCandidateLiveTranscriptSuppression()
                    return  // Drop this mic chunk (flush only after grace period above)
                }
            }
        }

        // Select the correct pipeline (reference type — no copying)
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        let turn = turnAssembly(for: source)

        let decision = pipeline.vad.process(chunk)
        pipeline.chunkCount += 1

        // Publish VAD state events (only for mic to avoid duplicate UI updates)
        if source == .microphone, let event = decision.event {
            EventBus.shared.publish(event)
        }

        // Track when system audio has VAD-level speech (for flow detection)
        if source == .systemAudio && decision.isSpeech {
            lastSystemAudioSpeechTime = Date()
        }

        if decision.isSpeech {
            if !pipeline.isSpeechDetected {
                let srcName = source == .microphone ? "🎤 Mic" : "🔊 System"
                AppLogger.stt.debug("\(srcName): Speech START (chunk #\(pipeline.chunkCount))")
                pipeline.speechStartTime = Date()
                pipeline.partialPeakLength = 0
                turn.segmentID += 1
                turn.startedAt = Date()
                turn.finalState = .streaming
                if source == .microphone {
                    turn.speakerOverride = nil
                }
                
                // Cancel turn commit timer — user resumed speaking, continue the turn
                if source == .microphone {
                    turnCommitTask?.cancel()
                    turnCommitTask = nil
                    micCommitDeferredPending = false
                    
                    // Continuation detection: if speech resumes within continuationWindow
                    // of the last segment end, keep the accumulated transcript (same turn).
                    // Otherwise it's a new turn — but DON'T clear here; let commit timer handle it.
                    // The confirmed transcript persists until committed.
                } else {
                    speakerTurnCommitTask?.cancel()
                    speakerTurnCommitTask = nil
                    speakerCommitDeferredPending = false
                }
            }
            pipeline.isSpeechDetected = true
            pipeline.speechFrames.append(contentsOf: chunk.samples)

            if source == .microphone {
                isSpeechDetected = true
            }

            // Streaming trigger — fires every `streamingInterval` seconds of NEW audio,
            // but only after at least `minPartialAudioSeconds` of total audio is accumulated.
            // This ensures Whisper has enough context for reliable results on the first partial.
            let newFrames = pipeline.speechFrames.count - pipeline.lastTranscribedFrameCount
            let newSeconds = Double(newFrames) / AppConfig.audioSampleRate
            let totalAudioSeconds = Double(pipeline.speechFrames.count) / AppConfig.audioSampleRate

            if newSeconds >= AppConfig.streamingInterval && totalAudioSeconds >= AppConfig.minPartialAudioSeconds {
                // BUGFIX: Disable partials for cloud-based engines to avoid immediate rate limiting.
                // OpenAI has strict RPM limits on free tiers (and even paid tiers for high-freq audio).
                let transcriptionEngineRaw = UserDefaults.standard.string(forKey: "transcriptionEngine") ?? TranscriptionEngine.whisper.rawValue
                let currentEngine = TranscriptionEngine(rawValue: transcriptionEngineRaw) ?? .whisper
                
                // Determine whether to fire a new partial transcription task.
                let shouldFirePartial: Bool = {
                    // ── Speaker (system audio) pipeline ───────────────────────────────
                    // NEVER use "latest-wins" cancellation here.
                    // Whisper inference takes 1–3 s per segment. Firing and cancelling
                    // a new partial every 0.3 s means EVERY partial is cancelled before
                    // it returns — so the speaker bubble shows nothing until speech ends.
                    // Fix: wait for the in-flight partial to finish, then fire the next.
                    // This delivers a text update every ~Whisper-latency seconds (~1–2 s)
                    // which is far better than "only on pause".
                    if source == .systemAudio {
                        if pipeline.partialProcessingTask != nil { return false }
                        // Cloud engine: also throttle to respect rate limits
                        if currentEngine == .gpt4oMiniTranscribe {
                            let minCloudPartialInterval: TimeInterval = 2.0
                            if let lastPartial = lastSystemCloudPartialTime,
                               Date().timeIntervalSince(lastPartial) < minCloudPartialInterval {
                                return false
                            }
                            lastSystemCloudPartialTime = Date()
                        }
                        return true
                    }
                    // ── Candidate (microphone) pipeline ───────────────────────────────
                    // No cloud partials (rate-limit protection).
                    // Local engines use "latest wins" — cancel stale partial, start fresh.
                    return currentEngine != .gpt4oMiniTranscribe
                }()

                if shouldFirePartial {
                    // Mic pipeline: "latest wins" — cancel stale partial, start with newest audio.
                    // Speaker pipeline: never cancel (must complete to show text mid-sentence).
                    if source == .microphone {
                        pipeline.partialProcessingTask?.cancel()
                    }

                    // Increment generation counter so stale results can be detected and discarded.
                    pipeline.transcriptionGeneration += 1
                    let generation = pipeline.transcriptionGeneration
                    turn.requestID = generation

                    let maxPartialSamples = Int(AppConfig.maxPartialAudioSeconds * AppConfig.audioSampleRate)
                    let samplesToTranscribe = Array(pipeline.speechFrames.suffix(maxPartialSamples))
                    pipeline.lastTranscribedFrameCount = pipeline.speechFrames.count

                    let capturedSource = source
                    pipeline.partialProcessingTask = Task { [weak self] in
                        await self?.transcribe(samples: samplesToTranscribe, isFinal: false, source: capturedSource, generation: generation)
                        await MainActor.run { [weak self] in
                            guard let self else { return }
                            if capturedSource == .microphone, self.micPipeline.transcriptionGeneration == generation {
                                self.micPipeline.partialProcessingTask = nil
                            } else if capturedSource == .systemAudio, self.systemPipeline.transcriptionGeneration == generation {
                                self.systemPipeline.partialProcessingTask = nil
                            }
                        }
                    }
                }
            }

            // Safety cap
            let maxSamples = Int(AppConfig.maxWhisperContextSeconds * AppConfig.audioSampleRate)
            if pipeline.speechFrames.count > maxSamples {
                pipeline.speechFrames = Array(pipeline.speechFrames.suffix(maxSamples))
                pipeline.lastTranscribedFrameCount = min(pipeline.lastTranscribedFrameCount, pipeline.speechFrames.count)
            }
        } else if !pipeline.speechFrames.isEmpty {
            // VAD → silence: final transcription of this segment
            let durationSec = Double(pipeline.speechFrames.count) / AppConfig.audioSampleRate
            let srcName = source == .microphone ? "🎤 Mic" : "🔊 System"
            AppLogger.stt.debug("\(srcName): Speech END — \(String(format: "%.2f", durationSec))s → Whisper")

            pipeline.isSpeechDetected = false
            pipeline.speechStartTime = nil
            if source == .microphone {
                isSpeechDetected = false
                lastMicSpeechEndTime = Date()
                
                // ── Reset voice analysis state ─────────────────────────────
                // Clear stale pitch/WPM data so next segment starts fresh.
                // Keep voiceDeliveryState for a brief linger period (2s) before
                // resetting so the metronome doesn't vanish mid-sentence-pause.
                pitchHistory.removeAll()
                lastWPM = 0.0
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard let self = self, !self.isSpeechDetected else { return }
                    self.voiceDeliveryState = .good
                }
            } else {
                lastSpeakerSpeechEndTime = Date()
            }

            let finalSamples = pipeline.speechFrames
            pipeline.speechFrames.removeAll()
            pipeline.lastTranscribedFrameCount = 0
            turn.lastSegmentRMS = Self.computeRMS(finalSamples)
            turn.finalState = .transcribingFinal
            // DO NOT reset partialPeakLength here — we need to maintain the peak
            // during the 'hand-off' between the last partial and the final result.
            // It will be reset when the NEXT speech segment begins.

            // Cancel any in-progress streaming partial — final takes priority.
            pipeline.partialProcessingTask?.cancel()
            pipeline.partialProcessingTask = nil

            // Increment generation so any in-flight partial result is discarded.
            pipeline.transcriptionGeneration += 1
            let generation = pipeline.transcriptionGeneration
            turn.requestID = generation
            let capturedSource = source
            
            // ── Cloud pre-signal: mark transcribing BEFORE the API call ──────
            // For cloud engine, set the indicator as soon as speech ends so the
            // UI shows "Sending to cloud transcription…" during the full API wait.
            // This replaces the blank/silent state that users were seeing.
            if currentTranscriptionEngine() == .gpt4oMiniTranscribe {
                let segmentDuration = Double(finalSamples.count) / AppConfig.audioSampleRate
                let segmentRMS = Self.computeRMS(finalSamples)
                if segmentDuration >= AppConfig.cloudMinAudioDurationSeconds
                    && segmentRMS >= AppConfig.cloudMinRMSThreshold {
                    beginCloudRequest(for: capturedSource)
                }
            }

            pipeline.finalProcessingTask = Task { [weak self] in
                await self?.transcribe(samples: finalSamples, isFinal: true, source: capturedSource, generation: generation)
                
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    if capturedSource == .microphone {
                        self.micPipeline.finalProcessingTask = nil
                        self.isMicTranscribing = false
                        if self.micTurn.deferredCommitRequestID == generation {
                            self.micTurn.deferredCommitRequestID = nil
                            AppLogger.stt.info("⚡ Mic: Deferred commit triggered at task end")
                            self.commitPendingTurn(source: .microphone)
                        }
                    } else {
                        self.systemPipeline.finalProcessingTask = nil
                        self.isSystemTranscribing = false
                        if self.systemTurn.deferredCommitRequestID == generation {
                            self.systemTurn.deferredCommitRequestID = nil
                            AppLogger.stt.info("⚡ Speaker: late transcription arrived after deferred commit — committing immediately")
                            self.commitPendingTurn(source: .systemAudio)
                        }
                    }
                    self.endCloudRequest(for: capturedSource)
                }
            }
            if capturedSource == .microphone {
                isMicTranscribing = true
            } else {
                isSystemTranscribing = true
            }
            
            // Start turn commit timer — if no speech for turnCommitDelay, commit the turn
            scheduleTurnCommit(source: source)
        } else {
            pipeline.isSpeechDetected = false
            if source == .microphone {
                isSpeechDetected = false
            }
        }
        
        if pipeline.isSpeechDetected || isSystemAudioPlayingNow {
            lastSpeechEndTime = Date()
            if isProlongedSilence { isProlongedSilence = false }
        }

        // Refresh speaker-active state after VAD has processed this chunk.
        // systemPipeline.isSpeechDetected may have changed above, so re-sync the published flag.
        if source == .systemAudio {
            let nowActive = systemPipeline.isSpeechDetected ||
                isSystemAudioPlayingNow ||
                isSystemCloudTranscribing ||
                isSystemTranscribing ||
                !speakerPartialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if isSpeakerSpeechActive != nowActive {
                isSpeakerSpeechActive = nowActive
            }
        }

        reconcileCandidateLiveTranscriptSuppression()
    }

    // MARK: - Transcription

    /// - Parameter generation: The transcription generation counter at the time this task was created.
    ///   For partials, if the current pipeline generation has advanced past this value by the time
    ///   the result arrives, the result is discarded (stale). Finals are always applied.
    private func transcribe(samples: [Float], isFinal: Bool, source: AudioSource, generation: Int = 0) async {
        let durationSeconds = Double(samples.count) / AppConfig.audioSampleRate
        guard durationSeconds > 0.3 else { return }

        let srcName = source == .microphone ? "🎤" : "🔊"
        let turn = turnAssembly(for: source)

        AppLogger.stt.info("\(srcName) Transcribing \(String(format: "%.2f", durationSeconds), privacy: .public)s…")

        do {
            let transcriptionEngineRaw = UserDefaults.standard.string(forKey: "transcriptionEngine") ?? TranscriptionEngine.whisper.rawValue
            let engine = TranscriptionEngine(rawValue: transcriptionEngineRaw) ?? .whisper
            
            AppLogger.stt.info("⚙️ Selected Engine: \(engine.rawValue) (raw: \(transcriptionEngineRaw))")
            
            let envelope: TranscriptionEnvelope

            switch engine {
            case .appleDictation:
                let loaded = await AppleSpeechEngine.shared.isLoaded
                if !loaded {
                    AppLogger.stt.info("⏳ Requesting Apple Dictation permissions…")
                    isModelLoading = true
                    try? await AppleSpeechEngine.shared.loadModel()
                    isModelLoading = false
                }
                // ── Wire streaming partials from Apple Speech → partialTranscript ──
                // SFSpeechRecognizer fires interim results as each word is recognised.
                // We forward them through the normal partial-display path so the user
                // sees words appear in real-time (word-by-word) during recognition.
                let capturedSource = source
                await AppleSpeechEngine.shared.setOnPartial { @Sendable [weak self] partialText in
                    Task { @MainActor in
                        guard let self else { return }
                        
                        // ── Throttle Apple partials to prevent UI jitter (6Hz) ──────────
                        // Apple Speech can fire revisions 10+ times per second.
                        // Throttling to 166ms gives the UI spring animations time to settle.
                        if let last = self.lastApplePartialUpdateTime[capturedSource],
                           Date().timeIntervalSince(last) < self.applePartialThrottleInterval {
                            return
                        }
                        self.lastApplePartialUpdateTime[capturedSource] = Date()

                        let turn = self.turnAssembly(for: capturedSource)
                        let prefix = turn.confirmedText.isEmpty ? "" : turn.confirmedText + " "

                        let fullPartial = prefix + partialText

                        if !partialText.isEmpty {
                            self.applyStreamingPartial(
                                fullPartial: fullPartial,
                                processedText: partialText,
                                source: capturedSource
                            )
                        }
                    }
                }
                let result = try await AppleSpeechEngine.shared.transcribe(samples)
                // Clear callback after transcription to avoid stale closures.
                await AppleSpeechEngine.shared.setOnPartial(nil)
                envelope = TranscriptionEnvelope(result: result, engine: .appleDictation)

            case .gpt4oMiniTranscribe:
                // ── Cloud pre-screening: skip API call for short or near-silent audio ──
                // Saves cost and avoids wasting rate-limit budget on noise bursts.
                guard durationSeconds >= AppConfig.cloudMinAudioDurationSeconds else {
                    AppLogger.stt.debug("⏭ Skipping cloud API — audio too short (\(String(format: "%.2f", durationSeconds))s < \(AppConfig.cloudMinAudioDurationSeconds)s)")
                    return
                }
                let audioRMS = Self.computeRMS(samples)
                guard audioRMS >= AppConfig.cloudMinRMSThreshold else {
                    AppLogger.stt.debug("⏭ Skipping cloud API — low energy (RMS=\(String(format: "%.4f", audioRMS)))")
                    return
                }
                let result = try await OpenAITranscriptionEngine.shared.transcribe(samples, isFinal: isFinal)
                envelope = TranscriptionEnvelope(result: result, engine: .gpt4oMiniTranscribe)

            case .whisper:
                let loaded = await WhisperEngine.shared.isLoaded
                if !loaded {
                    AppLogger.stt.info("⏳ Loading Whisper model…")
                    isModelLoading = true
                    
                    try? await Task.sleep(nanoseconds: 50_000_000)
                    try await WhisperEngine.shared.loadModel(WhisperModelResolver.resolvedModel())
                    
                    isModelLoading = false
                }
                envelope = try await transcribeWithWhisperHybrid(samples: samples, isFinal: isFinal, source: source)
            }

            AppLogger.stt.info("📝 \(srcName) Transcribed: \"\(envelope.text, privacy: .public)\" conf=\(envelope.confidence, privacy: .public)")

            guard !Task.isCancelled else { return }

            // ── Stale Partial Guard ──
            // For partials, check if a newer transcription task has been started since this one.
            // If so, discard this result — it's outdated and would overwrite fresher text.
            // EXCEPTION: if the current partial transcript is EMPTY, always apply the result.
            // This ensures the first word always shows even when Whisper is slow on first run
            // (e.g. model warmup causes gen=1 to return after gen=2 has already started).
            // Finals are always applied regardless of generation (they represent completed speech).
            if !isFinal {
                let currentGen = source == .microphone
                    ? micPipeline.transcriptionGeneration
                    : systemPipeline.transcriptionGeneration
                let currentPartial = partialTranscript(for: source)
                if generation != currentGen && !currentPartial.isEmpty {
                    AppLogger.stt.debug("🗑 Discarding stale partial (gen \(generation) < current \(currentGen)) — transcript already visible")
                    return
                }
            }

            let userLangCode = WhisperModelResolver.currentLanguageCode()
            let processedText = userLangCode == "en"
                ? postProcessTranscript(envelope.asResult.normalized)
                : envelope.asResult.normalized.trimmingCharacters(in: .whitespacesAndNewlines)

            guard !processedText.isEmpty else {
                // Do NOT clear the partial on an empty/unusable result.
                // Clearing it causes the transcript to vanish when Whisper returns
                // empty on a final (e.g. noSpeechThreshold rejection after a pause).
                // The turn commit timer will clear it after the silence period.
                return
            }

            // ── Whisper Hallucination Filter ──
            // Hard-block only known phantom phrases Whisper generates on silence/noise.
            // Do NOT soft-block short text by confidence — Whisper's confidence is unreliable
            // for short segments and would incorrectly filter valid answers like "yes", "no", "ok".
            // NOTE: Only apply for English — these phrases won't appear in non-English transcriptions.
            if userLangCode == "en" {
                let hallucinationBlocklist: Set<String> = [
                    "thanks for watching", "thanks for listening",
                    "please subscribe", "subtitles by", "subscribe",
                    "the end", "silence",
                    "thank you for watching", "see you next time",
                    "like and subscribe", "music", "applause",
                    "subtitles by the amara.org community"
                ]
                let normalized = processedText.lowercased()
                let stripped = normalized
                    .replacingOccurrences(of: ".", with: "")
                    .replacingOccurrences(of: ",", with: "")
                    .trimmingCharacters(in: .whitespaces)

                if hallucinationBlocklist.contains(stripped) {
                    AppLogger.stt.info("🚫 Filtered Whisper hallucination: \"\(processedText, privacy: .public)\"")
                    // Do NOT clear the partial — keep showing what was there.
                    return
                }
            }

            turn.detectedLanguage = envelope.detectedLanguage
            turn.confidence = envelope.confidence
            currentLanguage = envelope.detectedLanguage
            
            if isFinal {
                // Reset partial peak on final — next partial starts fresh.
                // Prevents unbounded peak growth across multiple VAD segments
                // in a single turn, which causes the monotonic guard to reject valid partials.
                let pipeline = source == .microphone ? micPipeline : systemPipeline
                pipeline.partialPeakLength = 0
                pipeline.partialPeakLastUpdateTime = nil

                // Append this segment's text to the accumulated turn transcript.
                // The confirmed transcript persists until the turn commit timer fires.
                if source == .microphone {
                    turn.appendConfirmedText(processedText)
                    setPartialTranscript(turn.confirmedText, for: source)

                    let similarityToSystem = lastSystemAudioTranscription.map {
                        Self.textSimilarity($0.text, processedText)
                    } ?? 0
                    if Self.shouldRelabelMicAsInterviewer(
                        systemAudioEnabled: isSystemAudioServiceRunning,
                        recentSystemActivity: isSystemAudioRecentlyActiveForAttribution || isSystemAudioFlowing,
                        textSimilarity: similarityToSystem,
                        micRMS: turn.lastSegmentRMS,
                        systemAudioLevel: max(systemAudioLevel, AppConfig.systemAudioEnergyThreshold),
                        confidence: envelope.confidence
                    ) {
                        turn.speakerOverride = .interviewer
                        AppLogger.stt.info("🔄 Mic transcription re-labeled as INTERVIEWER (system audio overlap)")
                    } else {
                        turn.speakerOverride = nil
                    }

                    // ── Deferred commit check ─────────────────────────────────────────
                    // If the commit timer already fired while this transcription was in
                    // flight (common with OpenAI: timer=5s, but API returned >5s late),
                    // commit the turn right now instead of waiting for a timer that's gone.
                    if turn.deferredCommitRequestID == generation {
                        turn.deferredCommitRequestID = nil
                        AppLogger.stt.info("⚡ Mic: late transcription arrived after deferred commit — committing immediately")
                        commitPendingTurn(source: .microphone)
                        return
                    }

                    // ── Post-final commit acceleration ─────────────────────────────
                    // Reschedule the commit timer to a short window now that we have
                    // confirmed text. This prevents waiting the full turnCommitDelay
                    // (up to 8s for cloud) after text is already available.
                    scheduleTurnCommit(source: .microphone, delayOverride: AppConfig.postTranscriptionCommitDelay)
                } else {
                    turn.appendConfirmedText(processedText)
                    setPartialTranscript(turn.confirmedText, for: source)
                    turn.speakerOverride = .interviewer

                    if turn.deferredCommitRequestID == generation {
                        turn.deferredCommitRequestID = nil
                        AppLogger.stt.info("⚡ Speaker: late transcription arrived after deferred commit — committing immediately")
                        commitPendingTurn(source: .systemAudio)
                        return
                    }

                    // ── Post-final commit acceleration (speaker) ───────────────
                    scheduleTurnCommit(source: .systemAudio, delayOverride: AppConfig.postTranscriptionCommitDelay)
                }
                turn.finalState = .finalReady
            } else {
                // Partial (streaming): show accumulated + current partial
                let prefix = turn.confirmedText.isEmpty ? "" : turn.confirmedText + " "
                let fullPartial = prefix + processedText

                applyStreamingPartial(
                    fullPartial: fullPartial,
                    processedText: processedText,
                    source: source
                )
                turn.finalState = .streaming
            }

            guard isFinal else { return }

            // ── Text de-duplication: suppress if matches recent opposite-pipeline text ──
            if source == .microphone {
                if let lastSys = lastSystemAudioTranscription,
                   Date().timeIntervalSince(lastSys.time) < textDeduplicationWindow,
                   Self.textSimilarity(lastSys.text, processedText) >= textSimilarityThreshold {
                    AppLogger.stt.info("🔇 Suppressing duplicate mic transcription (matches system audio: \"\(processedText.prefix(30), privacy: .public)…\")")
                    rollbackDuplicate(for: .microphone, text: processedText)
                    return
                }
                lastMicTranscription = (text: processedText, time: Date())
            }

            if source == .systemAudio {
                if let lastMic = lastMicTranscription,
                   Date().timeIntervalSince(lastMic.time) < textDeduplicationWindow,
                   Self.textSimilarity(lastMic.text, processedText) >= textSimilarityThreshold {
                    AppLogger.stt.info("🔇 Replacing duplicate mic transcription with system audio: \"\(processedText.prefix(30), privacy: .public)…\")")
                    rollbackDuplicate(for: .microphone, text: lastMic.text)
                    lastMicTranscription = nil
                }
                lastSystemAudioTranscription = (text: processedText, time: Date())
            }

            // Don't emit the turn here — defer to turn commit timer.
            // The turn text will be the full accumulated transcript when committed.
            // But update the last known speaker/category for the commit.
            AppLogger.stt.info("📝 \(srcName) Segment appended to accumulated transcript (\(source == .microphone ? self.confirmedMicTranscript.count : self.confirmedSpeakerTranscript.count) chars total)")

            // NOTE: partialTranscript stays visible with accumulated text
            // (no clearing here — commit timer handles final clearing)

        } catch is CancellationError {
            // Restore accumulated text instead of blanking
            setPartialTranscript(turn.confirmedText, for: source)
        } catch {
            AppLogger.stt.error("❌ STTService error: \(error.localizedDescription, privacy: .public)")
            AppLogger.logError(error, context: "STTService.transcribe", logger: AppLogger.stt)
            let appError = error as? AppError ?? .transcriptionFailed(reason: error.localizedDescription)
            EventBus.shared.publish(.errorOccurred(appError))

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

    // MARK: - Utilities

    private func turnAssembly(for source: AudioSource) -> TurnAssembly {
        source == .microphone ? micTurn : systemTurn
    }

    private func partialTranscript(for source: AudioSource) -> String {
        source == .microphone ? partialTranscript : speakerPartialTranscript
    }

    private func setPartialTranscript(_ text: String, for source: AudioSource) {
        if source == .microphone {
            // ── Mic partial suppression during speaker speech ─────────────────
            // The Mac mic physically picks up speaker audio from the speakers
            // (bleed-through). Neither energy thresholds nor text-similarity can
            // reliably catch every case: loud bleed-through fools energy checks,
            // and the mic transcribes faster than the speaker pipeline produces
            // text for comparison.
            //
            // Suppress ALL mic partials while the speaker is active. The candidate
            // pipeline still runs — genuine candidate speech commits as final turns
            // through the standard text-similarity dedup pipeline (which has the
            // full speaker transcript to compare against by commit time).
            // Uses the 2.0s active window to cover natural inter-sentence pauses.
            let speakerPipelineActive = isSystemAudioServiceRunning && (
                isSystemAudioPlayingNow ||
                systemPipeline.isSpeechDetected ||
                isSystemCloudTranscribing ||
                isSystemTranscribing ||
                !speakerPartialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )

            let recentSpeakerActivity = isSystemAudioServiceRunning && (
                isSystemAudioRecentlyActiveForAttribution ||
                isSystemAudioFlowing ||
                isSystemCloudTranscribing ||
                isSystemTranscribing ||
                !speakerPartialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                !confirmedSpeakerTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )

            let overlapsSpeakerText = Self.shouldSuppressMicDuplicateInterviewer(
                micText: text,
                systemTexts: liveSystemTranscriptCandidates(),
                systemAudioEnabled: isSystemAudioServiceRunning,
                recentSystemActivity: recentSpeakerActivity
            )

            if (speakerPipelineActive || overlapsSpeakerText) && !text.isEmpty {
                partialTranscript = ""
                reconcileCandidateLiveTranscriptSuppression()
                return
            }
            partialTranscript = text
        } else {
            speakerPartialTranscript = text
        }

        reconcileCandidateLiveTranscriptSuppression()
    }

    private func beginCloudRequest(for source: AudioSource) {
        let turn = turnAssembly(for: source)
        turn.cloudInFlightCount += 1
        refreshCloudTranscribing()
    }

    private func endCloudRequest(for source: AudioSource) {
        let turn = turnAssembly(for: source)
        turn.cloudInFlightCount = max(0, turn.cloudInFlightCount - 1)
        refreshCloudTranscribing()
    }

    private func refreshCloudTranscribing() {
        isCloudTranscribing = Self.isAnyCloudTranscriptionInFlight(
            micCount: micTurn.cloudInFlightCount,
            systemCount: systemTurn.cloudInFlightCount
        )
        isMicCloudTranscribing = micTurn.cloudInFlightCount > 0
        isSystemCloudTranscribing = systemTurn.cloudInFlightCount > 0
    }

    private func transcribeWithWhisperHybrid(
        samples: [Float],
        isFinal: Bool,
        source: AudioSource
    ) async throws -> TranscriptionEnvelope {
        let localResult = try await WhisperEngine.shared.transcribe(samples, isFinal: isFinal)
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
                AppLogger.stt.info("☁️ Whisper cloud rescue succeeded (\(rescueReason, privacy: .public))")
                return TranscriptionEnvelope(
                    result: cloudResult,
                    engine: .gpt4oMiniTranscribe,
                    failureReason: rescueReason
                )
            }
        } catch {
            AppLogger.stt.warning("☁️ Whisper cloud rescue failed: \(error.localizedDescription, privacy: .public)")
        }

        return localEnvelope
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

        let audioRMS = Self.computeRMS(samples)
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
            let latinRatio = Self.latinCharacterRatio(text)
            if latinRatio > 0.7 {
                AppLogger.stt.info("☁️ Detected romanized output for non-Latin language (\(String(format: "%.0f", latinRatio * 100))% Latin) — triggering cloud rescue")
                return "romanized_non_latin"
            }
        }

        return nil
    }

    /// Returns the ratio of Latin/ASCII alphabetic characters to total alphabetic characters.
    /// Used to detect when Whisper outputs romanized text for a non-Latin language.
    nonisolated private static func latinCharacterRatio(_ text: String) -> Double {
        let alphabetic = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard !alphabetic.isEmpty else { return 0 }
        let latin = alphabetic.filter { $0.value < 0x0250 } // Basic Latin + Latin Extended
        return Double(latin.count) / Double(alphabetic.count)
    }

    private func likelyTechnicalTranscript(_ text: String) -> Bool {
        let analysis = QuestionClassifier.shared.analyze(text)
        let category = analysis.category
        if category == .technical || category == .systemDesign || category == .caseStudy {
            return true
        }

        let lower = text.lowercased()
        let keywords = [
            "api", "sdk", "algorithm", "latency", "database", "swiftui",
            "whisper", "openai", "gemini", "screencapturekit", "xcode",
            "architecture", "microservice", "cache", "protocol"
        ]
        return keywords.contains(where: lower.contains)
    }

    private func postProcessTranscript(_ text: String) -> String {
        var output = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !output.isEmpty else { return output }

        for (needle, replacement) in transcriptionLexicon().sorted(by: { $0.key.count > $1.key.count }) {
            let escaped = NSRegularExpression.escapedPattern(for: needle)
            let pattern: String
            if needle.contains(" ") {
                pattern = "(?i)\\b\(escaped)\\b"
            } else {
                pattern = "(?i)\\b\(escaped)\\b"
            }

            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(output.startIndex..<output.endIndex, in: output)
            output = regex.stringByReplacingMatches(in: output, range: range, withTemplate: replacement)
        }

        return output
    }

    private func transcriptionLexicon() -> [String: String] {
        var lexicon: [String: String] = [
            "api": "API",
            "sdk": "SDK",
            "ui": "UI",
            "ux": "UX",
            "ios": "iOS",
            "ipados": "iPadOS",
            "macos": "macOS",
            "swift": "Swift",
            "swift ui": "SwiftUI",
            "swiftui": "SwiftUI",
            "uikit": "UIKit",
            "appkit": "AppKit",
            "open ai": "OpenAI",
            "openai": "OpenAI",
            "gpt": "GPT",
            "gemini": "Gemini",
            "whisper": "Whisper",
            "whisper kit": "WhisperKit",
            "whisperkit": "WhisperKit",
            "screen capture kit": "ScreenCaptureKit",
            "screencapturekit": "ScreenCaptureKit",
            "xcode": "Xcode",
            "json": "JSON",
            "http": "HTTP",
            "https": "HTTPS",
            "tcp": "TCP",
            "udp": "UDP",
            "grpc": "gRPC",
            "sql": "SQL",
            "aws": "AWS",
            "gcp": "GCP",
        ]

        let profile = ProfileManager.shared.activeProfile
        let profileTerms = [
            profile.companyName,
            profile.role,
            profile.industry,
            profile.profileName,
        ]

        for term in profileTerms where !term.isEmpty {
            lexicon[term.lowercased()] = term
        }

        for token in extractSpecialTerms(from: profile.extraContext + " " + profile.jobDescription + " " + profile.jobPostURL) {
            lexicon[token.lowercased()] = token
        }

        return lexicon
    }

    private func extractSpecialTerms(from text: String) -> Set<String> {
        let separators = CharacterSet.alphanumerics.inverted.subtracting(CharacterSet(charactersIn: "+#.-_/"))
        let tokens = text.components(separatedBy: separators)

        return Set(tokens.filter { token in
            guard token.count >= 2 else { return false }
            return token.contains(where: \.isUppercase) || token.contains(where: \.isNumber) || token.contains("+") || token.contains("#")
        })
    }

    private func rollbackDuplicate(for source: AudioSource, text: String) {
        let turn = turnAssembly(for: source)
        turn.removeTrailingSegment(text)
        setPartialTranscript(turn.confirmedText, for: source)
    }

    private func liveSystemTranscriptCandidates() -> [String] {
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

    private func reconcileCandidateLiveTranscriptSuppression() {
        guard !isReconcilingCandidateLiveTranscript else { return }
        isReconcilingCandidateLiveTranscript = true
        defer { isReconcilingCandidateLiveTranscript = false }

        let speakerIsActive = isSystemAudioServiceRunning && (
            systemPipeline.isSpeechDetected ||
            isSystemAudioPlayingNow ||
            isSystemCloudTranscribing ||
            isSystemTranscribing ||
            !speakerPartialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
        let micDominant = Self.isMicDominantForSpeakerPriority(
            micLevel: micLevel,
            systemAudioLevel: systemAudioLevel
        )
        let shouldSuppressLiveTranscript = Self.shouldSuppressCandidateLiveTranscript(
            candidateText: partialTranscript,
            speakerTexts: liveSystemTranscriptCandidates(),
            systemAudioEnabled: isSystemAudioServiceRunning,
            speakerIsActive: speakerIsActive,
            micDominant: micDominant
        )

        if isCandidateLiveTranscriptSuppressed != shouldSuppressLiveTranscript {
            isCandidateLiveTranscriptSuppressed = shouldSuppressLiveTranscript
        }

        if shouldSuppressLiveTranscript && !partialTranscript.isEmpty {
            partialTranscript = ""
            AppLogger.stt.debug("🔇 Candidate live transcript hidden while speaker owns the turn")
        }

        if let lastMicTranscription,
           Self.shouldRollbackCandidateConfirmedTranscript(
                candidateText: lastMicTranscription.text,
                speakerTexts: provenSystemTranscriptCandidates(),
                systemAudioEnabled: isSystemAudioServiceRunning
           ) {
            rollbackDuplicate(for: .microphone, text: lastMicTranscription.text)
            self.lastMicTranscription = nil
            AppLogger.stt.info("🔇 Rolled back confirmed mic transcript after speaker confirmation")
        }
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

    /// Compute RMS energy of an audio buffer.
    nonisolated private static func computeRMS(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sumOfSquares = samples.reduce(Float(0)) { $0 + $1 * $1 }
        return sqrt(sumOfSquares / Float(samples.count))
    }

    nonisolated static func isMicDominantForSpeakerPriority(
        micLevel: Float,
        systemAudioLevel: Float
    ) -> Bool {
        let micHasAbsoluteSpeech = micLevel > AppConfig.vadThreshold * 2.0
        let micIsDominant = micLevel > systemAudioLevel * 1.5
        return micHasAbsoluteSpeech || micIsDominant
    }

    /// Jaccard word-overlap similarity between two texts (0.0–1.0).
    nonisolated static func textSimilarity(_ a: String, _ b: String) -> Double {
        let wordsA = Set(a.lowercased().split(separator: " ").map(String.init))
        let wordsB = Set(b.lowercased().split(separator: " ").map(String.init))
        guard !wordsA.isEmpty || !wordsB.isEmpty else { return 0.0 }
        let intersection = wordsA.intersection(wordsB).count
        let union = wordsA.union(wordsB).count
        return Double(intersection) / Double(union)
    }

    nonisolated static func shouldRelabelMicAsInterviewer(
        systemAudioEnabled: Bool,
        recentSystemActivity: Bool,
        textSimilarity: Double,
        micRMS: Float,
        systemAudioLevel: Float,
        confidence: Float
    ) -> Bool {
        guard systemAudioEnabled else { return false }
        guard recentSystemActivity else { return false }

        // Use a much stricter threshold for non-English languages to prevent
        // false speaker relabeling. Jaccard word-overlap is unreliable for
        // non-Latin scripts (word boundaries differ, romanized fragments match accidentally).
        let isNonEnglish = WhisperModelResolver.currentLanguageCode() != "en"
        let similarityThreshold: Double = isNonEnglish ? 0.92 : 0.72

        // Only re-label when text is a near-exact duplicate of system audio (speaker bleed-through)
        if textSimilarity >= similarityThreshold {
            return true
        }

        // Very conservative energy check: only for extremely quiet mic + very low confidence
        // Disabled for non-English to prevent false positives with lower-confidence multilingual models
        if !isNonEnglish,
           micRMS <= max(systemAudioLevel * 0.8, AppConfig.systemAudioEnergyThreshold),
           confidence < 0.50 {
            return true
        }

        return false
    }

    nonisolated private static func normalizedComparisonText(_ text: String) -> String {
        text
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated static func candidateTextMatchesSpeakerText(
        _ candidateText: String,
        speakerTexts: [String]
    ) -> Bool {
        let normalizedMic = normalizedComparisonText(candidateText)
        guard !normalizedMic.isEmpty else { return false }

        let micWordCount = normalizedMic.split(separator: " ").count

        // Use stricter threshold for non-English to prevent false suppression
        let isNonEnglish = WhisperModelResolver.currentLanguageCode() != "en"
        // English threshold lowered from 0.72 → 0.65: catches more bleed-through fragments
        // while still allowing genuine simultaneous speech (different topic word sets).
        let suppressThreshold: Double = isNonEnglish ? 0.92 : 0.65

        let micWords = normalizedMic.split(separator: " ").map(String.init)

        for speakerText in speakerTexts {
            let normalizedSystem = normalizedComparisonText(speakerText)
            guard !normalizedSystem.isEmpty else { continue }

            if textSimilarity(normalizedMic, normalizedSystem) >= suppressThreshold {
                return true
            }

            // Substring containment: if the entire mic text (up to 10 words) appears
            // verbatim inside the speaker text, it's a fragment of the speaker's sentence.
            if !isNonEnglish,
               micWordCount <= 10,
               normalizedMic.count >= 6,
               (normalizedSystem.contains(normalizedMic) || normalizedMic.contains(normalizedSystem)) {
                return true
            }

            // One-sided containment ratio: if ≥60% of mic words appear in the system
            // text, it's almost certainly acoustic bleed-through — the mic picked up a
            // fragment of the speaker's audio. Jaccard misses this when mic text is short
            // relative to the full speaker utterance (e.g., 5 of 8 words = 0.625 < 0.72).
            if !isNonEnglish, micWordCount >= 3 {
                let systemWordSet = Set(normalizedSystem.split(separator: " ").map(String.init))
                let overlap = micWords.filter { systemWordSet.contains($0) }.count
                if Double(overlap) / Double(micWordCount) >= AppConfig.oneSidedContainmentThreshold {
                    return true
                }
            }
        }

        return false
    }

    nonisolated static func shouldSuppressCandidateLiveTranscript(
        candidateText: String,
        speakerTexts: [String],
        systemAudioEnabled: Bool,
        speakerIsActive: Bool,
        micDominant: Bool
    ) -> Bool {
        guard systemAudioEnabled else { return false }
        guard speakerIsActive else { return false }
        // NOTE: micDominant is intentionally NOT used as a bypass here.
        // Loud speaker bleed-through through the Mac mic can reach energy levels
        // that look "dominant" over the ScreenCaptureKit system audio signal, but
        // the text is still the speaker's words. Genuine candidate speech would
        // produce different words, so the text-similarity check below is safe.
        return candidateTextMatchesSpeakerText(candidateText, speakerTexts: speakerTexts)
    }

    nonisolated static func shouldRollbackCandidateConfirmedTranscript(
        candidateText: String,
        speakerTexts: [String],
        systemAudioEnabled: Bool
    ) -> Bool {
        guard systemAudioEnabled else { return false }
        return candidateTextMatchesSpeakerText(candidateText, speakerTexts: speakerTexts)
    }

    nonisolated static func shouldSuppressMicDuplicateInterviewer(
        micText: String,
        systemTexts: [String],
        systemAudioEnabled: Bool,
        recentSystemActivity: Bool
    ) -> Bool {
        guard systemAudioEnabled else { return false }
        guard recentSystemActivity else { return false }
        return candidateTextMatchesSpeakerText(micText, speakerTexts: systemTexts)
    }

    // MARK: - Turn Commit (Accumulated Transcript → ConversationTurn)

    /// Schedule a delayed commit of the accumulated transcript.
    /// If speech resumes before the timer fires, the timer is cancelled (in handleAudioChunk).
    /// Cloud engines get a longer window to allow the API round-trip to complete before
    /// the timer fires with an empty buffer.
    private func scheduleTurnCommit(source: AudioSource, delayOverride: TimeInterval? = nil) {
        let turn = turnAssembly(for: source)
        let delay = delayOverride ?? Self.commitDelay(
            engine: currentTranscriptionEngine(),
            hasConfirmedText: turn.hasConfirmedText
        )

        if source == .microphone {
            turnCommitTask?.cancel()
            turnCommitTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self else { return }
                self.commitPendingTurn(source: .microphone)
            }
        } else {
            speakerTurnCommitTask?.cancel()
            speakerTurnCommitTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self else { return }
                self.commitPendingTurn(source: .systemAudio)
            }
        }
    }

    /// Returns the currently selected transcription engine from UserDefaults.
    private func currentTranscriptionEngine() -> TranscriptionEngine {
        let raw = UserDefaults.standard.string(forKey: "transcriptionEngine")
            ?? TranscriptionEngine.whisper.rawValue
        return TranscriptionEngine(rawValue: raw) ?? .whisper
    }

    /// Commit the accumulated transcript as a final ConversationTurn and clear the buffer.
    private func commitPendingTurn(source: AudioSource) {
        let text: String
        if source == .microphone {
            text = confirmedMicTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
            confirmedMicTranscript = ""
            turnCommitTask?.cancel()
            turnCommitTask = nil
        } else {
            text = confirmedSpeakerTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
            confirmedSpeakerTranscript = ""
            speakerTurnCommitTask?.cancel()
            speakerTurnCommitTask = nil
        }

        guard !text.isEmpty else {
            // Timer fired before the transcription result arrived (race condition).
            // Always set the deferred flag — when the result eventually comes in, the
            // final-transcription completion handler will detect it and commit immediately.
            // We can't gate this on an in-flight task reference because partial and final
            // task lifecycles are now independent and may settle in either order.
            if source == .microphone {
                micCommitDeferredPending = true
                AppLogger.stt.warning("⚠️ Mic commit timer fired with empty buffer — deferring until transcription arrives")
            } else {
                speakerCommitDeferredPending = true
                AppLogger.stt.warning("⚠️ Speaker commit timer fired with empty buffer — deferring until transcription arrives")
            }
            return
        }

        let turn = turnAssembly(for: source)
        let hasLiveSpeakerText = !speakerPartialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let recentSpeakerActivity = isSystemAudioRecentlyActiveForAttribution || isSystemAudioFlowing || hasLiveSpeakerText || isSystemCloudTranscribing || isSystemTranscribing

        if source == .microphone,
           Self.shouldSuppressMicDuplicateInterviewer(
                micText: text,
                systemTexts: liveSystemTranscriptCandidates(),
                systemAudioEnabled: isSystemAudioServiceRunning,
            recentSystemActivity: recentSpeakerActivity
           ) {
            partialTranscript = ""
            turn.speakerOverride = .interviewer
            turn.finalState = .committed
            AppLogger.stt.info("🔇 Suppressed mic turn that overlaps live speaker/system transcript")
            return
        }

        let analysis = QuestionClassifier.shared.analyze(text)
        let category = analysis.category

        // Speaker labeling
        let speaker = Self.inferredSpeaker(
            text: text,
            category: category,
            systemAudioEnabled: isSystemAudioServiceRunning,
            source: source,
            speakerOverride: turn.speakerOverride
        )

        let conversationTurn = ConversationTurn(
            speaker: speaker,
            text: text,
            confidence: turnAssembly(for: source).confidence,
            detectedLanguage: turnAssembly(for: source).detectedLanguage,
            questionCategory: category,
            utteranceIntent: analysis.intent
        )

        let speakerName = speaker == .interviewer ? "SPEAKER" : "CANDIDATE"
        let srcName = source == .microphone ? "🎤" : "🔊"
        AppLogger.stt.info("📢 \(srcName) COMMITTED Turn: \"\(conversationTurn.text.prefix(60), privacy: .public)…\" speaker=\(speakerName, privacy: .public)")
        
        // Feed candidate turns to confidence analyzer for real-time delivery coaching
        if speaker == .candidate {
            let pipeline = source == .microphone ? micPipeline : systemPipeline
            let duration = pipeline.speechStartTime.map { Date().timeIntervalSince($0) }
            SpeechConfidenceAnalyzer.shared.analyze(segment: text, speakingDuration: duration)
        }

        // IMPORTANT: Clear partial state BEFORE publishing the final turn event.
        // This ensures the UI evaluates the layout (hiding the live bubble and showing the
        // committed history bubble) in a single pass, preventing the bubble from flashing
        // briefly before disappearing.
        if source == .microphone {
            self.lastMicCommitTime = Date()
            self.partialTranscript = ""
        } else {
            self.lastSpeakerCommitTime = Date()
            self.speakerPartialTranscript = ""
        }

        EventBus.shared.publish(.transcriptionFinal(conversationTurn))

        reconcileCandidateLiveTranscriptSuppression()
        turnAssembly(for: source).speakerOverride = nil
        turnAssembly(for: source).finalState = .committed
        AppLogger.stt.debug("💬 Turn committed — partial cleared immediately")
    }

    /// Cancel all pending turn commit tasks.
    private func cancelTurnCommitTimers() {
        turnCommitTask?.cancel()
        turnCommitTask = nil
        speakerTurnCommitTask?.cancel()
        speakerTurnCommitTask = nil
    }

    nonisolated static func commitDelay(engine: TranscriptionEngine, hasConfirmedText: Bool) -> TimeInterval {
        if hasConfirmedText {
            return AppConfig.postTranscriptionCommitDelay
        }

        return engine == .gpt4oMiniTranscribe
            ? AppConfig.cloudTurnCommitDelay
            : AppConfig.turnCommitDelay
    }

    nonisolated static func isAnyCloudTranscriptionInFlight(micCount: Int, systemCount: Int) -> Bool {
        micCount + systemCount > 0
    }

    nonisolated static func inferredSpeaker(
        text: String,
        category: QuestionCategory,
        systemAudioEnabled: Bool,
        source: AudioSource,
        speakerOverride: SpeakerLabel?
    ) -> SpeakerLabel {
        if let speakerOverride {
            return speakerOverride
        }

        // Hardware-based speaker separation:
        // Mic = you (candidate), System Audio = other person (speaker).
        // When system audio is OFF (mic-only mode), all speech is labeled as candidate.
        // The user can manually trigger AI responses via hotkey (⌥Space) in mic-only mode.
        return source == .systemAudio ? .interviewer : .candidate
    }

    // MARK: - Voice Delivery Analysis
    
    private func handlePitchUpdate(_ pitch: Float) {
        // Only track pitch while candidate is actively speaking to prevent noise from triggering pacing alerts
        guard micPipeline.isSpeechDetected else { return }
        
        pitchHistory.append(pitch)
        let maxCount = Int(AppConfig.metronomeAnalysisWindow / AppConfig.audioChunkDuration)
        if pitchHistory.count > maxCount {
            pitchHistory.removeFirst()
        }
        
        updateDeliveryState()
    }
    
    private func calculateWPM(text: String) {
        guard let startTime = micPipeline.speechStartTime else { return }
        let elapsed = Date().timeIntervalSince(startTime)
        let wordCount = text.split { $0.isWhitespace || $0.isPunctuation }.count
        
        if elapsed > 1.0 && wordCount > 2 {
            lastWPM = (Double(wordCount) / elapsed) * 60.0
            updateDeliveryState()
        }
    }
    
    private func updateDeliveryState() {
        // 1. Check Pacing
        if lastWPM > AppConfig.metronomeMaxWPM {
            voiceDeliveryState = .tooFast
            return
        }
        
        // 2. Check Monotone (Tone Variance)
        if pitchHistory.count >= 10 {
            let mean = pitchHistory.reduce(0, +) / Float(pitchHistory.count)
            let variance = pitchHistory.reduce(0) { $0 + pow($1 - mean, 2) } / Float(pitchHistory.count)
            let stdDev = sqrt(variance)
            
            if stdDev < AppConfig.metronomeMonotoneThreshold {
                voiceDeliveryState = .monotone
                return
            }
        }
        
        voiceDeliveryState = .good
    }
}
