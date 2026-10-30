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
    /// The meeting is still open but nothing is being heard, transcribed or
    /// answered. See ``pauseListening()``.
    @Published public private(set) var isPaused = false
    /// The user is muted in the call app, so the microphone lane is closed and
    /// its audio dropped. See `STTService+CallMute.swift`.
    @Published public internal(set) var isMicrophonePausedForCallMute = false
    /// Until when the last "muted" report holds. The monitor renews it every
    /// check; if the monitor stops, it lapses and the microphone comes back.
    var callMuteExpiresAt: Date?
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
    /// Speaker RMS for the level bars. Throttled like `micLevel`; decisions
    /// inside this service read `liveSystemAudioLevel`, which is never stale.
    @Published public private(set) var systemAudioLevel: Float = 0.0
    private var liveSystemAudioLevel: Float = 0.0
    private var lastSystemLevelPublication = Date.distantPast
    /// Real-time RMS energy of the microphone, updated every audio chunk.
    /// Drives the live audio level bars in the candidate transcript bubble.
    @Published public private(set) var micLevel: Float = 0.0
    private var lastMicLevelPublication = Date.distantPast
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
    private var preloadTask: Task<Void, Never>?
    private var candidateAttributionDeferralStartedAt: Date?

    static let streamingUnavailableWarning =
        "Live transcription is unavailable. Choose another transcription model in Settings → Audio & Models."
    static let streamingDroppedWarning =
        "Live transcription was interrupted. Choose another transcription model in Settings → Audio & Models."
    /// A lost connection is not a model problem: telling an offline user to
    /// switch models sent them to Settings for something Settings cannot fix.
    static let offlineWarning =
        "You're offline. Live captions and answers resume automatically when you reconnect."
    /// Settings cannot fix a lost connection, so these banners carry no button.
    static func isOfflineWarning(_ message: String?) -> Bool {
        message == offlineWarning || message == offlineLocalWarning
    }

    /// On-device engines keep transcribing offline; only answers stop.
    static let offlineLocalWarning =
        "You're offline. Captions continue on this Mac; answers resume when you reconnect."

    /// Live captions stopped because the credits and the meeting reserve ran
    /// out. The relay refuses the next lane renewal; changing the model would
    /// not help, so this names the real cause and points at the top-up strip.
    static let creditsStoppedWarning =
        "You're out of credits, so live captions stopped. Add credits to resume."

    /// The meeting started while AI access was limited (signed out, or no
    /// credits left): captions work, answers will not. The pre-meeting check
    /// said so; this keeps saying so once the panel is gone.
    static let aiLimitedWarning =
        "AI answers are unavailable — sign in or add credits to get answers."

    /// Warnings that Settings cannot fix get no Settings button.
    static func warningOpensSettings(_ message: String) -> Bool {
        !isOfflineWarning(message) && message != creditsStoppedWarning && message != aiLimitedWarning
    }

    /// Credits were just added: captions that stopped for lack of them come back now.
    func resumeLiveCaptionsAfterTopUp() {
        guard warningMessage == Self.creditsStoppedWarning else { return }
        warningMessage = nil
        streamingReconnectAttempts = 0
        scheduleStreamingReconnect()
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
    @Published public internal(set) var isProlongedSilence = false

    // MARK: - Diagnostics

    // Deliberately not `@Published`: both change on every system-audio chunk and
    // no view reads them, so publishing only invalidated the whole overlay.

    /// Total system audio chunks received (for debugging).
    public private(set) var totalSystemAudioChunks: Int = 0
    /// Diagnostic status string for logs.
    public private(set) var systemAudioDiagnostic: String = "Not started"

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

    /// Echo of the speaker can only begin while the speaker is audible: the
    /// candidate's turn started inside the speaker's sound, or the speaker is
    /// sounding now. Word overlap alone deleted real answers that reuse the
    /// question's words — "Yes, I can hear you." matched "Can you hear me
    /// okay?" on three of four words and was rolled back after it had streamed.
    ///
    /// A live lane ends its turn about a second after the words, and its turn
    /// can open on room noise long before them, so neither moment saw the
    /// speaker's sound when a loudspeaker played "What's your name? And where
    /// are you from?" into the mic: both lanes committed it, as two Speaker
    /// lines or a "You" copy. Mic speech heard *during* the speaker's, for
    /// longer than one chunk of overlap, is that echo too. An answer given
    /// right after the question overlaps it by one chunk at most.
    var micTurnCouldBeSpeakerBleed: Bool {
        micTurn.startedDuringSystemAudioActivity || isSystemAudioRecentlyActiveForAttribution
            || Self.micTurnOverlappedSpeaker(turnStartedAt: micTurn.startedAt, overlapAt: micSpeakerOverlapAt)
    }

    /// New words on the speaker's lane since its last commit.
    public var speakerHasNewWords: Bool {
        !speakerPartialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Sound on the speaker's lane after `date`. Raw energy, not the voice
    /// detector: that holds "speech" for 1.4s after the audio stops
    /// (`systemAudioVadHangoverMs`), so it reported the speaker still talking
    /// after their question had ended.
    public func speakerSoundedAfter(_ date: Date) -> Bool {
        lastSystemAudioEnergyTime.map { $0 > date.addingTimeInterval(0.1) } ?? false
    }

    /// Sound on the speaker's lane in the last chunk or so: they are talking
    /// right now, whether or not words have come back yet.
    public func speakerSounding(now: Date = Date()) -> Bool {
        lastSystemAudioEnergyTime.map { now.timeIntervalSince($0) <= 0.5 } ?? false
    }

    nonisolated static func micTurnOverlappedSpeaker(turnStartedAt: Date?, overlapAt: Date?) -> Bool {
        guard let turnStartedAt, let overlapAt else { return false }
        return overlapAt >= turnStartedAt.addingTimeInterval(-AppConfig.audioChunkDuration)
    }

    /// Chunks of mic speech, in a row, that must coincide with the speaker's
    /// before the mic counts as hearing them.
    nonisolated static let micSpeakerOverlapChunks = 2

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
    /// When the speaker's current burst of speech began, and when the mic last
    /// heard the candidate. Together they say whether the two overlapped.
    private var systemSpeechBurstStartedAt: Date?
    private var lastMicSpeechHeardAt: Date?
    private var micSpeechBurstStartedAt: Date?
    /// Mic speech heard while the speaker lane was speaking, in consecutive
    /// capture chunks, and when that last ran long enough to be their sound
    /// coming back through the room. See ``micTurnCouldBeSpeakerBleed``.
    private var micSpeakerOverlapRun = 0
    private var micSpeakerOverlapAt: Date?
    /// When the speaker's lane last produced words, live or final.
    var lastSpeakerTextAt: Date?
    private var lastStreamedCommitAt: [AudioSource: Date] = [:]
    /// End of the last committed turn on each live socket's audio clock. A new
    /// socket starts its clock at zero, so a connection clears its lane.
    private var lastStreamedTurnAudioEnd: [AudioSource: Double] = [:]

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
    private var lastMicTranscription: (text: String, time: Date, couldBeBleed: Bool)?
    
    /// Throttling for high-frequency Apple Speech partial updates (jitter prevention).
    private var lastApplePartialUpdateTime: [AudioSource: Date] = [:]
    private let applePartialThrottleInterval: TimeInterval = 0.166 // ~6Hz updates

    /// Whether live captions can be drafted on-device while a cloud engine owns
    /// the finals. Re-evaluated when a meeting starts and cleared if the lane
    /// ever fails, so one bad pass cannot keep costing latency all session.
    var isLocalDraftLaneAvailable: Bool = false

    private var pipelineLagPeakSeconds: TimeInterval = 0
    private var lastPipelineLagReport = Date.distantPast

    /// Whether both Flux sockets are live. False until they connect, and on any
    /// failure — the pipeline then behaves exactly as it does for Nova-3, so a
    /// server without `DEEPGRAM_API_KEY` degrades instead of going silent.
    private var isFluxConnected = false
    private var activeStreamingKind: DeepgramFluxEngine.StreamKind = .flux
    /// Batch transcriptions of speech a dead lane lost (recoverLostStreamingSpeech).
    private var lostSpeechRecoveryTasks: [UUID: (source: AudioSource, task: Task<Void, Never>)] = [:]
    /// Bumped when a meeting starts or stops. A transcription that began in
    /// one meeting must not land in the next: a lane-loss recovery started
    /// 1.5s before Stop came back 6s later and was committed as "You" in the
    /// meeting started in between.
    private var listeningEpoch = 0
    private var connectedFluxSources = Set<AudioSource>()
    /// Lanes whose socket is opening. Their audio already goes to the socket:
    /// routing it to the batch engine until the relay answered split the
    /// meeting's first sentence in two, half on each engine, 2–3s apart.
    private var startingFluxSources = Set<AudioSource>()
    private var requiredFluxSources = Set<AudioSource>()
    private var isFluxShutdownInProgress = false

    // MARK: Idle lane suspension
    //
    // Deepgram bills connected stream-time, so a socket held open over a silent
    // lane costs exactly as much as one carrying speech. In a two-party meeting
    // each lane is quiet for most of the call, which made live STT the single
    // largest line in the credit model by a wide margin.
    //
    // A lane whose local VAD has been quiet past `fluxIdleSuspendSeconds` closes
    // its socket; the relay finalizes its lease from server time and the meter
    // stops. Speech onset reopens it and replays the pre-roll ring.

    /// When each lane last carried speech, per the local VAD. The VAD runs on
    /// every chunk regardless of engine, so this stays accurate while suspended.
    private var fluxLaneLastSpeechAt: [AudioSource: Date] = [:]
    /// Lanes currently closed to save cost. Deliberately separate from
    /// `connectedFluxSources` so a suspension is never mistaken for a failure.
    private var suspendedFluxSources = Set<AudioSource>()
    /// Guards against a second resume being launched while the first is still
    /// opening its socket.
    private var resumingFluxSources = Set<AudioSource>()
    private var fluxIdleAuditTask: Task<Void, Never>?
    /// Session accounting, surfaced in the meeting report so the saving is
    /// visible rather than merely claimed.
    private(set) var fluxSuspendedSeconds: TimeInterval = 0
    private var fluxSuspendStartedAt: [AudioSource: Date] = [:]
    /// When each lane's current relay socket opened. The relay ends a socket at
    /// 110 seconds (Supabase caps an Edge Function worker at 150), so each lane
    /// is recycled on its own clock — see ``recycleAgedFluxLanes(now:)``.
    private var fluxLaneOpenedAt: [AudioSource: Date] = [:]
    private static let streamingReconnectDelays: [TimeInterval] = [1.5, 4, 10]
    /// Between single retries once the burst above is spent on a provider outage.
    static let streamingSlowReconnectDelay: TimeInterval = 60
    private var streamingReconnectAttempts = 0
    private var streamingReconnectTask: Task<Void, Never>?
    private var configurationRefreshTask: Task<Void, Never>?
    private var runningConfiguration: String?
    private var streamingGeneration = UUID()
    /// Latency trace only: sources whose current turn already logged its first live words.
    private var liveWordsLoggedSources: Set<AudioSource> = []

    private var isReconcilingCandidateLiveTranscript = false

    /// Window for text-similarity de-duplication.
    private let textDeduplicationWindow: TimeInterval = 8.0
    private var recentSystemFinals: [(text: String, time: Date)] = []

    /// Minimum word overlap to consider two transcriptions as duplicates.
    private let textSimilarityThreshold: Double = 0.50

    // MARK: - Voice Analysis State
    var pitchHistory: [Float] = []
    var lastWPM: Double = 0.0
    var speechPaceTracker = SpeechPaceTracker()
    var streamingPaceStartedAt: Date?
    /// When the candidate's live line last gained words. Delivery feedback
    /// is about the person's voice, so it only runs while they are talking.
    var lastCandidateWordsAt: Date?
    var lastCandidateWordsText = ""

    // MARK: - System Audio Mode Control

    /// Called by AppDelegate after SystemAudioCaptureService successfully starts (or fails).
    /// Clears a speaker-capture warning once the underlying problem is resolved.
    public func clearSystemAudioWarning() {
        guard warningMessage != nil else { return }
        warningMessage = nil
    }

    /// Falling back is automatic and leaves transcription working. It is not a
    /// user-actionable error, so it belongs in diagnostics rather than in the
    /// meeting UI. Also removes a fallback banner left by an older app build,
    /// while preserving unrelated permission and capture warnings.
    func handleStreamingFallbackNotice() {
        guard warningMessage == Self.streamingUnavailableWarning
                || warningMessage == Self.streamingDroppedWarning else { return }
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
                warningMessage = "Speaker audio could not start. Check Screen Recording access and your selected output device in Settings, then retry."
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

    /// Offline: say so, instead of letting the lanes exhaust their retries and
    /// blame the transcription model. Back online: clear it and reconnect —
    /// the retry budget may already be spent, and nothing else restarts it.
    func handleNetworkStatusChange(isOnline: Bool) {
        guard isListening else { return }
        let ownsWarning = warningMessage == nil
            || warningMessage == Self.offlineWarning
            || warningMessage == Self.offlineLocalWarning
            || warningMessage == Self.streamingUnavailableWarning
            || warningMessage == Self.streamingDroppedWarning
        if !isOnline {
            let engine = currentTranscriptionEngine()
            let onDevice = engine == .whisper || engine == .appleDictation
            if ownsWarning { warningMessage = onDevice ? Self.offlineLocalWarning : Self.offlineWarning }
            return
        }
        if ownsWarning { warningMessage = nil }
        guard !isPaused, !isFluxConnected, !isFluxShutdownInProgress,
              currentTranscriptionEngine().detectsEndOfTurn else { return }
        AppLogger.stt.info("⚡ Network back — reconnecting live transcription")
        streamingReconnectAttempts = 0
        scheduleStreamingReconnect()
    }

    /// Called by AppDelegate when SystemAudioCaptureService stops.
    public func deactivateSystemAudioMode() {
        guard isSystemAudioServiceRunning else { return }
        isSystemAudioServiceRunning = false
        
        // Restore warning message if we're still listening (meeting active)
        if isListening {
            warningMessage = "No system audio. Turn it on in Settings to capture the other speaker."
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

    // MARK: - Voice Activity Detection

    /// The two VAD state machines, reachable **without** the main actor.
    ///
    /// Detection is the largest single piece of per-chunk work (~0.85ms of the
    /// ~0.96ms this pipeline spends per 300ms chunk), and none of it needs main
    /// actor isolation: `VADProcessor` guards its own state — a `Mutex` inside
    /// the shared Rust core, an `NSLock` in the fallback — so the only property
    /// it actually requires from a caller is that frames arrive in capture
    /// order, because the detector is a state machine.
    ///
    /// The `EventBus` source queues already provide exactly that: one serial
    /// queue per source. Running detection there instead of after the hop to
    /// main means the decision reflects when the audio was *captured* rather
    /// than whenever the main queue got round to it.
    ///
    /// Held here rather than reached through `STTPipelineState.vad` because
    /// that type is `@MainActor` — which is the isolation this exists to avoid.
    /// Both still point at the same instances, so `pipeline.reset()` continues
    /// to reset the detector the source queue is using.
    nonisolated let vads = SourceVADProcessors()

    /// Nonisolated, `Sendable` home for the per-source detectors.
    public struct SourceVADProcessors: Sendable {
        let microphone = VADProcessor()

        /// System audio uses a lower threshold and a longer hangover: loopback
        /// audio is quieter than mic input and has codec/network gaps.
        let systemAudio = VADProcessor(
            energyThreshold: AppConfig.systemAudioVadThreshold,
            silenceHangoverMs: AppConfig.systemAudioVadHangoverMs
        )

        func processor(for source: AudioSource) -> VADProcessor {
            source == .microphone ? microphone : systemAudio
        }
    }

    // MARK: - Per-Source Pipeline State (reference type to avoid copying large speechFrames arrays)

    var micPipeline: STTPipelineState
    var systemPipeline: STTPipelineState

    // MARK: - Silence Coach
    var silenceTimerTask: Task<Void, Never>?
    var lastSpeechEndTime: Date?

    // MARK: - Private

    private var cancellables = Set<AnyCancellable>()

    // MARK: - Singleton

    public static let shared = STTService()
    private init() {
        // Both pipelines share the detector instances `vads` hands to the audio
        // queues, so a `reset()` through the pipeline and a `process()` on the
        // source queue act on the same state machine.
        micPipeline = STTPipelineState(vad: vads.microphone)
        systemPipeline = STTPipelineState(vad: vads.systemAudio)
    }

    // MARK: - Lifecycle

    public func startListening() {
        guard !isListening else { return }
        listeningEpoch += 1
        runningConfiguration = transcriptionConfigurationKey
        isListening = true
        resetVoiceAnalysis()
        // The network latency probe only runs while a meeting does; idling in
        // the menu bar should not be issuing periodic requests.
        NetworkMonitorService.shared.setMeetingActive(true)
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
        lastMicSpeechHeardAt = nil
        systemSpeechBurstStartedAt = nil
        micSpeechBurstStartedAt = nil
        micSpeakerOverlapRun = 0
        micSpeakerOverlapAt = nil
        lastSpeakerTextAt = nil
        lastStreamedCommitAt.removeAll()
        lastSpeakerSpeechEndTime = nil
        lastApplePartialUpdateTime.removeAll()

        // Resolve the draft lane *synchronously*, before any audio can arrive.
        // `isDraftLaneAvailable` only reads authorization status and the locale
        // list, so it needs no await; deciding this inside the async pre-load left
        // a window where the first speech segment of a meeting saw the flag as
        // false, took the billed cloud-partial path, and showed nothing live.
        // The pre-load re-evaluates it afterwards in case this is the very first
        // run and authorization was only just granted.
        refreshLocalDraftLaneAvailability()

        if !isSystemAudioServiceRunning {
            warningMessage = "Speaker capture is off. Microphone text is not attributed to you or the speaker; turn on System Audio for speaker transcripts and AI answers."
        }

        // Subscribe to microphone audio
        EventBus.shared.subscribeToAudioChunks { [weak self] chunk in
            guard let self else { return }
            // RMS *and* voice-activity detection stay off the main thread. This
            // queue is serial and per-source, which is the only ordering the
            // stateful detector needs; running it here means the decision
            // reflects capture time rather than post-queueing time, and the
            // main actor is handed a result instead of a workload.
            let precomputedRMS = STTService.computeRMS(.init(samples: chunk.samples))
            let decision = self.vads.microphone.process(chunk)
            DispatchQueue.main.async { [weak self] in
                self?.handleAudioChunk(
                    chunk,
                    precomputedRMS: precomputedRMS,
                    decision: decision,
                    source: .microphone
                )
            }
        }
        .store(in: &cancellables)

        // Subscribe to system audio (interviewer via ScreenCaptureKit)
        EventBus.shared.subscribeToSystemAudioChunks { [weak self] chunk in
            guard let self else { return }
            // System chunks use an independent serial source queue, so mic work
            // cannot delay them while each source remains strictly ordered.
            // RMS and detection both run here, off the @MainActor thread.
            let precomputedRMS = STTService.computeRMS(.init(samples: chunk.samples))
            let decision = self.vads.systemAudio.process(chunk)
            DispatchQueue.main.async { [weak self] in
                self?.handleAudioChunk(
                    chunk,
                    precomputedRMS: precomputedRMS,
                    decision: decision,
                    source: .systemAudio
                )
            }
        }
        .store(in: &cancellables)

        // Subscribe to pitch/level for monotone detection and the level meter.
        //
        // The filter is not cosmetic: without it this subscriber received every
        // event on the main queue — including both audio-chunk streams, each
        // carrying a 4800-sample array — purely to pattern-match and drop them.
        // Now they are discarded on the publishing thread. The handler already
        // runs on main, so the inner `Task { @MainActor }` hops are gone too.
        EventBus.shared.subscribe(
            filter: { event in
                switch event {
                case .audioPitchReady, .audioLevel: return true
                default: return false
                }
            }
        ) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch event {
                case .audioPitchReady(let pitch): self.handlePitchUpdate(pitch)
                case .audioLevel(let rms): self.publishMicLevel(rms)
                default: break
                }
            }
        }
        .store(in: &cancellables)

        EventBus.shared.subscribe(
            filter: { event in
                if case .networkStatusChanged = event { return true }
                return false
            }
        ) { [weak self] event in
            guard case .networkStatusChanged(let online) = event else { return }
            Task { @MainActor in self?.handleNetworkStatusChange(isOnline: online) }
        }
        .store(in: &cancellables)

        AppLogger.stt.info("✅ STTService: started listening (mic + system audio) — isSystemAudioServiceRunning=\(self.isSystemAudioServiceRunning)")
        
        startSilenceTimer()
        
        // ── Pre-load the selected engine in background ────────────────────
        // Without pre-loading, Whisper loads lazily on the FIRST speech segment
        // (blocking transcription for 20-60s). Pre-loading ensures the engine is
        // warm before the user speaks, and resets the silence clock after load.
        preloadTask?.cancel()
        preloadTask = Task { [weak self] in
            await self?.preloadCurrentEngine()
        }
    }

    public func stopListening() {
        listeningEpoch += 1
        for entry in lostSpeechRecoveryTasks.values { entry.task.cancel() }
        lostSpeechRecoveryTasks.removeAll()
        recentSystemFinals.removeAll()
        configurationRefreshTask?.cancel()
        configurationRefreshTask = nil
        runningConfiguration = nil
        preloadTask?.cancel()
        preloadTask = nil
        streamingReconnectTask?.cancel()
        streamingReconnectTask = nil
        streamingReconnectAttempts = 0
        guard isListening else { return }
        resetVoiceAnalysis()
        NetworkMonitorService.shared.setMeetingActive(false)
        
        // Commit any accumulated transcript before stopping
        commitPendingTurn(source: .systemAudio, allowAttributionDeferral: false)
        commitPendingTurn(source: .microphone, allowAttributionDeferral: false)

        // Defensive — `finishSpeechSegment` normally already closed these, but
        // a meeting can be stopped mid-utterance.
        endLocalDraftSession(source: .microphone)
        endLocalDraftSession(source: .systemAudio)
        disconnectFluxLanes()

        isListening      = false
        isPaused         = false
        callMuteExpiresAt = nil
        isMicrophonePausedForCallMute = false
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
        liveSystemAudioLevel = 0.0
        lastMicSpeechEndTime = nil
        lastMicSpeechHeardAt = nil
        systemSpeechBurstStartedAt = nil
        micSpeechBurstStartedAt = nil
        micSpeakerOverlapRun = 0
        micSpeakerOverlapAt = nil
        lastSpeakerTextAt = nil
        lastStreamedCommitAt.removeAll()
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

    // MARK: - Pause

    /// Stop hearing the meeting without ending it.
    ///
    /// Everything that costs money is closed, not idled: both streaming lanes
    /// disconnect (the relay bills connected seconds, and finalizes the lease
    /// from server time as soon as the socket closes), incoming audio is dropped
    /// before it can reach any engine or the batch path, and no turn can be
    /// committed, so nothing is sent for an answer. Speech that was already in
    /// progress is committed first, exactly as Stop does, so pausing never
    /// loses what was said just before.
    public func pauseListening() {
        guard isListening, !isPaused else { return }
        isPaused = true
        resetVoiceAnalysis()

        commitPendingTurn(source: .systemAudio, allowAttributionDeferral: false)
        commitPendingTurn(source: .microphone, allowAttributionDeferral: false)
        endLocalDraftSession(source: .microphone)
        endLocalDraftSession(source: .systemAudio)

        preloadTask?.cancel()
        preloadTask = nil
        disconnectFluxLanes()

        micPipeline.reset()
        systemPipeline.reset()
        micTurn.reset()
        systemTurn.reset()
        cancelTurnCommitTimers()
        partialTranscript = ""
        speakerPartialTranscript = ""
        isSpeechDetected = false
        isSpeakerSpeechActive = false
        micLevel = 0.0
        systemAudioLevel = 0.0
        liveSystemAudioLevel = 0.0
        stopSilenceTimer()
        AppLogger.stt.info("⏸ STTService: paused — lanes closed, audio dropped")
    }

    /// Start hearing the meeting again after ``pauseListening()``.
    public func resumeListening() {
        guard isListening, isPaused else { return }
        runningConfiguration = transcriptionConfigurationKey
        isPaused = false
        resetVoiceAnalysis()
        startSilenceTimer()
        preloadTask?.cancel()
        preloadTask = Task { [weak self] in
            // A resume right after pausing can land while the lanes are still
            // finalizing; reconnecting mid-teardown would race the relay.
            while let self, self.isFluxShutdownInProgress, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
            }
            await self?.preloadCurrentEngine()
        }
        AppLogger.stt.info("▶️ STTService: resumed")
    }

    private var transcriptionConfigurationKey: String {
        "\(currentTranscriptionRoutingMode().rawValue):\(currentTranscriptionEngine(for: .microphone).rawValue):\(currentTranscriptionEngine(for: .systemAudio).rawValue):\(isSystemAudioServiceRunning):\(isMicrophoneTranscriptionEnabled)"
    }

    /// Settings › Audio Sources › "Transcribe my voice". Off shows only the
    /// other side of the meeting and keeps the microphone out of STT entirely.
    static let transcribeMicrophoneKey = "transcribeMicrophone"

    /// Whether the microphone lane is transcribed right now.
    var isMicrophoneTranscriptionEnabled: Bool {
        Self.shouldTranscribeMicrophone(
            userEnabled: UserDefaults.standard.object(forKey: Self.transcribeMicrophoneKey) as? Bool ?? true,
            systemAudioRunning: isSystemAudioServiceRunning
        )
    }

    /// Turning the user's voice off only means "speaker only" while there is a
    /// speaker lane. Without system audio the microphone is the only thing the
    /// app hears (an in-person meeting), and dropping it would leave the
    /// meeting silent, so it keeps transcribing.
    nonisolated static func shouldTranscribeMicrophone(userEnabled: Bool, systemAudioRunning: Bool) -> Bool {
        userEnabled || !systemAudioRunning
    }

    /// A mode picker changes routing immediately. Rebuild its sockets too, or a
    /// local-to-cloud change silently stays on the much slower batch fallback.
    public func refreshTranscriptionConfiguration() {
        configurationRefreshTask?.cancel()
        configurationRefreshTask = Task { [weak self] in
            // Coalesce the routing picker and its companion engine change.
            await Task.yield()
            guard let self, !Task.isCancelled, isListening,
                  runningConfiguration != transcriptionConfigurationKey else { return }
            guard !isPaused else { return } // Resume resolves the latest choice.
            AppLogger.stt.info("Reconfiguring live transcription after settings change")
            pauseListening()
            resumeListening()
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
        guard isListening, !Task.isCancelled else { return }
        let engine = currentTranscriptionEngine()
        isLocalDraftLaneAvailable = false

        if currentTranscriptionRoutingMode() == .smartSaver {
            // The interviewer's lane does not need the microphone's model. It
            // used to wait for it: a cold Whisper load (~28s measured on an M1)
            // pushed the live lane back, and the first question went through
            // the slow batch path. Open it while Whisper loads.
            async let whisperReady: Void = {
                guard !(await WhisperEngine.shared.isLoaded(WhisperModelResolver.resolvedModel())) else { return }
                await MainActor.run { self.isModelLoading = true }
                try? await WhisperEngine.shared.loadModel(
                    WhisperModelResolver.resolvedModel(),
                    retry: await self.shouldRetryFailedWhisperLoad()
                )
                await MainActor.run { self.isModelLoading = false }
            }()
            if isSystemAudioServiceRunning {
                // Soniox: 2.4 credits per lane-minute against Nova-3's 5.76,
                // and it keeps foreign speech intact on an English meeting.
                await connectStreamingLanes(kind: .soniox)
            }
            await whisperReady
            guard isListening, !Task.isCancelled else { return }
            lastSpeechEndTime = Date()
            return
        }

        switch engine {
        case .whisper:
            let alreadyLoaded = await WhisperEngine.shared.isLoaded(WhisperModelResolver.resolvedModel())
            guard isListening, !Task.isCancelled else { return }
            guard !alreadyLoaded else {
                AppLogger.stt.info("⚡ Whisper already loaded — skipping pre-load")
                lastSpeechEndTime = Date()
                return
            }
            AppLogger.stt.info("⏳ Pre-loading Whisper model…")
            isModelLoading = true
            do {
                try await WhisperEngine.shared.loadModel(
                    WhisperModelResolver.resolvedModel(),
                    retry: shouldRetryFailedWhisperLoad()
                )
                isModelLoading = false
                guard isListening, !Task.isCancelled else { return }
                AppLogger.stt.info("✅ Whisper pre-load complete")
            } catch {
                AppLogger.stt.error("❌ Whisper pre-load failed: \(error.localizedDescription)")
                isModelLoading = false
            }
            // Reset silence clock — countdown starts from NOW (model ready)
            lastSpeechEndTime = Date()
            
        case .appleDictation:
            await prepareAppleSpeechLanes(announce: true)
            guard isListening, !Task.isCancelled else { return }
            lastSpeechEndTime = Date()

        case .nova3:
            // Nova-3 now owns the live WebSocket transcript. Keep the Apple
            // lane ready as a bounded fallback if relay admission fails.
            await connectStreamingLanes(kind: .nova3)
            guard isListening, !Task.isCancelled else { return }
            if !isFluxConnected {
                await prepareAppleSpeechLanes(announce: false)
                guard isListening, !Task.isCancelled else { return }
                refreshLocalDraftLaneAvailability()
            }
            lastSpeechEndTime = Date()

        case .deepgramFlux:
            await connectFluxLanes()
            guard isListening, !Task.isCancelled else { return }
            lastSpeechEndTime = Date()

        case .soniox:
            await connectStreamingLanes(kind: .soniox)
            guard isListening, !Task.isCancelled else { return }
            lastSpeechEndTime = Date()
        }
    }

    /// A load that failed earlier (low disk or memory at launch, say) blocks
    /// every later attempt until Retry in Settings. Starting a meeting is an
    /// explicit request, so it tries once more; a download the user paused
    /// stays paused, and per-chunk loads still never retry.
    private func shouldRetryFailedWhisperLoad() -> Bool {
        WhisperState.shared.phase == .failed
    }

    // MARK: - Deepgram Flux

    private func connectFluxLanes() async {
        await connectStreamingLanes(kind: .flux)
    }

    private func connectStreamingLanes(kind: DeepgramFluxEngine.StreamKind) async {
        guard isListening, !Task.isCancelled else { return }
        let languageHint = WhisperModelResolver.currentLanguageCode()
        var sources: [AudioSource]
        if currentTranscriptionRoutingMode() == .smartSaver {
            sources = isSystemAudioServiceRunning ? [.systemAudio] : []
        } else {
            sources = isSystemAudioServiceRunning ? [.microphone, .systemAudio] : [.microphone]
        }
        if !isMicrophoneTranscriptionEnabled {
            sources.removeAll { $0 == .microphone }
        }
        guard !sources.isEmpty else { return }
        // Before any lane opens: resumes and recycles reuse the same list.
        STTVocabulary.refresh()
        requiredFluxSources = Set(sources)
        connectedFluxSources.removeAll()
        startingFluxSources = Set(sources)
        isFluxConnected = false
        activeStreamingKind = kind
        streamingGeneration = UUID()
        isFluxShutdownInProgress = false
        // A rebuilt lane set starts unsuspended; the idle audit re-suspends any
        // lane that is still quiet within one threshold.
        suspendedFluxSources.removeAll()
        resumingFluxSources.removeAll()
        fluxSuspendStartedAt.removeAll()
        let connectedAt = Date()
        for source in sources {
            fluxLaneLastSpeechAt[source] = connectedAt
            fluxLaneOpenedAt[source] = connectedAt
        }

        do {
            let accessToken = try await SupabaseService.shared.getAccessToken()
            guard isListening, !Task.isCancelled else { return }
            await installFluxHandlers(for: sources)
            guard isListening, !Task.isCancelled else { return }
            for source in sources {
                try await DeepgramFluxEngine.engine(for: kind, source: source).connect(
                    accessToken: accessToken,
                    languageHint: languageHint
                )
                guard isListening, !Task.isCancelled else {
                    disconnectFluxLanes()
                    return
                }
            }

            // Deliberately NOT setting `isFluxConnected` here. `resume()` returns
            // immediately whether or not the handshake succeeds, so setting it
            // optimistically meant a rejected request (a bad query parameter, an
            // expired key) still routed all audio into a dead socket while
            // disabling the batch fallback — silence, with no error raised. The
            // `Connected` frame flips the flag instead.
            AppLogger.stt.info("⚡ \(kind.logName, privacy: .public) connecting (\(languageHint, privacy: .public))…")
            scheduleStreamingHandshakeDeadline()

            // Prepare the batch path's draft lane too: it stays in charge until
            // the socket confirms, and takes over again if it ever drops.
            await prepareAppleSpeechLanes(announce: false)
            guard isListening, !Task.isCancelled else {
                disconnectFluxLanes()
                return
            }
            refreshLocalDraftLaneAvailability()
        } catch {
            isFluxConnected = false
            connectedFluxSources.removeAll()
            disconnectFluxLanes()
            guard isListening, !Task.isCancelled else { return }
            AppLogger.stt.error("⚡ \(kind.logName, privacy: .public) unavailable, falling back to batch transcription: \(error.localizedDescription, privacy: .public)")
            handleStreamingFallbackNotice()
            // The batch path still needs its on-device draft lane resolved.
            await prepareAppleSpeechLanes(announce: false)
            guard isListening, !Task.isCancelled else { return }
        }
    }

    private func installFluxHandlers(for sources: [AudioSource]) async {
        let generation = streamingGeneration
        for source in sources {
            let engine = Self.streamingEngine(for: source, kind: activeStreamingKind)
            await engine.setOnEvent { @Sendable [weak self] event in
                Task { @MainActor in
                    guard self?.streamingGeneration == generation else { return }
                    self?.handleFluxEvent(event, source: source)
                }
            }
        }
    }

    nonisolated static func fluxEngine(for source: AudioSource) -> DeepgramFluxEngine {
        source == .microphone ? .microphone : .systemAudio
    }

    nonisolated static func streamingEngine(
        for source: AudioSource,
        kind: DeepgramFluxEngine.StreamKind
    ) -> DeepgramFluxEngine {
        DeepgramFluxEngine.engine(for: kind, source: source)
    }

    func handleFluxEvent(_ event: DeepgramFluxEngine.Event, source: AudioSource, now: Date = Date()) {
        let turn = turnAssembly(for: source)

        switch event {
        case .connected(let readiness):
            lastStreamedTurnAudioEnd[source] = nil
            handleStreamingConnection(readiness, source: source)

        case .disconnected(let reason):
            handleStreamingDisconnection(reason, source: source)

        case .turnStarted:
            // The local onset may precede the provider's StartOfTurn by several
            // words. Preserve it so the opening words and duration match.
            if source == .microphone, streamingPaceStartedAt == nil {
                beginStreamingVoiceDelivery(now: now)
            }
            // Fresh turn, fresh loudness measurement — otherwise the peak from a
            // previous turn decides this turn's speaker attribution.
            turn.lastSegmentRMS = 0
            if turn.startedAt == nil {
                turn.startedAt = streamedTurnOnset(for: source)
                if source == .microphone {
                    turn.startedDuringSystemAudioActivity = isSystemAudioRecentlyActiveForAttribution
                }
            }
            turn.finalState = .streaming

        case .draft(let text), .eagerEnd(let text):
            if !text.isEmpty, !liveWordsLoggedSources.contains(source) {
                liveWordsLoggedSources.insert(source)
                AppLogger.stt.info("⏱ first live words (\(source == .microphone ? "mic" : "system", privacy: .public))")
            }
            // Flux revises freely inside a turn, so this is the same kind of
            // hypothesis the local draft lane produces — show it, do not commit it.
            applyStreamingPartial(fullPartial: text, processedText: text, source: source, now: now)

        case .turnResumed:
            // The speaker was not finished. Nothing was committed on the eager
            // signal, so there is nothing to undo — just keep the row live.
            turn.finalState = .streaming

        case .turnEnded(let text, let confidence, let speakerID, let audioWindow):
            let end = StreamingTurnEnd(text: text, confidence: confidence, speakerID: speakerID, audioWindow: audioWindow)
            // After a lane outage the start of this sentence may still be on
            // the batch engine. Ending the turn first put the sentence's end
            // ahead of its middle, so wait for those to land.
            let earlier = batchTranscriptionsInFlight(for: source)
            guard !earlier.isEmpty else {
                finishStreamingTurn(end, source: source, now: now)
                break
            }
            AppLogger.stt.info("⏳ provider end-of-turn waits for \(earlier.count, privacy: .public) batch transcription(s) on this lane")
            Task { @MainActor [weak self] in
                for task in earlier { await task.value }
                self?.finishStreamingTurn(end, source: source, now: now)
            }
        }
    }

    private func handleStreamingConnection(_ readiness: DeepgramFluxEngine.Event.ConnectionReadiness, source: AudioSource) {
        // The authenticated relay accepted the upgrade and buffers audio
        // while Deepgram finishes opening upstream. It is now safe to route
        // audio away from the batch path without clipping the first word.
        guard requiredFluxSources.contains(source), !isFluxShutdownInProgress else { return }
        startingFluxSources.remove(source)
        connectedFluxSources.insert(source)
        guard connectedFluxSources.isSuperset(of: requiredFluxSources), !isFluxConnected else { return }
        handleStreamingFallbackNotice()
        isFluxConnected = true
        startFluxIdleAudit()
        Task { await SubscriptionService.shared.refresh() }
        if activeStreamingKind == .nova3 {
            // Nova owns the live row once the relay is ready. An Apple
            // fallback session may have been opened during admission, so
            // close it before its callback can overwrite Nova's interim.
            for connectedSource in requiredFluxSources {
                endLocalDraftSession(source: connectedSource)
                setPartialTranscript("", for: connectedSource)
            }
            refreshLocalDraftLaneAvailability()
        }
        // Chunks captured on the batch engine before this lane set started
        // connecting (a reconnect after a drop) never reached a socket. They
        // used to be discarded here, along with the batch final already
        // transcribing them — after a dropped lane that was everything said
        // during the reconnect, measured at 4.7s. Finish the segment on the
        // batch engine instead and let finals in flight land. Only the lanes
        // that now stream: in Smart Saver the microphone stays on Whisper.
        for streamingSource in requiredFluxSources {
            let pipeline = streamingSource == .microphone ? micPipeline : systemPipeline
            if !pipeline.speechFrames.isEmpty {
                finishSpeechSegment(pipeline: pipeline, turn: turnAssembly(for: streamingSource), source: streamingSource)
            }
            pipeline.flushSpeechKeepingFinals()
        }
        if requiredFluxSources.contains(.microphone) { resetVoiceAnalysis() }
        let readySource = readiness == .relay ? "relay" : "provider"
        AppLogger.stt.info("⚡ \(self.activeStreamingKind.logName, privacy: .public) socket live via \(readySource, privacy: .public) — streaming turns")
        streamingReconnectAttempts = 0
        if warningMessage == Self.streamingUnavailableWarning
            || warningMessage == Self.offlineWarning { warningMessage = nil }
    }

    private func handleStreamingDisconnection(_ reason: String, source: AudioSource) {
        // A dead socket must never keep swallowing audio with the batch
        // fallback disabled. That combination is total silence with nothing
        // reported anywhere, which is exactly how a rejected query parameter
        // presented: connected-looking, transcribing nothing.
        guard requiredFluxSources.contains(source), !isFluxShutdownInProgress else { return }
        let lostSpeech = takeUncommittedStreamingSpeech()
        connectedFluxSources.remove(source)
        isFluxConnected = false
        AppLogger.stt.error("⚡ \(self.activeStreamingKind.logName, privacy: .public) socket lost — reverting to batch transcription: \(reason, privacy: .public)")
        handleStreamingFallbackNotice()
        disconnectFluxLanes()
        for (lane, samples) in lostSpeech {
            recoverLostStreamingSpeech(samples, source: lane)
        }
        Task { [weak self] in
            await self?.prepareAppleSpeechLanes(announce: false)
            await MainActor.run { self?.refreshLocalDraftLaneAvailability() }
        }
        scheduleStreamingReconnect()
    }

    /// Transcribe, with the batch engine, speech a live lane lost when its
    /// socket died: the open turn and anything said after the provider's last
    /// end of turn. Without this the question the other person was asking at
    /// the moment of the drop never reached the transcript or the AI.
    ///
    /// Not a pipeline final: the lane usually reconnects within two seconds,
    /// and a reconnect flushes the pipeline, which cancelled the recovery before
    /// it ran. The text lands in the open turn, so if the new socket finishes
    /// the same sentence the two halves commit as one turn; otherwise it is
    /// committed on its own. The live row's draft is the fallback text, exactly
    /// as for a batch segment whose final comes back empty.
    private func recoverLostStreamingSpeech(_ samples: [Float], source: AudioSource) {
        guard !samples.isEmpty, isListening, !isPaused,
              source == .systemAudio || isMicrophoneTranscriptionEnabled else { return }
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        let turn = turnAssembly(for: source)
        let seconds = Double(samples.count) / AppConfig.audioSampleRate
        AppLogger.stt.info("🩹 Recovering \(String(format: "%.1f", seconds), privacy: .public)s of \(source.rawValue, privacy: .public) speech the live lane lost")
        if turn.startedAt == nil { turn.startedAt = Date().addingTimeInterval(-seconds) }
        pipeline.transcriptionGeneration += 1
        let generation = pipeline.transcriptionGeneration
        let fallbackText = partialTranscript(for: source)
        // The dead lane's caption now belongs to this recovery alone. Left in
        // place it became the "latest live hypothesis" for the next batch
        // segment, and a failed final there committed it a second time.
        pipeline.lastPartialText = ""
        setPartialTranscript("", for: source)
        let id = UUID()
        lostSpeechRecoveryTasks[id] = (source, Task { @MainActor [weak self] in
            guard let self else { return }
            await self.transcribe(
                samples: samples,
                isFinal: true,
                source: source,
                generation: generation,
                fallbackText: fallbackText,
                capturedAt: Date()
            )
            self.lostSpeechRecoveryTasks[id] = nil
            guard self.isListening else { return }
            self.finishDeferredCommitIfReady(source: source)
            self.scheduleTurnCommit(source: source)
        })
    }

    /// Batch transcriptions still running on a lane: speech recovered from a
    /// dead socket, and what the lane heard while it reconnected.
    private func batchTranscriptionsInFlight(for source: AudioSource) -> [Task<Void, Never>] {
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        return Array(pipeline.finalProcessingTasks.values)
            + lostSpeechRecoveryTasks.values.filter { $0.source == source }.map(\.task)
    }

    #if DEBUG
    /// `meetingflow://debug/lane-fault`: fault a live lane of the running meeting.
    func debugFaultLane(_ source: AudioSource, stall: Bool) async {
        guard requiredFluxSources.contains(source) else {
            AppLogger.stt.notice("🧪 lane-fault: \(source.rawValue, privacy: .public) lane is not streaming")
            return
        }
        await Self.streamingEngine(for: source, kind: activeStreamingKind).debugFault(stall: stall)
    }
    #endif

    private struct StreamingTurnEnd {
        let text: String
        let confidence: Float
        let speakerID: String?
        let audioWindow: ClosedRange<Double>?
    }

    private func finishStreamingTurn(_ result: StreamingTurnEnd, source: AudioSource, now: Date) {
        let turn = turnAssembly(for: source)
        // Diarization labels other people. With the meeting's audio captured, the
        // microphone lane is the candidate themself: a provider "speaker 1" there
        // is their own voice, not a stranger, and must stay "You".
        turn.speakerIdentityID = (source == .systemAudio || !isSystemAudioServiceRunning) ? result.speakerID : nil
        if let window = result.audioWindow {
            turn.providerPauseBefore = lastStreamedTurnAudioEnd[source].map { max(0, window.lowerBound - $0) }
            lastStreamedTurnAudioEnd[source] = window.upperBound
        }
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        defer {
            if source == .microphone { resetVoiceAnalysis() }
        }
        liveWordsLoggedSources.remove(source)
        let window = result.audioWindow.map { String(format: " words %.2f–%.2fs", $0.lowerBound, $0.upperBound) } ?? ""
        AppLogger.stt.info("⏱ provider end-of-turn (\(source == .microphone ? "mic" : "system", privacy: .public))\(window, privacy: .public)")
        let streamingEngine: TranscriptionEngine
        switch activeStreamingKind {
        case .nova3: streamingEngine = .nova3
        case .soniox: streamingEngine = .soniox
        case .flux: streamingEngine = .deepgramFlux
        }
        let envelope = TranscriptionEnvelope(
            result: TranscriptionResult(
                text: result.text,
                confidence: result.confidence,
                // The live engines report no language. Stamping the
                // configured one made a question asked in another language
                // arrive at the AI (and its answer-language checks) as the
                // wrong language, so identify it from the text itself.
                detectedLanguage: SpokenLanguageDetector.detect(
                    result.text,
                    fallback: WhisperModelResolver.currentLanguageCode()
                ),
                isFinal: true
            ),
            engine: streamingEngine
        )
        guard let processed = processedTranscriptionText(from: envelope) else { return }

        // Flux's turn boundary supersedes the local VAD. `commitPendingTurn`
        // defers while `isSpeechDetected` is set, and the only thing that
        // un-defers it is a batch final completing — which never happens on
        // this path. Left as-is the turn was never committed at all.
        pipeline.isSpeechDetected = false
        if source == .microphone { isSpeechDetected = false }

        // Reuse the batch engines' final-transcription path rather than a
        // parallel copy of it. The first version of this handler inlined a
        // simplified version and, in doing so, skipped speaker relabelling
        // and cross-source de-duplication — the two things that stop the
        // other person's voice being committed twice.
        //
        // It reaches both sockets: directly over loopback, and as bleed into
        // the microphone. The sockets end their turns independently and each
        // produces its own slightly different transcript of the same
        // sentence, so both were entered into history and both were answered.
        guard let applied = applyTranscriptionResult(TranscriptionApplication(
            text: processed,
            envelope: envelope,
            isFinal: true,
            source: source,
            turn: turn
        )) else {
            // All bleed: end the lane's turn with nothing in it.
            commitPendingTurn(source: source)
            setPartialTranscript("", for: source)
            return
        }

        // `rollbackDuplicate` inside this call unwinds the losing lane.
        guard recordFinalTranscriptionForDeduplication(applied, source: source, capturedAt: now) else { return }

        // `applyFinalTranscription` scheduled a continuation window, which
        // exists only because a batch engine cannot tell a pause from an
        // ending. Flux can, so commit now; the scheduled timer finds an empty
        // turn and no-ops.
        commitPendingTurn(source: source)

        // Retire the live row explicitly.
        //
        // The shared clean-up (`scheduleLiveTextClearIfNeeded`) only clears
        // it when the live text *exactly equals* the committed text and the
        // lane has gone quiet. Neither holds here: the committed copy has
        // been through post-processing (casing, lexicon fixes) so it never
        // matches the raw draft, and the speaker is often still audible. The
        // row therefore stayed on screen showing an already-committed
        // sentence — the duplicate that appeared below newer turns.
        //
        // `EndOfTurn` is definitive, so no heuristic is needed. This runs
        // before any later event, so it cannot erase the next turn's text.
        setPartialTranscript("", for: source)
    }

    // MARK: - Idle lane suspension

    /// Watches every live lane and closes the ones nobody is speaking into.
    ///
    /// Two seconds is a deliberately coarse tick: suspension decisions are made
    /// against a 15-second threshold, so polling faster would only burn wakeups.
    private func startFluxIdleAudit() {
        fluxIdleAuditTask?.cancel()
        fluxIdleAuditTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                await MainActor.run { self?.suspendIdleFluxLanes() }
            }
        }
    }

    private func suspendIdleFluxLanes() {
        guard isFluxConnected, !isFluxShutdownInProgress,
              currentTranscriptionEngine().detectsEndOfTurn else { return }

        let now = Date()
        for source in requiredFluxSources
        where !suspendedFluxSources.contains(source) && !resumingFluxSources.contains(source) {
            // Never cut a lane mid-turn. Flux finalizes after 1.8s of silence,
            // so an open turn here means the speaker is still going and closing
            // the socket would drop the tail of what they said.
            guard !turnAssembly(for: source).isTurnOpen else { continue }

            guard Self.fluxLaneIsIdle(
                now: now,
                lastSpeechAt: fluxLaneLastSpeechAt[source] ?? now,
                liveSince: fluxLaneOpenedAt[source]
            ) else { continue }

            suspendedFluxSources.insert(source)
            fluxSuspendStartedAt[source] = now
            fluxLaneOpenedAt.removeValue(forKey: source)
            let engine = Self.streamingEngine(for: source, kind: activeStreamingKind)
            Task { await engine.suspend() }
        }
        recycleAgedFluxLanes(now: now)
    }

    /// Close the microphone's streaming lane because the user muted themselves
    /// in the call. Same path as idle suspension, so the lane reopens through
    /// `resumeFluxLane` the moment the VAD hears speech after unmuting.
    func suspendMicrophoneLaneForCallMute() {
        commitPendingTurn(source: .microphone, allowAttributionDeferral: false)
        endLocalDraftSession(source: .microphone)
        micPipeline.reset()
        partialTranscript = ""
        guard isFluxConnected, !isFluxShutdownInProgress,
              requiredFluxSources.contains(.microphone),
              !suspendedFluxSources.contains(.microphone),
              !resumingFluxSources.contains(.microphone) else { return }
        let now = Date()
        suspendedFluxSources.insert(.microphone)
        fluxSuspendStartedAt[.microphone] = now
        fluxLaneOpenedAt.removeValue(forKey: .microphone)
        let engine = Self.streamingEngine(for: .microphone, kind: activeStreamingKind)
        Task { await engine.suspend() }
        AppLogger.stt.info("🔇 Microphone lane closed — muted in the call")
    }

    /// Idle is counted from when the lane last went live as well as from the
    /// last speech: a resume the relay took 15s+ to admit has only just flushed
    /// the sentence that woke it, and the provider has not answered yet.
    nonisolated static func fluxLaneIsIdle(now: Date, lastSpeechAt: Date, liveSince: Date?) -> Bool {
        let idleSince = max(lastSpeechAt, liveSince ?? .distantPast)
        return now.timeIntervalSince(idleSince) >= AppConfig.fluxIdleSuspendSeconds
    }

    /// Reopen a lane's socket before the relay's 110-second limit ends it.
    ///
    /// This replaced a meeting-wide renewal that disconnected every lane on a
    /// fixed 90-second timer and reconnected them from scratch. That timer did
    /// not care whether anyone was talking: a question that straddled it lost
    /// everything said before the cut (the engine's partial turn was cleared
    /// with the socket), and the reconnect hard-coded Flux, so a Nova-3 meeting
    /// silently switched engines. It also reopened lanes that idle suspension
    /// had closed, paying for sockets nobody was speaking into.
    ///
    /// A lane is now recycled on its own clock, only while it is open, and only
    /// in a gap in speech unless the deadline is close. Recycling reuses the
    /// suspend/resume path, which keeps the engine kind and the partial turn,
    /// and the relay buffers audio while its upstream reconnects.
    private func recycleAgedFluxLanes(now: Date) {
        for source in requiredFluxSources
        where !suspendedFluxSources.contains(source) && !resumingFluxSources.contains(source) {
            guard let openedAt = fluxLaneOpenedAt[source] else { continue }
            let age = now.timeIntervalSince(openedAt)
            guard age >= AppConfig.fluxLaneRecycleSeconds else { continue }
            let lastSpeech = fluxLaneLastSpeechAt[source] ?? .distantPast
            let midSpeech = turnAssembly(for: source).isTurnOpen || now.timeIntervalSince(lastSpeech) < 1.0
            guard !midSpeech || age >= AppConfig.fluxLaneRecycleDeadlineSeconds else { continue }

            AppLogger.stt.info("♻️ Recycling \(source.rawValue, privacy: .public) lane at \(Int(age), privacy: .public)s (midSpeech=\(midSpeech, privacy: .public))")
            suspendedFluxSources.insert(source)
            fluxLaneOpenedAt.removeValue(forKey: source)
            let engine = Self.streamingEngine(for: source, kind: activeStreamingKind)
            Task { [weak self] in
                await engine.suspend()
                await MainActor.run { self?.resumeFluxLane(source) }
            }
        }
    }

    /// Reopen a lane because its VAD just heard speech.
    ///
    /// Called from the audio path, so it must return immediately — the socket
    /// opens on a detached task while incoming chunks accumulate in the engine's
    /// pre-roll ring and are replayed the moment it is live.
    private func resumeFluxLane(_ source: AudioSource) {
        guard suspendedFluxSources.contains(source),
              !resumingFluxSources.contains(source),
              !isFluxShutdownInProgress else { return }
        resumingFluxSources.insert(source)

        if let startedAt = fluxSuspendStartedAt.removeValue(forKey: source) {
            fluxSuspendedSeconds += Date().timeIntervalSince(startedAt)
        }

        Task { [weak self] in
            guard let self else { return }
            let engine = Self.streamingEngine(for: source, kind: activeStreamingKind)
            do {
                let token = try await SupabaseService.shared.getAccessToken()
                try await engine.resume(accessToken: token)
                await MainActor.run {
                    self.suspendedFluxSources.remove(source)
                    self.resumingFluxSources.remove(source)
                    self.fluxLaneOpenedAt[source] = Date()
                }
            } catch is CancellationError {
                // The lane was closed while the relay admitted it (the meeting
                // stopped or reconnected); whoever closed it owns what follows.
                await MainActor.run { _ = self.resumingFluxSources.remove(source) }
            } catch {
                // A lane that cannot reopen must not stay silently closed —
                // that would look exactly like transcription being broken.
                // Hand the whole path back to the batch engine instead.
                AppLogger.stt.error(
                    "⚡ Flux lane resume failed (\(source.rawValue, privacy: .public)): \(error.localizedDescription, privacy: .public)"
                )
                await MainActor.run {
                    self.resumingFluxSources.remove(source)
                    self.suspendedFluxSources.remove(source)
                    self.disconnectFluxLanes()
                }
            }
        }
    }

    /// The relay can accept a socket and keep it alive while the provider never
    /// confirms. A live run sat like that for a whole meeting — on the slower
    /// batch path, with no retry. A lane set not live by this deadline is
    /// treated like a dropped socket.
    private static let streamingHandshakeTimeout: TimeInterval = 12

    private func scheduleStreamingHandshakeDeadline() {
        let generation = streamingGeneration
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.streamingHandshakeTimeout))
            guard let self, self.streamingGeneration == generation,
                  self.isListening, !self.isPaused, !self.isFluxConnected,
                  !self.isFluxShutdownInProgress, !self.requiredFluxSources.isEmpty else { return }
            AppLogger.stt.error("⚡ \(self.activeStreamingKind.logName, privacy: .public) not live after \(Int(Self.streamingHandshakeTimeout), privacy: .public)s — reconnecting")
            // Starting lanes took speech from the first chunk; it never came back.
            let lostSpeech = self.takeUncommittedStreamingSpeech()
            self.disconnectFluxLanes()
            for (lane, samples) in lostSpeech {
                self.recoverLostStreamingSpeech(samples, source: lane)
            }
            self.scheduleStreamingReconnect()
        }
    }

    /// A dropped or refused live socket used to leave the whole meeting on the
    /// slow batch path, silently. Retry a few times first (network blips,
    /// a worker restart); only a lasting failure is worth telling the user.
    private func scheduleStreamingReconnect() {
        guard streamingReconnectAttempts < Self.streamingReconnectDelays.count else {
            let subscription = SubscriptionService.shared
            let giveUp = Self.streamingGiveUp(
                isOnline: NetworkMonitorService.shared.isOnline,
                outOfCredits: subscription.isOutOfCredits && !subscription.canStartBillableRequest
            )
            warningMessage = giveUp.warning
            if let delay = giveUp.slowRetryDelay {
                startStreamingReconnectTask(after: delay, attempt: nil)
            }
            return
        }
        let delay = Self.streamingReconnectDelays[streamingReconnectAttempts]
        streamingReconnectAttempts += 1
        startStreamingReconnectTask(after: delay, attempt: streamingReconnectAttempts)
    }

    /// What the meeting shows, and whether it tries again, once the reconnect
    /// burst is spent.
    ///
    /// Going online and adding credits each restart the lanes on their own
    /// (`handleNetworkStatusChange`, `resumeLiveCaptionsAfterTopUp`). A provider
    /// outage has no such signal, so without a slow retry the rest of the
    /// meeting stayed on batch after it ended. A failed slow retry lands back
    /// here and waits again.
    static func streamingGiveUp(
        isOnline: Bool,
        outOfCredits: Bool
    ) -> (warning: String, slowRetryDelay: TimeInterval?) {
        if !isOnline { return (offlineWarning, nil) }
        // The relay refuses a renewal the reserve can't cover.
        if outOfCredits { return (creditsStoppedWarning, nil) }
        return (streamingUnavailableWarning, streamingSlowReconnectDelay)
    }

    /// - Parameter attempt: the burst attempt number, or nil for a slow retry.
    private func startStreamingReconnectTask(after delay: TimeInterval, attempt: Int?) {
        streamingReconnectTask?.cancel()
        streamingReconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            while self.isFluxShutdownInProgress {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
            }
            guard self.isListening, !self.isPaused, self.requiredFluxSources.isEmpty,
                  self.currentTranscriptionEngine().detectsEndOfTurn else { return }
            AppLogger.stt.info("⚡ Reconnecting live transcription (\(attempt.map { "attempt \($0)" } ?? "slow retry", privacy: .public))")
            await self.connectStreamingLanes(kind: self.activeStreamingKind)
        }
    }

    /// Every lane is about to be torn down, and the speech each one sent since
    /// its provider last ended a turn exists only in its engine.
    private func takeUncommittedStreamingSpeech() -> [(AudioSource, [Float])] {
        let kind = activeStreamingKind
        return requiredFluxSources.map { lane in
            let engine = Self.streamingEngine(for: lane, kind: kind)
            return (lane, startingFluxSources.contains(lane)
                ? engine.takeUnheardSpeech()
                : engine.takeUncommittedSpeech())
        }
    }

    private func disconnectFluxLanes(reconnectAfter: Bool = false) {
        guard isFluxConnected || !requiredFluxSources.isEmpty || !connectedFluxSources.isEmpty else { return }
        isFluxShutdownInProgress = true
        streamingGeneration = UUID()
        isFluxConnected = false
        connectedFluxSources.removeAll()
        startingFluxSources.removeAll()
        fluxIdleAuditTask?.cancel()
        fluxIdleAuditTask = nil
        for (_, startedAt) in fluxSuspendStartedAt {
            fluxSuspendedSeconds += Date().timeIntervalSince(startedAt)
        }
        fluxSuspendStartedAt.removeAll()
        suspendedFluxSources.removeAll()
        resumingFluxSources.removeAll()
        fluxLaneOpenedAt.removeAll()
        let sources = requiredFluxSources
        let closingKind = activeStreamingKind
        requiredFluxSources.removeAll()
        Task {
            for source in sources {
                let engine = Self.streamingEngine(for: source, kind: closingKind)
                await engine.setOnEvent(nil)
                await engine.disconnect()
            }
            // Closing the sockets completes routing teardown. Balance refresh
            // must not hold up reconnection on a slow network.
            self.isFluxShutdownInProgress = false
            // The relay finalizes each lane from server time when its socket
            // closes. Give that asynchronous finalization a brief head start
            // before refreshing the displayed balance.
            try? await Task.sleep(for: .milliseconds(750))
            await SubscriptionService.shared.refresh()
            if reconnectAfter,
               self.isListening,
               !self.isPaused,
               self.currentTranscriptionEngine().detectsEndOfTurn {
                // Reconnect with the engine the meeting was using. This used to
                // call `connectFluxLanes()`, which is Flux-only.
                await self.connectStreamingLanes(kind: self.activeStreamingKind)
            }
        }
    }

    /// Re-resolve whether live captions can be drafted on-device, and say so in
    /// the log either way.
    ///
    /// When this is false the user gets the billed cloud cadence, which is capped
    /// per speech segment and produces few enough hypotheses that the live row can
    /// stay empty for a whole utterance. That is a large, visible difference in
    /// behaviour, so it must never be a silent fallback.
    private func refreshLocalDraftLaneAvailability() {
        guard currentTranscriptionEngine() == .nova3 else {
            isLocalDraftLaneAvailable = false
            return
        }

        let languageCode = WhisperModelResolver.currentLanguageCode()
        let available = AppleSpeechEngine.isDraftLaneAvailable(languageCode: languageCode)
        guard available != isLocalDraftLaneAvailable || !available else {
            isLocalDraftLaneAvailable = available
            return
        }

        isLocalDraftLaneAvailable = available
        guard !available else {
            AppLogger.stt.info("☁️ Nova-3 finals + on-device live drafts (\(languageCode, privacy: .public))")
            return
        }

        AppLogger.stt.warning(
            """
            ☁️ Nova-3 without an on-device draft lane for \(languageCode, privacy: .public) — \
            live captions fall back to the capped cloud cadence and will lag. \
            Speech Recognition authorization: \
            \(AppleSpeechEngine.authorizationStateDescription, privacy: .public)
            """
        )

        // Say so in the UI, not only the log. Without the on-device lane the live
        // transcript can trail a speaker by many seconds, and "the app is slow" is
        // not something a user can act on — "grant this permission" is.
        if isListening, warningMessage == nil, AppleSpeechEngine.isDeniedOrRestricted {
            warningMessage = "Live captions are delayed: Meeting Flow needs Speech Recognition access to transcribe as you speak. Grant it in System Settings › Privacy & Security › Speech Recognition."
        }
    }

    /// Authorize and point both capture lanes at the meeting's language.
    ///
    /// `announce` drives the "Preparing speech engine…" hint: it is honest when
    /// Apple Dictation *is* the transcript, and noise when it is only drafting
    /// underneath a cloud engine that will answer regardless.
    func prepareAppleSpeechLanes(announce: Bool) async {
        let languageCode = WhisperModelResolver.currentLanguageCode()
        let microphoneLoaded = await AppleSpeechEngine.microphone.isLoaded
        let systemAudioLoaded = await AppleSpeechEngine.systemAudio.isLoaded

        if !microphoneLoaded || !systemAudioLoaded {
            if announce {
                AppLogger.stt.info("⏳ Preparing independent Apple Speech capture lanes…")
                isModelLoading = true
            }
            if !microphoneLoaded {
                try? await AppleSpeechEngine.microphone.loadModel(promptIfNeeded: announce)
            }
            if !systemAudioLoaded {
                try? await AppleSpeechEngine.systemAudio.loadModel(promptIfNeeded: announce)
            }
            if announce {
                isModelLoading = false
            }
        }

        await AppleSpeechEngine.microphone.configure(languageCode: languageCode)
        await AppleSpeechEngine.systemAudio.configure(languageCode: languageCode)

        // Installed once up front rather than per segment: the continuous draft
        // session (`beginLocalDraftSession`) only needs one actor hop to start,
        // so the very first audio chunk of a segment can never race ahead of it.
        await installApplePartialCallback(on: .microphone, source: .microphone)
        await installApplePartialCallback(on: .systemAudio, source: .systemAudio)
    }

    /// Nova's live caption is drafted on-device only until the authenticated
    /// relay confirms readiness. Once Nova is live, its revisable interim
    /// result is the sole source for the row.
    private func usesLocalDraftLane(for source: AudioSource) -> Bool {
        currentTranscriptionEngine(for: source) == .nova3 &&
            isLocalDraftLaneAvailable &&
            !connectedFluxSources.contains(source)
    }

    /// A connected Deepgram stream owns segmentation end to end: it decides when
    /// a turn starts and ends, so the local VAD hangover and batch path are
    /// bypassed for both Flux and Nova-3.
    private func usesStreamingTurnDetection(for source: AudioSource) -> Bool {
        currentTranscriptionEngine(for: source).detectsEndOfTurn &&
            (connectedFluxSources.contains(source) || startingFluxSources.contains(source))
    }

    /// Deepgram's interim result is already the provider's current full
    /// hypothesis. The transcript UI must render it directly instead of
    /// waiting for three identical recognizer hypotheses.
    var usesStreamingTranscriptPresentation: Bool {
        !connectedFluxSources.isEmpty
    }

    private func handleVADSpeechStart(pipeline: STTPipelineState, turn: TurnAssembly, source: AudioSource) {
        let srcName = source == .microphone ? "🎤 Mic" : "🔊 System"
        AppLogger.stt.debug("\(srcName): Speech START (chunk #\(pipeline.chunkCount))")
        pipeline.speechStartTime = Date()
        if source == .microphone { resetVoiceAnalysis() }
        pipeline.partialPeakLength = 0
        pipeline.beginSegment()
        turn.segmentID += 1

        if usesLocalDraftLane(for: source) {
            beginLocalDraftSession(source: source)
        }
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

    /// - Parameter decision: the voice-activity verdict for this chunk, already
    ///   computed on the source's serial capture queue. Passed in rather than
    ///   derived here so the main actor never runs the detector; see ``vads``.
    private func handleAudioChunk(
        _ chunk: AudioChunk,
        precomputedRMS: Float = -1.0,
        decision: VADDecision,
        source: AudioSource
    ) {
        // Paused: no engine, no batch upload, no VAD-driven lane reopen.
        guard !isPaused else { return }
        // Speaker-only transcript: the microphone never reaches an engine.
        guard source == .systemAudio || isMicrophoneTranscriptionEnabled else { return }
        // Muted in the call: nothing said reaches the meeting, so nothing is billed.
        guard source == .systemAudio || !isMicrophoneMutedInCall() else { return }
        recordPipelineLag(for: chunk, source: source)

        if source == .systemAudio {
            processSystemAudioEnergy(from: chunk, precomputedRMS: precomputedRMS)
        }

        let pipeline = source == .microphone ? micPipeline : systemPipeline
        let turn = turnAssembly(for: source)

        // The VAD observes EVERY frame, before any suppression decision.
        //
        // Bleed suppression used to `return` ahead of this, which starved the
        // detector of the very frames it needed: `isSpeechDetected` could never
        // become true, so the "candidate is mid-sentence, keep collecting" guard
        // inside the suppression rule could never engage, so the next chunk was
        // dropped too. Once the other person had made any sound, the microphone
        // was locked out until the candidate happened to out-shout them — which
        // is why the candidate's line lagged far behind the speaker's.
        //
        // That property is preserved now that detection runs on the capture
        // queue: it is driven by *arrival*, upstream of every rule in this
        // method, so no suppression path can skip a frame.
        pipeline.chunkCount += 1
        handleVADDecision(decision, source: source)

        if shouldDropMicrophoneChunk(chunk, precomputedRMS: precomputedRMS, source: source) {
            // Suppressed as speaker bleed. The stream still has to stay
            // continuous for Flux — a gap is a stalled turn, not a quiet one —
            // and the silence pump covers exactly this.
            pipeline.preRoll = []
            finalizeChunkState(pipeline: pipeline, source: source)
            return
        }

        if usesStreamingTurnDetection(for: source) {
            handleStreamingAudioChunk(chunk, precomputedRMS: precomputedRMS, decision: decision, source: source)
            return
        }

        if decision.isSpeech {
            handleSpeechChunk(chunk, pipeline: pipeline, turn: turn, source: source)
        } else {
            switch Self.speechEndAction(
                isSpeechDetected: pipeline.isSpeechDetected,
                hasBufferedSpeech: !pipeline.speechFrames.isEmpty
            ) {
            case .finishSegment:
                finishSpeechSegment(pipeline: pipeline, turn: turn, source: source)
            case .finishFullyCutSegment:
                finishFullyCutSpeechSegment(pipeline: pipeline, turn: turn, source: source)
            case .stayIdle:
                markSpeechInactive(pipeline: pipeline, source: source)
            }
            pipeline.preRoll = Array(
                (pipeline.preRoll + chunk.samples).suffix(Int(AppConfig.speechPreRollSeconds * AppConfig.audioSampleRate))
            )
        }

        finalizeChunkState(pipeline: pipeline, source: source)
    }

    private func handleStreamingAudioChunk(_ chunk: AudioChunk, precomputedRMS: Float, decision: VADDecision, source: AudioSource) {
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        let turn = turnAssembly(for: source)
        // Drive idle-lane suspension from the local VAD, which observes
        // every chunk whether or not the socket is open. Speech onset on a
        // suspended lane reopens it; the chunk still goes to `send` below,
        // which parks it in the pre-roll ring until the socket is live.
        if decision.isSpeech {
            fluxLaneLastSpeechAt[source] = Date()
            if suspendedFluxSources.contains(source) { resumeFluxLane(source) }
        }
        // Flux is a continuous socket with its own turn detection, so the
        // whole stream goes out — including the silence our VAD would have
        // trimmed, which is exactly what the model uses to decide a turn has
        // ended. The VAD above still runs, but only to drive levels, speaker
        // activity and mic-suppression state for the UI.
        // Synchronous and ordered — see `DeepgramFluxEngine.send`. Wrapping
        // this in `Task {}` let consecutive frames race each other to the
        // socket.
        Self.streamingEngine(
            for: source,
            kind: activeStreamingKind
        ).send(chunk.samples)

        if decision.isSpeech {
            // Speaker attribution compares how loud this lane was against the
            // other one. That figure is normally captured in
            // `finishSpeechSegment`, which Flux bypasses entirely — so it sat
            // at zero, every microphone turn looked silent next to the
            // speaker, and the candidate's own speech was relabelled as the
            // other person. Track the loudest speech frame of the turn here.
            let level = precomputedRMS >= 0
                ? precomputedRMS
                : Self.computeRMS(.init(samples: chunk.samples))
            turn.lastSegmentRMS = max(turn.lastSegmentRMS, level)

            if !pipeline.isSpeechDetected {
                if source == .microphone { beginStreamingVoiceDelivery() }
                pipeline.isSpeechDetected = true
                if source == .microphone { isSpeechDetected = true }
            }
        } else {
            markSpeechInactive(pipeline: pipeline, source: source)
        }
        finalizeChunkState(pipeline: pipeline, source: source)
    }

    /// How far behind real time this chunk is by the time it reaches the main
    /// actor, i.e. capture-to-processing lag.
    ///
    /// Every audio chunk crosses onto the main queue, where it competes with all
    /// SwiftUI rendering for the overlay. If that queue ever falls behind, chunks
    /// queue up and *every* engine appears slow by the same amount — which is
    /// exactly the signature of "Nova and Flux both take 8 seconds". No
    /// transcription change can recover time lost here, so it is measured
    /// directly instead of inferred.
    private func recordPipelineLag(for chunk: AudioChunk, source: AudioSource) {
        let lag = Date().timeIntervalSince(chunk.timestamp)
        pipelineLagPeakSeconds = max(pipelineLagPeakSeconds, lag)

        guard Date().timeIntervalSince(lastPipelineLagReport) >= 5 else { return }
        lastPipelineLagReport = Date()
        let peak = pipelineLagPeakSeconds
        pipelineLagPeakSeconds = 0

        if peak > AppConfig.audioPipelineLagWarningSeconds {
            AppLogger.stt.warning(
                """
                ⏱️ Audio pipeline is \(String(format: "%.2f", peak), privacy: .public)s behind real time \
                (\(source.rawValue, privacy: .public)). Transcription cannot be faster than this — \
                the main thread is not keeping up with capture.
                """
            )
        } else {
            AppLogger.stt.info("⏱️ Audio pipeline lag peak \(String(format: "%.0f", peak * 1000), privacy: .public)ms")
        }
    }

    private func shouldDropMicrophoneChunk(
        _ chunk: AudioChunk,
        precomputedRMS: Float,
        source: AudioSource
    ) -> Bool {
        guard source == .microphone else { return false }

        let micRMS = precomputedRMS >= 0 ? precomputedRMS : Self.computeRMS(.init(samples: chunk.samples))
        publishMicLevel(micRMS)
        return shouldDropMicrophoneChunkDuringSystemAudio(micRMS: micRMS)
    }

    /// Audio callbacks arrive faster than the UI needs to animate. Bound
    /// ObservableObject invalidation so the large overlay is not recomputed for
    /// every capture buffer.
    private func publishMicLevel(_ level: Float) {
        let now = Date()
        guard now.timeIntervalSince(lastMicLevelPublication) >= 0.1 else { return }
        lastMicLevelPublication = now
        micLevel = level
    }

    private func handleVADDecision(_ decision: VADDecision, source: AudioSource) {
        if source == .microphone, let event = decision.event {
            EventBus.shared.publish(event)
        }

        let now = Date()
        if source == .microphone {
            let speakerSpeaking = now.timeIntervalSince(lastSystemAudioSpeechTime ?? .distantPast)
                < AppConfig.audioChunkDuration * 1.2
            micSpeakerOverlapRun = decision.isSpeech && speakerSpeaking ? micSpeakerOverlapRun + 1 : 0
            if micSpeakerOverlapRun >= Self.micSpeakerOverlapChunks {
                if micSpeakerOverlapRun == Self.micSpeakerOverlapChunks {
                    AppLogger.stt.info("🔁 Mic hears speech while the speaker talks — treating it as possible echo")
                }
                micSpeakerOverlapAt = now
            }
        }
        guard decision.isSpeech else { return }
        if source == .systemAudio {
            if now.timeIntervalSince(lastSystemAudioSpeechTime ?? .distantPast) > AppConfig.speakerBurstGapSeconds {
                systemSpeechBurstStartedAt = now
            }
            lastSystemAudioSpeechTime = now
        } else {
            if now.timeIntervalSince(lastMicSpeechHeardAt ?? .distantPast) > AppConfig.speakerBurstGapSeconds {
                micSpeechBurstStartedAt = now
            }
            lastMicSpeechHeardAt = now
        }
    }

    /// When a streamed turn actually began. The provider's StartOfTurn lags the
    /// audio, and after an idle lane resumes it lagged by up to 9s (measured
    /// 2026-10-28), so the speaker's question was stamped after the candidate's
    /// reply and sorted below it. The local VAD heard the onset on time; it is
    /// used when it falls after the lane's previous commit, so two turns from
    /// one continuous burst still keep their own order.
    private func streamedTurnOnset(for source: AudioSource, now: Date = Date()) -> Date {
        let burst = source == .systemAudio ? systemSpeechBurstStartedAt : micSpeechBurstStartedAt
        guard let burst else { return now }
        return min(now, max(burst, lastStreamedCommitAt[source] ?? .distantPast))
    }

    /// Whether the speaker's current burst of speech began while the candidate
    /// was still talking. Only overlapping speech can have bled into the mic.
    private func systemSpeechOverlapsMicTurn() -> Bool {
        guard let burst = systemSpeechBurstStartedAt else { return false }
        return burst <= (lastMicSpeechHeardAt ?? Date())
    }

    private func handleSpeechChunk(
        _ chunk: AudioChunk,
        pipeline: STTPipelineState,
        turn: TurnAssembly,
        source: AudioSource
    ) {
        if !pipeline.isSpeechDetected {
            handleVADSpeechStart(pipeline: pipeline, turn: turn, source: source)
            if pipeline.speechFrames.isEmpty {
                pipeline.speechFrames.append(contentsOf: pipeline.preRoll)
            }
        }
        pipeline.preRoll = []

        pipeline.isSpeechDetected = true
        pipeline.speechFrames.append(contentsOf: chunk.samples)
        pipeline.segmentChunkLevels.append((
            end: pipeline.speechFrames.count,
            rms: Self.computeRMS(.init(samples: chunk.samples))
        ))

        if source == .microphone {
            isSpeechDetected = true
        }

        if usesLocalDraftLane(for: source) {
            // Feed just the newest slice into the open continuous session —
            // never the whole growing window. That is the entire fix: the
            // recognizer decodes incrementally instead of re-decoding an
            // ever-larger batch on every tick.
            // Ordered for the same reason as the Flux path: a recognizer fed
            // shuffled audio produces late or wrong text.
            Self.appleSpeechEngine(for: source).appendStreamingAudio(chunk.samples)
        } else {
            scheduleStreamingPartialIfNeeded(for: source)
        }

        let segmentSeconds = Double(pipeline.speechFrames.count) / AppConfig.audioSampleRate
        let levels = pipeline.segmentChunkLevels
        if let cut = Self.longSegmentCutIndex(levels: levels.map(\.rms), segmentSeconds: segmentSeconds) {
            cutLongSpeechSegment(
                pipeline: pipeline,
                source: source,
                at: levels[cut].end,
                atSegmentEnd: cut == levels.count - 1
            )
        }

        // Backstop only: a segment is cut long before it reaches this.
        let maxSamples = Int(AppConfig.maxWhisperContextSeconds * AppConfig.audioSampleRate)
        pipeline.trimSpeechFrames(maxSamples: maxSamples)

        // Held open by noise, and already handed on: keep only the newest audio,
        // enough to open the next utterance, instead of piling up noise.
        if pipeline.heldByNoiseHandled {
            pipeline.trimSpeechFrames(
                maxSamples: Int(AppConfig.noiseHeldBufferSeconds * AppConfig.audioSampleRate)
            )
        }
    }

    /// The detector still hears "speech" but the recognizer has heard no new
    /// word for `noNewWordsSpeechEndSeconds` of audio: the person has stopped.
    ///
    /// Whatever words the open segment holds are cut off and transcribed like
    /// any finished segment, so they are committed and never dropped. Audio with
    /// no words is discarded. Either way the turn is no longer "speech active",
    /// so its commit can go ahead even though the detector never goes quiet.
    private func handleSpeechHeldByNoise(pipeline: STTPipelineState, source: AudioSource) {
        guard !pipeline.heldByNoiseHandled else { return }
        pipeline.heldByNoiseHandled = true
        let turn = turnAssembly(for: source)
        let srcName = source == .microphone ? "🎤" : "🔊"
        let hasWords = !pipeline.lastPartialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        // No live words is not proof of no speech: the live decoder sees a short
        // window with no fallbacks, and a soft or hesitant opening ("Um… so")
        // can stay wordless there for 1.5s. Dropping that audio lost the
        // sentence for good. The final decoder judges it like any segment, once
        // per noise episode (`heldByNoiseHandled`), and commits nothing if it
        // hears nothing.
        if !pipeline.speechFrames.isEmpty {
            AppLogger.stt.info(
                "🤫 \(srcName, privacy: .public) no new words for \(String(format: "%.1f", AppConfig.noNewWordsSpeechEndSeconds), privacy: .public)s — finishing \(hasWords ? "the words heard" : "the wordless audio", privacy: .public) while the detector keeps hearing noise"
            )
            cutLongSpeechSegment(
                pipeline: pipeline,
                source: source,
                at: pipeline.speechFrames.count,
                atSegmentEnd: true
            )
        } else if !turn.hasConfirmedText, batchTranscriptionsInFlight(for: source).isEmpty {
            // A segment that heard nothing must not keep its start time for the
            // next real sentence.
            resetTurnTiming(turn)
            turn.finalState = .idle
        }

        finishDeferredCommitIfReady(source: source)
        if turn.hasConfirmedText || !batchTranscriptionsInFlight(for: source).isEmpty {
            scheduleTurnCommit(source: source, delayOverride: AppConfig.noiseEndCommitDelay)
        }
    }

    /// Words arrived again after the speech was judged over: a new utterance
    /// inside a segment the detector never closed.
    private func resumeSpeechAfterNoise(pipeline: STTPipelineState, source: AudioSource) {
        handleVADSpeechStart(pipeline: pipeline, turn: turnAssembly(for: source), source: source)
    }

    /// Transcribe the head of a long unbroken segment while the person keeps
    /// talking.
    ///
    /// The segment used to grow until a long-enough silence, and past 30s
    /// `trimSpeechFrames` kept only the newest audio: a 39s answer was
    /// committed without its first three sentences (replay, 2026-10-28). It
    /// also left all of the transcription for after the person stopped. Cutting
    /// at a pause keeps every word and leaves only the tail to transcribe at
    /// the end. Finals are chained, so the pieces land in order, and the turn
    /// cannot commit while speech is still active.
    private func cutLongSpeechSegment(
        pipeline: STTPipelineState,
        source: AudioSource,
        at sampleCount: Int,
        atSegmentEnd: Bool
    ) {
        // The live hypothesis covers the head exactly only when the cut is at
        // the newest chunk; otherwise it already includes words after the cut.
        let hypothesis = atSegmentEnd ? pipeline.lastPartialText : ""
        let head = pipeline.takeSegmentHead(sampleCount)
        let turn = turnAssembly(for: source)
        pipeline.cutHeadPeakRMS = max(pipeline.cutHeadPeakRMS, Self.computeRMS(.init(samples: head)))
        turn.lastSegmentRMS = pipeline.cutHeadPeakRMS

        pipeline.partialProcessingTask?.cancel()
        pipeline.partialProcessingTask = nil
        pipeline.partialRefreshQueued = false
        if usesLocalDraftLane(for: source) {
            // The draft session transcribes from its own start; restart it so
            // the head is not shown twice once its final is confirmed.
            endLocalDraftSession(source: source)
            beginLocalDraftSession(source: source)
        }

        pipeline.transcriptionGeneration += 1
        let generation = pipeline.transcriptionGeneration
        if !hypothesis.isEmpty { pipeline.pendingSplitHeadText[generation] = hypothesis }
        let srcName = source == .microphone ? "🎤" : "🔊"
        AppLogger.stt.info(
            "✂️ \(srcName, privacy: .public) long segment cut at \(String(format: "%.1f", Double(head.count) / AppConfig.audioSampleRate), privacy: .public)s — transcribing it while speech continues"
        )
        startFinalTranscriptionTask(
            samples: head,
            pipeline: pipeline,
            source: source,
            generation: generation,
            fallbackText: hypothesis,
            capturedAt: Date()
        )
    }

    /// Where to cut a long unbroken segment: the index of the last chunk of the
    /// head, or nil to keep growing. Past `longSegmentCutMinSeconds` the first
    /// clearly quiet chunk (a breath between sentences) is the cut; past
    /// `longSegmentCutHardSeconds` with no such pause, the quietest chunk of the
    /// second half is.
    nonisolated static func longSegmentCutIndex(levels: [Float], segmentSeconds: Double) -> Int? {
        guard segmentSeconds >= AppConfig.longSegmentCutMinSeconds, levels.count >= 4 else { return nil }
        let speechLevel = levels.sorted()[levels.count / 2]
        if let last = levels.last, last < speechLevel * AppConfig.longSegmentPauseLevelRatio {
            return levels.count - 1
        }
        guard segmentSeconds >= AppConfig.longSegmentCutHardSeconds else { return nil }
        return (levels.count / 2..<(levels.count - 1)).min { levels[$0] < levels[$1] }
    }

    /// Confirmed text plus the hypotheses of segment heads still being
    /// transcribed, ready to prefix the live hypothesis of the newest audio.
    private func liveTextPrefix(source: AudioSource, turn: TurnAssembly) -> String {
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        let pending = pipeline.pendingSplitHeadText.sorted { $0.key < $1.key }.map(\.value)
        let parts = ([turn.confirmedText] + pending).filter { !$0.isEmpty }
        return parts.isEmpty ? "" : parts.joined(separator: " ") + " "
    }

    private func beginLocalDraftSession(source: AudioSource) {
        // Locale and the partial callback are both installed once, up front,
        // by `prepareAppleSpeechLanes()` when the meeting starts — a single
        // actor hop here is what keeps this ahead of the first chunk's
        // `appendStreamingAudio` call, which races it on the same actor.
        let engine = Self.appleSpeechEngine(for: source)
        Task { await engine.beginStreamingSegment() }
    }

    private func endLocalDraftSession(source: AudioSource) {
        let engine = Self.appleSpeechEngine(for: source)
        Task { await engine.endStreamingSegment() }
    }

    private func finishSpeechSegment(pipeline: STTPipelineState, turn: TurnAssembly, source: AudioSource) {
        let durationSec = Double(pipeline.speechFrames.count) / AppConfig.audioSampleRate
        let srcName = source == .microphone ? "🎤 Mic" : "🔊 System"
        AppLogger.stt.debug("\(srcName): Speech END — \(String(format: "%.2f", durationSec))s → Whisper")

        // Safe unconditionally — a no-op if no draft session is open. The
        // committed final still comes from Nova/Whisper below; this only ever
        // fed the live row.
        endLocalDraftSession(source: source)

        markSpeechSegmentEnded(pipeline: pipeline, source: source)

        let finalSamples = pipeline.speechFrames
        // Whisper/Apple can produce a useful live hypothesis and then return
        // an empty final for the same audio (silence/error races are common at
        // the end of a system-audio buffer). Preserve the latest hypothesis
        // before `beginSegment()` clears the rolling state so the turn can
        // still be committed and reach the response pipeline.
        let finalFallbackText = pipeline.lastPartialText
        pipeline.speechFrames.removeAll()
        pipeline.lastTranscribedFrameCount = 0
        // Heads cut off this segment were louder than a trailing quiet tail
        // may be; the segment's loudness is the loudest of them.
        turn.lastSegmentRMS = max(Self.computeRMS(.init(samples: finalSamples)), pipeline.cutHeadPeakRMS)
        // The final covers the whole segment, so the segment's rolling-window
        // bookkeeping retires with it.
        pipeline.beginSegment()
        turn.finalState = .transcribingFinal

        pipeline.partialProcessingTask?.cancel()
        pipeline.partialProcessingTask = nil
        pipeline.partialRefreshQueued = false

        pipeline.transcriptionGeneration += 1
        let generation = pipeline.transcriptionGeneration
        let capturedSource = source

        startFinalTranscriptionTask(
            samples: finalSamples,
            pipeline: pipeline,
            source: capturedSource,
            generation: generation,
            fallbackText: finalFallbackText,
            capturedAt: Date()
        )
        scheduleTurnCommit(source: source)
    }

    /// The speech ended with nothing left in the buffer: every chunk of the
    /// segment had already been cut off for transcription.
    ///
    /// That is the normal ending of an answer over five seconds. The first quiet
    /// chunk after its last sentence is a pause, so `longSegmentCutIndex` cuts
    /// the whole segment there, while the VAD hangover still calls it speech.
    /// By the time the hangover ran out `finishSpeechSegment` had no audio to
    /// finish and was skipped, and with it everything that ends a turn: no
    /// commit was scheduled, and a commit that had already fired and deferred
    /// itself for "speech still active" was never looked at again. The answer
    /// sat as confirmed text, shown and then cleared, and was never committed.
    private func finishFullyCutSpeechSegment(pipeline: STTPipelineState, turn: TurnAssembly, source: AudioSource) {
        let srcName = source == .microphone ? "🎤 Mic" : "🔊 System"
        AppLogger.stt.debug("\(srcName): Speech END — segment already cut, \(pipeline.finalProcessingTasks.count) final(s) pending")

        endLocalDraftSession(source: source)
        markSpeechSegmentEnded(pipeline: pipeline, source: source)
        pipeline.beginSegment()
        pipeline.lastTranscribedFrameCount = 0
        pipeline.partialProcessingTask?.cancel()
        pipeline.partialProcessingTask = nil
        pipeline.partialRefreshQueued = false

        if !pipeline.finalProcessingTasks.isEmpty { turn.finalState = .transcribingFinal }
        // A deferred commit was waiting on this speech to end; the finals it was
        // also waiting on may all have landed already.
        finishDeferredCommitIfReady(source: source)
        if turn.hasConfirmedText || !batchTranscriptionsInFlight(for: source).isEmpty {
            scheduleTurnCommit(source: source)
        }
    }

    private func markSpeechSegmentEnded(pipeline: STTPipelineState, source: AudioSource) {
        pipeline.isSpeechDetected = false
        pipeline.speechStartTime = nil

        if source == .microphone {
            isSpeechDetected = false
            lastMicSpeechEndTime = Date()
            resetVoiceAnalysis()
        } else {
            lastSpeakerSpeechEndTime = Date()
        }
    }

    private func startFinalTranscriptionTask(
        samples: [Float],
        pipeline: STTPipelineState,
        source: AudioSource,
        generation: Int,
        fallbackText: String,
        capturedAt: Date
    ) {
        let previousTask = pipeline.latestFinalProcessingTask
        let task = Task { @MainActor [weak self] in
            await previousTask?.value
            guard let self else { return }

            if !Task.isCancelled {
                await self.transcribe(
                    samples: samples,
                    isFinal: true,
                    source: source,
                    generation: generation,
                    fallbackText: fallbackText,
                    capturedAt: capturedAt
                )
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
            suspendVoiceAnalysis()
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
        if source == .microphone { refreshVoiceDeliveryState() }
    }

    private func finalizeTranscriptionTask(source: AudioSource, generation: Int) {
        if source == .microphone {
            finalizeMicTranscriptionTask(generation: generation)
        } else {
            finalizeSystemTranscriptionTask(generation: generation)
        }
    }

    private func finalizeMicTranscriptionTask(generation: Int) {
        micPipeline.finalProcessingTasks[generation] = nil
        micPipeline.pendingSplitHeadText[generation] = nil
        if micPipeline.latestFinalGeneration == generation {
            micPipeline.latestFinalProcessingTask = nil
            micPipeline.latestFinalGeneration = nil
        }
        isMicTranscribing = !micPipeline.finalProcessingTasks.isEmpty
        finishDeferredCommitIfReady(source: .microphone)
    }

    private func finalizeSystemTranscriptionTask(generation: Int) {
        systemPipeline.finalProcessingTasks[generation] = nil
        systemPipeline.pendingSplitHeadText[generation] = nil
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
            isSpeechActive: pipeline.isSpeechEffectivelyActive,
            // Recovered speech counts: it is the start of this turn, and
            // committing without it filed the sentence's end ahead of it.
            pendingFinalCount: batchTranscriptionsInFlight(for: source).count,
            hasConfirmedText: turn.hasConfirmedText,
            isDeferred: turn.commitDeferredUntilFinalsComplete
        )
        guard context.isDeferred else { return }
        guard !Self.shouldDeferTurnCommit(context) else { return }

        turn.commitDeferredUntilFinalsComplete = false
        guard Self.shouldCommitDeferredTurn(context) else {
            let label = source == .microphone ? "Mic" : "Speaker"
            AppLogger.stt.warning("⚠️ \(label): final transcription completed without usable text")
            discardUnusableDeferredTurn(source: source, pipeline: pipeline, turn: turn)
            return
        }

        let label = source == .microphone ? "Mic" : "Speaker"
        AppLogger.stt.info("⚡ \(label): all queued final segments completed — committing turn")
        commitPendingTurn(source: source)
    }

    /// Clears a failed final's live presentation state. Without this, an Apple
    /// recognizer task that ended empty left its last partial text in the lane;
    /// `syncSpeakerSpeechActive()` then treated that stale text as perpetual
    /// activity and the UI stayed on “Listening…” forever.
    private func discardUnusableDeferredTurn(
        source: AudioSource,
        pipeline: STTPipelineState,
        turn: TurnAssembly
    ) {
        setPartialTranscript("", for: source)
        pipeline.beginSegment()
        pipeline.resetPartialPeak()
        pipeline.speechStartTime = nil
        resetTurnTiming(turn)
        turn.finalState = .idle

        if source == .microphone {
            candidateAttributionDeferralStartedAt = nil
            isCandidateAttributionPending = false
        } else {
            syncSpeakerSpeechActive()
        }
        reconcileCandidateLiveTranscriptSuppression()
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
        publishSystemAudioLevel(chunkRMS)
        EventBus.shared.publish(.systemAudioLevel(rms: chunkRMS))
        updateSystemAudioActiveState(chunkRMS: chunkRMS)
        syncSpeakerSpeechActive()
    }

    /// Capture callbacks outpace what the level bars can show. Bound
    /// ObservableObject invalidation the same way `publishMicLevel` does.
    private func publishSystemAudioLevel(_ level: Float) {
        liveSystemAudioLevel = level
        let now = Date()
        guard now.timeIntervalSince(lastSystemLevelPublication) >= 0.1 else { return }
        lastSystemLevelPublication = now
        systemAudioLevel = level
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
            systemAudioLevel: liveSystemAudioLevel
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
    private func transcribe(
        samples: [Float],
        isFinal: Bool,
        source: AudioSource,
        generation: Int = 0,
        fallbackText: String? = nil,
        capturedAt: Date? = nil
    ) async {
        let durationSeconds = Double(samples.count) / AppConfig.audioSampleRate
        guard Self.shouldAttemptTranscription(.init(seconds: durationSeconds)) else { return }

        let srcName = source == .microphone ? "🎤" : "🔊"
        let turn = turnAssembly(for: source)
        let epoch = listeningEpoch

        AppLogger.stt.info("\(srcName) Transcribing \(String(format: "%.2f", durationSeconds), privacy: .public)s…")

        do {
            let rawEnvelope: TranscriptionEnvelope
            do {
                if let envelope = try await transcriptionEnvelope(
                    samples: samples,
                    isFinal: isFinal,
                    source: source,
                    durationSeconds: durationSeconds
                ) {
                    rawEnvelope = envelope
                } else if let fallback = recoveredFinalEnvelope(text: fallbackText, source: source) {
                    rawEnvelope = fallback
                    AppLogger.stt.warning("⚠️ \(srcName) Final engine returned no envelope; using latest live hypothesis")
                } else {
                    return
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // A cloud final can fail after its live caption already made it
                // to the screen. Do not leave that row in LISTENING forever:
                // promote the same-segment hypothesis, if one exists, and let
                // the normal commit/AI path decide whether it is usable.
                guard let fallback = recoveredFinalEnvelope(text: fallbackText, source: source) else {
                    throw error
                }
                rawEnvelope = fallback
                AppLogger.stt.warning("⚠️ \(srcName) Final engine failed; recovered from latest live hypothesis: \(error.localizedDescription, privacy: .public)")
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
                // Both local engines are pinned to the meeting's language — the
                // Apple lane by locale, Whisper by decode language — so foreign
                // script coming back from either is a hallucination, not speech.
                origin: rawEnvelope.engine == .nova3 ? .autoDetecting : .pinnedLocal,
                pinnedFallback: nil,
                allowsLocalTranslation: rawEnvelope.engine != .nova3
            ) else {
                return
            }
            guard epoch == listeningEpoch else {
                AppLogger.stt.info("\(srcName, privacy: .public) Dropped a transcription from a meeting that has ended")
                return
            }

            // A final pass can legitimately return no words even though the
            // live decoder already displayed a usable hypothesis. Resolve the
            // final text before the empty-result gate; otherwise
            // `commitPendingTurn` has nothing to drain and the AI pipeline is
            // never triggered for that question.
            //
            // Not when the final judged the audio non-speech: the live caption
            // came from the same recognizer on less of that audio, so it is the
            // invented text the final just rejected. Recovering it committed
            // loudspeaker noise as an extra "speaker" turn.
            let resolvedEnvelope: TranscriptionEnvelope
            let keepsRejectedHypothesis = isFinal && envelope.wasRejectedAsNonSpeech && source == .microphone
                && Self.rejectedFinalMayKeepHypothesis(hypothesis: fallbackText, samples: samples)
            if keepsRejectedHypothesis {
                AppLogger.stt.info("🗣️ \(srcName, privacy: .public) final rejected as non-speech, but the audio holds a clear voice — keeping the live words")
            }
            let resolvedFinalText = Self.resolvedFinalTranscriptText(
                finalText: envelope.normalizedText,
                fallbackText: isFinal && (!envelope.wasRejectedAsNonSpeech || keepsRejectedHypothesis) ? fallbackText : nil
            )
            if isFinal,
               !resolvedFinalText.isEmpty,
               envelope.normalizedText.isEmpty {
                resolvedEnvelope = TranscriptionEnvelope(
                    text: resolvedFinalText,
                    confidence: max(envelope.confidence, 0.60),
                    detectedLanguage: envelope.detectedLanguage,
                    engine: envelope.engine,
                    isFinal: true,
                    failureReason: envelope.failureReason ?? "empty_final_recovered_from_live_hypothesis"
                )
                AppLogger.stt.warning("⚠️ \(srcName) Empty final recovered from latest live hypothesis")
            } else {
                resolvedEnvelope = envelope
            }

            AppLogger.stt.info("📝 \(srcName) Transcribed \(resolvedEnvelope.text.count, privacy: .public) chars conf=\(resolvedEnvelope.confidence, privacy: .public)")

            guard !Task.isCancelled else { return }
            if !isFinal, let capturedAt, partialExecutionEngine(for: source) != .appleDictation {
                let pipeline = source == .microphone ? micPipeline : systemPipeline
                if pipeline.isSpeechDetected {
                    let wasHeldByNoise = pipeline.speechIsHeldByNoise
                    pipeline.recordWordEvidence(text: resolvedEnvelope.normalizedText, audioAt: capturedAt)
                    if pipeline.speechIsHeldByNoise {
                        handleSpeechHeldByNoise(pipeline: pipeline, source: source)
                        return
                    }
                    if wasHeldByNoise {
                        resumeSpeechAfterNoise(pipeline: pipeline, source: source)
                    }
                }
            }
            let keepsStockPhrase = source == .microphone && Self.micStockPhraseIsSpoken(
                samples: samples,
                couldBeSpeakerBleed: micTurnCouldBeSpeakerBleed
            )
            guard shouldApplyTranscriptionResult(isFinal: isFinal, source: source, generation: generation),
                  let processedText = processedTranscriptionText(from: resolvedEnvelope, keepsStockPhrase: keepsStockPhrase) else {
                return
            }

            guard let appliedFinal = applyTranscriptionResult(TranscriptionApplication(
                text: processedText,
                envelope: resolvedEnvelope,
                isFinal: isFinal,
                source: source,
                turn: turn,
                audioDuration: durationSeconds,
                generation: generation
            )) else { return }
            // The text the turn holds now, which bleed removal may have cut:
            // rolling back the uncut text found nothing to remove.
            guard recordFinalTranscriptionForDeduplication(
                appliedFinal,
                source: source,
                capturedAt: capturedAt ?? Date()
            ) else { return }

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

    private func recoveredFinalEnvelope(
        text: String?,
        source: AudioSource
    ) -> TranscriptionEnvelope? {
        guard let text,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        return TranscriptionEnvelope(
            text: text,
            confidence: 0.60,
            detectedLanguage: SpokenLanguageDetector.detect(
                text,
                fallback: WhisperModelResolver.currentLanguageCode()
            ),
            engine: partialExecutionEngine(for: source),
            isFinal: true,
            failureReason: "final_recovered_from_live_hypothesis"
        )
    }

    /// A final as it was added to its turn.
    private struct AppliedFinal {
        let text: String
        /// The speaker's sentences were cut from the line and these are what
        /// was left: words already judged not to be theirs.
        let isBleedResidual: Bool
    }

    private struct TranscriptionApplication {
        let text: String
        let envelope: TranscriptionEnvelope
        let isFinal: Bool
        let source: AudioSource
        let turn: TurnAssembly
        var audioDuration: Double? = nil
        var generation: Int = 0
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

    /// The text a final appended to its turn, or nil for a partial or a final
    /// that was all bleed.
    private func applyTranscriptionResult(_ application: TranscriptionApplication) -> AppliedFinal? {
        application.turn.detectedLanguage = application.envelope.detectedLanguage
        application.turn.confidence = application.envelope.confidence
        currentLanguage = application.envelope.detectedLanguage

        if application.isFinal {
            return applyFinalTranscription(application)
        }

        applyPartialTranscription(application.text, source: application.source, turn: application.turn, audioDuration: application.audioDuration)
        return nil
    }

    private func applyPartialTranscription(_ windowText: String, source: AudioSource, turn: TurnAssembly, audioDuration: Double?) {
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        let window = Self.streamingPartialPolicy(for: partialExecutionEngine(for: source)).windowSeconds
        let wasWindowed = (audioDuration ?? 0) + 0.05 >= window
        let processedText = wasWindowed
            ? Self.stitchWindowedPartial(previous: pipeline.lastPartialText, window: windowText)
            : windowText
        pipeline.lastPartialText = processedText

        // Live text = the turn's finalised segments, plus the recognizer's
        // current hypothesis for the segment in progress.
        let prefix = liveTextPrefix(source: source, turn: turn)
        applyStreamingPartial(
            fullPartial: prefix + processedText,
            processedText: processedText,
            source: source,
            audioDuration: audioDuration
        )
        turn.finalState = .streaming
    }

    /// The text appended to the turn, or nil when the whole final was bleed.
    private func applyFinalTranscription(_ application: TranscriptionApplication) -> AppliedFinal? {
        let pipeline = application.source == .microphone ? micPipeline : systemPipeline
        pipeline.resetPartialPeak()
        var text = application.text
        var isBleedResidual = false
        if application.source == .microphone, isSystemAudioServiceRunning, micTurnCouldBeSpeakerBleed {
            let speakerTexts = liveSystemTranscriptCandidates()
            if Self.isWhollySpeakerBleed(text, speakerTexts: speakerTexts)
                || Self.isSpeakerEchoFragment(text, speakerTexts: speakerTexts) {
                AppLogger.stt.info("🔇 Dropped a microphone line that is entirely the speaker's words")
                pipeline.pendingSplitHeadText[application.generation] = nil
                releaseEmptiedMicTurnStart(application.turn)
                setPartialTranscript(
                    liveTextPrefix(source: .microphone, turn: application.turn).trimmingCharacters(in: .whitespaces),
                    for: .microphone
                )
                scheduleTurnCommit(source: .microphone)
                return nil
            }
            if let residual = Self.textWithoutSpeakerBleed(text, speakerTexts: speakerTexts) {
                AppLogger.stt.info("🔇 Removed speaker bleed from the microphone line, kept the candidate's own words")
                text = residual
                isBleedResidual = true
            }
        }
        application.turn.appendConfirmedText(text)
        pipeline.pendingSplitHeadText[application.generation] = nil
        // A cut segment's head lands while the person is still talking: keep
        // showing the hypothesis for what they have said since.
        let liveTail = pipeline.isSpeechDetected ? pipeline.lastPartialText : ""
        setPartialTranscript(
            (liveTextPrefix(source: application.source, turn: application.turn) + liveTail)
                .trimmingCharacters(in: .whitespaces),
            for: application.source
        )

        if application.source == .microphone {
            updateMicSpeakerOverride(
                text: text,
                confidence: application.envelope.confidence,
                turn: application.turn
            )
        } else {
            application.turn.speakerOverride = .interviewer
        }

        let commitDelay = Self.postFinalCommitDelay(.init(
            isInterviewerTurn: Self.inferredSpeaker(
                source: application.source,
                speakerOverride: application.turn.speakerOverride
            ) == .interviewer,
            text: application.turn.confirmedText,
            intent: QuestionClassifier.shared.analyze(application.turn.confirmedText).intent
        ))
        // Speech judged over by the recognizer, not by a detector that noise keeps
        // open: the silence was already observed, so do not wait it out again.
        let delay = pipeline.speechIsHeldByNoise ? min(commitDelay, AppConfig.noiseEndCommitDelay) : commitDelay
        scheduleTurnCommit(source: application.source, delayOverride: delay)
        application.turn.finalState = .finalReady
        return AppliedFinal(text: text, isBleedResidual: isBleedResidual)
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
            systemAudioLevel: max(liveSystemAudioLevel, AppConfig.systemAudioEnergyThreshold),
            confidence: confidence
        )

        if Self.shouldRelabelMicAsInterviewer(context: context) {
            turn.speakerOverride = .interviewer
            AppLogger.stt.info("🔄 Mic transcription re-labeled as INTERVIEWER (system audio overlap)")
        } else {
            turn.speakerOverride = nil
        }
    }

    /// - Parameter capturedAt: when the audio behind `text` finished, not when its
    ///   transcript arrived. The large local Whisper model takes 6-10s for a 3s
    ///   segment on an M1, so measuring the window at arrival let real bleed of
    ///   the other person's question fall outside it and be committed twice.
    private func recordFinalTranscriptionForDeduplication(_ applied: AppliedFinal, source: AudioSource, capturedAt: Date) -> Bool {
        let text = applied.text
        if source == .microphone {
            guard recordMicFinalTranscription(text, capturedAt: capturedAt, isBleedResidual: applied.isBleedResidual) else {
                return false
            }
        }

        if source == .systemAudio {
            recordSystemFinalTranscription(text, capturedAt: capturedAt)
        }

        return true
    }

    private func recordMicFinalTranscription(_ text: String, capturedAt: Date, isBleedResidual: Bool) -> Bool {
        recentSystemFinals.removeAll { Self.dedupGap($0.time, capturedAt) > textDeduplicationWindow }
        // What is left after the speaker's sentences were cut is the
        // candidate's. A whole-line comparison then deleted the reply itself:
        // "Yes, I can hear you." after the echo of "Can you hear me okay?".
        let couldBeBleed = micTurnCouldBeSpeakerBleed && !isBleedResidual
        if couldBeBleed, Self.matchesCombinedSystemSegments(text, segments: recentSystemFinals.map(\.text)) {
            AppLogger.stt.info("Suppressing mic bleed spanning multiple system transcript segments")
            rollbackDuplicate(for: .microphone, text: text)
            return false
        }
        if couldBeBleed, let lastSys = lastSystemAudioTranscription,
           Self.dedupGap(lastSys.time, capturedAt) < textDeduplicationWindow,
           Self.textSimilarity(.init(lhs: lastSys.text, rhs: text)) >= textSimilarityThreshold {
            AppLogger.stt.info("🔇 Suppressing duplicate mic transcription (matches recent system audio)")
            rollbackDuplicate(for: .microphone, text: text)
            return false
        }

        lastMicTranscription = (text: text, time: capturedAt, couldBeBleed: couldBeBleed)
        return true
    }

    nonisolated static func dedupGap(_ first: Date, _ second: Date) -> TimeInterval {
        abs(first.timeIntervalSince(second))
    }

    private func recordSystemFinalTranscription(_ text: String, capturedAt: Date) {
        recentSystemFinals.removeAll { Self.dedupGap($0.time, capturedAt) > textDeduplicationWindow }
        recentSystemFinals.append((text, capturedAt))
        lastSpeakerTextAt = Date()
        recentSystemFinals = Array(recentSystemFinals.suffix(6))
        if let lastMic = lastMicTranscription, lastMic.couldBeBleed,
           Self.dedupGap(lastMic.time, capturedAt) < textDeduplicationWindow,
           Self.textSimilarity(.init(lhs: lastMic.text, rhs: text)) >= textSimilarityThreshold {
            AppLogger.stt.info("🔇 Replacing duplicate mic transcription with system audio")
            rollbackDuplicate(for: .microphone, text: lastMic.text)
            lastMicTranscription = nil
        }

        lastSystemAudioTranscription = (text: text, time: capturedAt)
    }

    private func transcriptionEnvelope(
        samples: [Float],
        isFinal: Bool,
        source: AudioSource,
        durationSeconds: Double
    ) async throws -> TranscriptionEnvelope? {
        let selectedEngine = currentTranscriptionEngine(for: source)
        let engine = Self.executionEngine(
            selectedEngine: selectedEngine,
            isFinal: isFinal,
            isLocalDraftLaneAvailable: isLocalDraftLaneAvailable
        )

        AppLogger.stt.info("⚙️ Selected Engine: \(selectedEngine.rawValue), execution: \(engine.rawValue)")

        switch engine {
        case .appleDictation:
            do {
                return try await appleTranscriptionEnvelope(
                    samples: samples,
                    source: source,
                    isFinal: isFinal
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // A draft lane that stops working must not take the live caption
                // down with it. Stop drafting locally and let the selected engine
                // answer this pass — Nova falls back to its own bounded cadence.
                guard selectedEngine != .appleDictation else { throw error }
                AppLogger.stt.warning("🎙️ On-device draft lane unavailable — falling back to \(selectedEngine.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
                isLocalDraftLaneAvailable = false
                return try await transcriptionEnvelope(
                    samples: samples,
                    isFinal: isFinal,
                    source: source,
                    durationSeconds: durationSeconds
                )
            }

        case .nova3:
            return try await cloudTranscriptionEnvelope(
                samples: samples,
                durationSeconds: durationSeconds,
                source: source,
                isFinal: isFinal
            )

        case .deepgramFlux, .soniox:
            // Live engines never reach this path while their socket is up:
            // transcripts arrive as turn events, not as replies to a per-segment
            // request. Getting here means the socket dropped mid-meeting, so the
            // batch engine covers the segment rather than losing it.
            AppLogger.stt.warning("⚡ \(engine.displayName, privacy: .public) socket down — transcribing this segment via batch cloud STT")
            return try await cloudTranscriptionEnvelope(
                samples: samples,
                durationSeconds: durationSeconds,
                source: source,
                isFinal: isFinal
            )

        case .whisper:
            try await ensureWhisperModelLoaded()
            return try await transcribeWithWhisperHybrid(samples: samples, isFinal: isFinal, source: source)
        }
    }

    private func cloudTranscriptionEnvelope(
        samples: [Float],
        durationSeconds: Double,
        source: AudioSource,
        isFinal: Bool
    ) async throws -> TranscriptionEnvelope? {
        let rms = Self.computeRMS(.init(samples: samples))
        let shouldUseCloud = Self.shouldRequestCloudTranscription(.init(
            durationSeconds: durationSeconds,
            rms: rms,
            isFinal: isFinal
        ))

        guard shouldUseCloud else {
            return nil
        }

        beginCloudRequest(for: source)
        defer { endCloudRequest(for: source) }

        do {
            let result = try await OpenAITranscriptionEngine.shared.transcribe(samples, isFinal: isFinal)
            let cloudEnvelope = TranscriptionEnvelope(result: result, engine: .nova3)
            guard cloudEnvelope.isUsable else {
                return nil
            }
            return cloudEnvelope
        } catch is CancellationError {
            throw CancellationError()
        } catch let cloudError {
            AppLogger.stt.warning("☁️ Nova online transcription failed: \(cloudError.localizedDescription, privacy: .public)")
            throw cloudError
        }
    }

    private func appleTranscriptionEnvelope(
        samples: [Float],
        source: AudioSource,
        isFinal: Bool
    ) async throws -> TranscriptionEnvelope {
        let engine = Self.appleSpeechEngine(for: source)
        try await ensureAppleSpeechModelLoaded(engine: engine, source: source)
        await engine.configure(languageCode: WhisperModelResolver.currentLanguageCode())
        await installApplePartialCallback(on: engine, source: source)

        do {
            let result = try await engine.transcribe(samples, supersedeActive: !isFinal)
            await engine.setOnPartial(nil)
            return TranscriptionEnvelope(result: result, engine: .appleDictation)
        } catch {
            await engine.setOnPartial(nil)
            throw error
        }
    }

    private func ensureAppleSpeechModelLoaded(
        engine: AppleSpeechEngine,
        source: AudioSource
    ) async throws {
        let loaded = await engine.isLoaded
        guard !loaded else { return }

        AppLogger.stt.info("⏳ Preparing Apple Dictation lane for \(source.rawValue, privacy: .public)…")
        isModelLoading = true
        defer { isModelLoading = false }
        try await engine.loadModel()
    }

    private func installApplePartialCallback(
        on engine: AppleSpeechEngine,
        source: AudioSource
    ) async {
        let capturedSource = source
        await engine.setOnPartial { @Sendable [weak self] partialText in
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
        let prefix = liveTextPrefix(source: source, turn: turn)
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
        let model = WhisperModelResolver.resolvedModel()
        guard !(await WhisperEngine.shared.isLoaded(model)) else { return }

        AppLogger.stt.info("⏳ Loading Whisper model…")
        isModelLoading = true
        defer { isModelLoading = false }

        try? await Task.sleep(nanoseconds: 50_000_000)
        try await WhisperEngine.shared.loadModel(model)
    }

    // MARK: - Utilities

    private func scheduleStreamingPartialIfNeeded(for source: AudioSource) {
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        guard pipeline.isSpeechDetected, !pipeline.speechFrames.isEmpty else {
            pipeline.partialRefreshQueued = false
            return
        }

        guard shouldStartStreamingPartial(pipeline: pipeline, source: source) else {
            return
        }

        startStreamingPartialTask(pipeline: pipeline, source: source)
    }

    /// The engine that actually runs a live caption pass. For Nova this is the
    /// on-device draft lane whenever it is available, so the cadence, the window
    /// and the per-segment budget below are all the cheap local ones.
    func partialExecutionEngine(for source: AudioSource) -> TranscriptionEngine {
        Self.executionEngine(
            selectedEngine: currentTranscriptionEngine(for: source),
            isFinal: false,
            isLocalDraftLaneAvailable: isLocalDraftLaneAvailable
        )
    }

    private func shouldStartStreamingPartial(pipeline: STTPipelineState, source: AudioSource) -> Bool {
        let policy = Self.streamingPartialPolicy(for: partialExecutionEngine(for: source))

        if let maximum = policy.maximumRequestsPerSegment,
           pipeline.streamingPartialRequestCount >= maximum {
            return false
        }

        // Never starve the live transcript by cancelling a decoder that is
        // close to completing. Queue exactly one newest-window refresh instead.
        if pipeline.queueStreamingPartialRefreshIfInFlight() {
            return false
        }

        guard pipeline.hasEnoughNewAudioForStreamingPartial(
            minTotalSeconds: policy.minimumAudioSeconds,
            minNewSeconds: policy.intervalSeconds,
            sampleRate: AppConfig.audioSampleRate
        ) else {
            return false
        }

        return true
    }

    private func startStreamingPartialTask(pipeline: STTPipelineState, source: AudioSource) {
        let policy = Self.streamingPartialPolicy(for: partialExecutionEngine(for: source))
        pipeline.partialRefreshQueued = false
        pipeline.streamingPartialRequestCount += 1
        pipeline.transcriptionGeneration += 1
        let generation = pipeline.transcriptionGeneration

        let maxPartialSamples = Int(policy.windowSeconds * AppConfig.audioSampleRate)
        let samplesToTranscribe = pipeline.partialWindowSamples(maxSamples: maxPartialSamples)
        pipeline.lastTranscribedFrameCount = pipeline.speechFrames.count

        let capturedAt = Date()
        pipeline.partialProcessingTask = Task { [weak self] in
            await self?.transcribe(samples: samplesToTranscribe, isFinal: false, source: source, generation: generation, capturedAt: capturedAt)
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

    /// Maps each capture source to an independent Apple Speech actor. A shared
    /// actor has one callback and one serial task chain, which caused the system
    /// transcript to remain at “Listening” whenever microphone work overlapped.
    nonisolated static func appleSpeechEngine(for source: AudioSource) -> AppleSpeechEngine {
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

        // Local Whisper is explicitly sold and labelled as on-device, free, and
        // private. Do not silently upload a final transcript for a cloud rescue:
        // users who want Nova's cloud accuracy choose Nova directly.
        guard Self.selectedWhisperPermitsCloudRescue else { return localEnvelope }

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
                    engine: .nova3,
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

    /// Kept as an explicit policy seam so the UI promise has a regression test.
    /// Changing this requires changing the user-visible privacy/cost contract.
    nonisolated static let selectedWhisperPermitsCloudRescue = false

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
        pinnedFallback: TranscriptionEnvelope?,
        allowsLocalTranslation: Bool = true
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
            guard isFinal, allowsLocalTranslation else { return pinnedFallback }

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
        if source == .microphone { releaseEmptiedMicTurnStart(turn) }
        setPartialTranscript(turn.confirmedText, for: source)
    }

    /// A mic turn whose only words were the speaker's echo no longer starts
    /// when that echo did. The candidate's reply, said into the same turn,
    /// kept the echo's start and was filed above the question it answered.
    private func releaseEmptiedMicTurnStart(_ turn: TurnAssembly) {
        guard turn.confirmedText.isEmpty else { return }
        turn.startedAt = micPipeline.isSpeechDetected ? Date() : nil
        turn.startedDuringSystemAudioActivity = false
    }

    func liveSystemTranscriptCandidates() -> [String] {
        var texts: [String] = []
        texts.append(speakerPartialTranscript)
        texts.append(confirmedSpeakerTranscript)
        if let lastSystemAudioTranscription {
            texts.append(lastSystemAudioTranscription.text)
        }
        // Live lanes end a turn at each sentence, while the mic's copy of the
        // echo arrives as one: "What's your name? And where are you from?"
        // was checked against the second sentence only, and its first stayed
        // on the mic as "You".
        let now = Date()
        texts += recentSystemFinals
            .filter { Self.dedupGap($0.time, now) < textDeduplicationWindow }
            .map(\.text)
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
            speakerActivityConfirmed: speakerIsActiveForLiveSuppression() && micTurnCouldBeSpeakerBleed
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
        guard let lastMicTranscription, lastMicTranscription.couldBeBleed else { return }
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

    func applyStreamingPartial(
        fullPartial: String,
        processedText: String,
        source: AudioSource,
        audioDuration: Double? = nil,
        now: Date = Date()
    ) {
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        // Keep the exact latest hypothesis available for final recovery. This
        // is intentionally separate from `turn.confirmedText`: it belongs only
        // to the open segment and must not duplicate earlier finalised words.
        pipeline.lastPartialText = processedText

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
            calculateWPM(text: processedText, audioDuration: audioDuration, now: now)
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
            engine: currentTranscriptionEngine(for: source),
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
            isSpeechActive: pipeline.isSpeechEffectivelyActive,
            // Recovered speech counts: it is the start of this turn, and
            // committing without it filed the sentence's end ahead of it.
            pendingFinalCount: batchTranscriptionsInFlight(for: source).count,
            hasConfirmedText: turn.hasConfirmedText,
            isDeferred: turn.commitDeferredUntilFinalsComplete
        )
        guard !Self.shouldDeferTurnCommit(context) else {
            markCommitDeferred(for: source)
            return
        }

        // A segment the recognizer heard as nothing (a cough, a chair, room
        // noise) must not stay open: its start time was inherited by the
        // candidate's next real sentence, which was then filed seconds too
        // early, above the question it answered, and the empty turn sat in the
        // attribution hold blanking the live line before anyone spoke.
        guard turn.hasConfirmedText else {
            if source == .microphone {
                candidateAttributionDeferralStartedAt = nil
                isCandidateAttributionPending = false
            }
            turn.commitDeferredUntilFinalsComplete = false
            resetTurnTiming(turn)
            // The live row may still show a hypothesis whose final was rejected
            // (a one-word "Friday." under Whisper's short-segment floor). Only
            // the deferred-commit path cleared it, so when the final landed
            // before this commit fired, the word stayed on screen under
            // LISTENING until the next sentence (live test, 2026-10-29).
            if Self.shouldClearStaleLiveText(
                liveText: partialTranscript(for: source),
                currentHypothesis: pipeline.lastPartialText,
                isSpeechActive: pipeline.isSpeechEffectivelyActive,
                transcriptionsInFlight: batchTranscriptionsInFlight(for: source).count
            ) {
                AppLogger.stt.info("🧹 \(source == .microphone ? "Mic" : "Speaker", privacy: .public): live line had no usable final — cleared")
                setPartialTranscript("", for: source)
                reconcileCandidateLiveTranscriptSuppression()
            }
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
                    systemAudioLevel: max(systemTurn.lastSegmentRMS, liveSystemAudioLevel)
                )),
                systemSpeechActive: systemPipeline.isSpeechDetected || isSpeakerSpeechActive,
                systemFinalPending: !systemPipeline.finalProcessingTasks.isEmpty,
                systemTranscribing: isSystemTranscribing || isSystemCloudTranscribing,
                recentSystemActivity: isSystemAudioRecentlyActiveForAttribution,
                elapsed: Date().timeIntervalSince(startedAt),
                startedDuringSystemAudioActivity: turn.startedDuringSystemAudioActivity,
                textDistinctFromSpeaker: !micTurnCouldBeSpeakerBleed || micTextIsDistinctFromSpeaker(),
                systemSpeechOverlapsTurn: systemSpeechOverlapsMicTurn(),
                hasCurrentSpeakerText: !(speakerPartialTranscript + confirmedSpeakerTranscript)
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                echoAwaitsSpeakerText: Self.micTurnOverlappedSpeaker(
                    turnStartedAt: turn.startedAt, overlapAt: micSpeakerOverlapAt
                ) && (lastSpeakerTextAt ?? .distantPast) < (micSpeakerOverlapAt ?? .distantPast)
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

            // When the wait ends, mic words the speaker never said stay the
            // candidate's. Words that match the speaker fall back to the
            // interviewer unless the local mic was clearly dominant. A later
            // system final is de-duplicated by ConversationContextManager.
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
        // A final already in flight when the user turned their voice off.
        guard !text.isEmpty, source == .systemAudio || isMicrophoneTranscriptionEnabled else {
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

    /// Whether what the microphone transcribed is unlike everything the other
    /// side has said, in whole or in any full sentence: speech of the user's own.
    private func micTextIsDistinctFromSpeaker() -> Bool {
        let text = confirmedMicTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        let speakerTexts = liveSystemTranscriptCandidates()
        return !Self.candidateTextMatchesSpeakerText(.init(candidateText: text, speakerTexts: speakerTexts))
            && Self.textWithoutSpeakerBleed(text, speakerTexts: speakerTexts) == nil
            && !Self.isWhollySpeakerBleed(text, speakerTexts: speakerTexts)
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
            speakerActivityConfirmed: recentSpeakerActivity && micTurnCouldBeSpeakerBleed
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

        var conversationTurn = ConversationTurn(
            speaker: speaker,
            text: text,
            timestamp: turn.startedAt ?? Date(),
            confidence: turn.confidence,
            detectedLanguage: turn.detectedLanguage,
            questionCategory: category,
            utteranceIntent: analysis.intent,
            transcriptSource: source == .systemAudio
                ? .systemAudio
                : (isSystemAudioServiceRunning ? .microphone : .microphoneOnly),
            speakerIdentityID: turn.speakerIdentityID
        )
        conversationTurn.pauseBefore = turn.providerPauseBefore
        return conversationTurn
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
            let pipeline = source == .microphone ? self.micPipeline : self.systemPipeline
            // Not the raw detector: noise holds it in "speech" for good, and the
            // committed answer then stayed on the live row under LISTENING, shown
            // twice, until the person spoke again (live test, 2026-10-28).
            guard Self.shouldClearLiveTextAfterCommit(
                liveText: self.partialTranscript(for: source),
                committedText: text,
                isSpeechDetected: pipeline.isSpeechEffectivelyActive
            ) else { return }
            self.setPartialTranscript("", for: source)
        }
    }

    private func finishCommittedTurn(source: AudioSource, turn: TurnAssembly) {
        lastStreamedCommitAt[source] = Date()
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
