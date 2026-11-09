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

    nonisolated let acousticEcho = MeetingEchoFrontEnd.shared

    // MARK: - Published State

    @Published public internal(set) var isListening       = false
    /// When the current listening session began, or nil when idle.
    @Published public internal(set) var listeningStartedAt: Date?
    /// The meeting is still open but nothing is being heard, transcribed or
    /// answered. See ``pauseListening()``.
    @Published public internal(set) var isPaused = false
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
    @Published public internal(set) var currentLanguage   = "en"
    @Published public internal(set) var isSpeechDetected  = false
    @Published public internal(set) var isModelLoading      = false
    @Published public internal(set) var isCloudTranscribing = false
    @Published public internal(set) var isMicCloudTranscribing = false
    @Published public internal(set) var isSystemCloudTranscribing = false
    @Published public internal(set) var isMicTranscribing = false
    @Published public internal(set) var isSystemTranscribing = false
    /// Speaker RMS for the level bars. Throttled like `micLevel`; decisions
    /// inside this service read `liveSystemAudioLevel`, which is never stale.
    @Published public internal(set) var systemAudioLevel: Float = 0.0
    var liveSystemAudioLevel: Float = 0.0
    var lastSystemLevelPublication = Date.distantPast
    /// Real-time RMS energy of the microphone, updated every audio chunk.
    /// Drives the live audio level bars in the candidate transcript bubble.
    @Published public internal(set) var micLevel: Float = 0.0
    var lastMicLevelPublication = Date.distantPast
    /// True when the system audio pipeline has active VAD speech or energy within the 2s window.
    /// Allows the speaker bubble to appear before the first partial word arrives.
    @Published public internal(set) var isSpeakerSpeechActive: Bool = false
    /// True when the candidate bubble should be hidden because live mic text is judged
    /// to be speaker bleed-through while the speaker currently has priority.
    @Published public internal(set) var isCandidateLiveTranscriptSuppressed: Bool = false
    /// True while a microphone final is waiting for the system-audio pipeline to
    /// prove whether it is the local candidate or speaker bleed-through. The UI
    /// must not render unresolved text in the candidate lane.
    @Published public internal(set) var isCandidateAttributionPending: Bool = false
    
    /// Timestamp of the last successful transcription turn commit.
    /// Used by the UI to bridge the 'flicker' gap during history hand-off.
    @Published public internal(set) var lastMicCommitTime: Date = .distantPast
    @Published public internal(set) var lastSpeakerCommitTime: Date = .distantPast
    
    /// Current state of the candidate's speech delivery (pace and tone).
    public enum DeliveryState: String, Sendable {
        case good
        case tooFast
        case monotone
    }
    @Published public internal(set) var voiceDeliveryState: DeliveryState = .good

    // MARK: - Per-Source Turn Assembly

    var micTurn: TurnFinalization { micPipeline.finalization }
    var systemTurn: TurnFinalization { systemPipeline.finalization }

    /// Confirmed text from completed VAD segments in the current speaking turn.
    /// Accumulates across pauses until the turn commit timer fires.
    var confirmedMicTranscript: String {
        get { micTurn.confirmedText }
        set { micTurn.confirmedText = newValue }
    }

    var confirmedSpeakerTranscript: String {
        get { systemTurn.confirmedText }
        set { systemTurn.confirmedText = newValue }
    }

    /// Timer that commits the accumulated turn after a silence period.
    /// If speech resumes before it fires, the turn continues.
    var turnCommitTask: Task<Void, Never>?
    var speakerTurnCommitTask: Task<Void, Never>?
    var preloadTask: Task<Void, Never>?
    var candidateAttributionDeferralStartedAt: Date? {
        get { micTurn.attributionWaitStartedAt }
        set { micTurn.attributionWaitStartedAt = newValue }
    }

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

    /// Live captions could not connect because Meeting Flow's own service is
    /// down. The transcription model is not the problem, so this does not send
    /// anyone to Settings; the app keeps retrying.
    static let captionServiceUnreachableWarning =
        "Can't reach Meeting Flow's live captions right now. Retrying automatically."

    /// Warnings that Settings cannot fix get no Settings button.
    static func warningOpensSettings(_ message: String) -> Bool {
        !isOfflineWarning(message) && message != creditsStoppedWarning && message != aiLimitedWarning
            && message != captionServiceUnreachableWarning
            && message != SubscriptionService.accountUnreachableMessage
    }

    /// The banner for a meeting that started without working AI access, or nil.
    /// An unreachable account is the service's fault, not a sign-in or credit
    /// problem, so it gets its own words.
    static func aiUnavailableBanner(
        isListening: Bool,
        isOnline: Bool,
        hasLoadedAccount: Bool,
        canStartBillableRequest: Bool,
        accountUnreachable: Bool,
        currentWarning: String?
    ) -> String? {
        guard isListening, isOnline, hasLoadedAccount,
              !canStartBillableRequest, currentWarning == nil else { return nil }
        return accountUnreachable ? SubscriptionService.accountUnreachableMessage : aiLimitedWarning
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
    var lastMicSpeechEndTime: Date?
    var lastSpeakerSpeechEndTime: Date?

    /// Window within which new speech is considered a continuation of the previous turn.
    let continuationWindow: TimeInterval = 5.0

    /// Whether the system audio service has been started by AppDelegate.
    @Published public internal(set) var isSystemAudioServiceRunning = false {
        didSet { attribution.isCapturingSpeaker = isSystemAudioServiceRunning }
    }
    
    /// True if > 30 seconds have passed since the last detected speech.
    @Published public internal(set) var isProlongedSilence = false

    // MARK: - Diagnostics

    // Deliberately not `@Published`: both change on every system-audio chunk and
    // no view reads them, so publishing only invalidated the whole overlay.

    /// Total system audio chunks received (for debugging).
    public internal(set) var totalSystemAudioChunks: Int = 0
    /// Diagnostic status string for logs.
    public internal(set) var systemAudioDiagnostic: String = "Not started"

    // MARK: - Attribution

    /// Whose voice each mic line is. Owns the timeline both lanes leave behind
    /// and their recent finals; see ``AttributionArbiter``.
    var attribution = AttributionArbiter()

    /// Minimum RMS energy to consider system audio "active" (not silence/noise).
    /// See AppConfig.systemAudioEnergyThreshold for the tuning rationale.
    let systemAudioEnergyThreshold: Float = AppConfig.systemAudioEnergyThreshold

    /// Whether system audio is currently playing (speaker is speaking).
    var isSystemAudioPlayingNow: Bool { attribution.isSpeakerPlaying(at: Date()) }

    /// Whether the open mic turn could be the speaker's sound coming back. Not
    /// once it holds words from audio clear of the speaker.
    var micTurnCouldBeSpeakerBleed: Bool {
        !micTurn.holdsSpeechClearOfSpeaker && micTurnOverlappedSpeaker
    }

    /// The mic heard the speaker's voice during this turn: speech on both
    /// lanes at once, for more than a chunk. Unlike "the speaker is sounding
    /// now" it does not lapse when they stop, so the echo a live mic line
    /// still holds seconds later is recognised as theirs.
    var micTurnHeardSpeakerEcho: Bool {
        !micTurn.holdsSpeechClearOfSpeaker && AttributionArbiter.micTurnOverlappedSpeaker(
            turnStartedAt: micTurn.startedAt,
            overlapAt: attribution.micSpeakerOverlapAt
        )
    }

    /// The mic turn is the speaker's echo and nothing else: it ran over their
    /// sound and no chunk of it carries a voice of the user's.
    var micTurnLooksLikeEchoOnly: Bool {
        guard isSystemAudioServiceRunning, !micTurnHasOwnVoice else { return false }
        // A lane reports a turn seconds after it was spoken: where its words
        // lay says more than when it arrived.
        if let span = micTurn.providerAudioSpan { return attribution.micAudioOverlapsSpeaker(span) }
        guard let start = micTurn.startedAt else { return false }
        return micTurnHeardSpeakerEcho || attribution.micAudioOverlapsSpeaker(start...Date())
    }

    /// Mic audio from `audio` ran over the speaker's sound and carried no voice
    /// of the user's: it is the speaker coming back through the room, whatever a
    /// transcriber makes of it. Judged per segment on the local path, where one
    /// turn can hold the user's own words and then the echo of the next question.
    ///
    /// Only once the mic's echo level was known before the segment began: with
    /// headphones there is no echo, and a reply talked over the speaker was
    /// dropped as echo (2026-11-02 replay). One chunk of the user's voice at an
    /// edge is the start of their next sentence caught by the segment's tail,
    /// not words of theirs inside it.
    func micSegmentIsEchoOnly(_ audio: ClosedRange<Date>) -> Bool {
        guard isSystemAudioServiceRunning,
              let echoKnown = attribution.echoLevelKnownAt, echoKnown < audio.lowerBound,
              attribution.micAudioOverlapsSpeaker(audio) else { return false }
        let lead = AttributionArbiter.voiceOnsetLead
        return attribution.ownVoiceChunks(in: audio.lowerBound.addingTimeInterval(-lead)...audio.upperBound) <= 1
    }

    /// The mic audio still being transcribed on the local path, up to now.
    func openMicSegmentAudio(now: Date = Date()) -> ClosedRange<Date>? {
        let seconds = Double(micPipeline.speechFrames.count) / AppConfig.audioSampleRate
        guard seconds > 0 else { return nil }
        return now.addingTimeInterval(-seconds)...now
    }

    /// A chunk of this mic turn carried a voice that was not the speaker's echo.
    /// A turn with no start has not been seen to be echo, so it counts as theirs.
    func markMicTurnEvidenceStart() {
        micTurn.evidenceStartedAt = micTurn.startedAt
    }

    var micTurnHasOwnVoice: Bool {
        if let span = micTurn.providerAudioSpan {
            let slack = AttributionArbiter.voiceOnsetLead
            return attribution.micHadOwnVoice(in: span.lowerBound.addingTimeInterval(-slack)...span.upperBound.addingTimeInterval(slack))
        }
        guard let start = micTurn.evidenceStartedAt ?? micTurn.startedAt else { return true }
        return attribution.micHadOwnVoice(since: max(start, micTurn.previousTurnEndedAt ?? start))
    }

    var micTurnOverlappedSpeaker: Bool {
        attribution.micTurnCouldBeBleed(
            startedAt: micTurn.startedAt,
            startedDuringSpeakerSound: micTurn.startedDuringSystemAudioActivity,
            at: Date()
        )
    }

    /// Whether a mic final could be the speaker's sound, judged by when its own
    /// audio ran where that is known. The turn cannot say: a commit in the
    /// middle of the speaker's line starts a new one that never saw them begin.
    func micSegmentCouldBeSpeakerBleed(_ audio: ClosedRange<Date>?) -> Bool {
        guard let audio else { return micTurnCouldBeSpeakerBleed }
        return attribution.micAudioOverlapsSpeaker(audio)
    }

    /// New words on the speaker's lane since its last commit.
    public var speakerHasNewWords: Bool {
        !speakerPartialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Sound on the speaker's lane after `date`.
    public func speakerSoundedAfter(_ date: Date) -> Bool {
        attribution.speakerSoundedAfter(date)
    }

    /// Sound on the speaker's lane in the last chunk or so: they are talking
    /// right now, whether or not words have come back yet.
    public func speakerSounding(now: Date = Date()) -> Bool {
        attribution.speakerSounding(at: now)
    }

    /// Seconds since the speaker's lane last made a sound; infinite when it never has.
    public func speakerQuietFor(now: Date = Date()) -> TimeInterval {
        attribution.lastSpeakerSoundAt.map { now.timeIntervalSince($0) } ?? .infinity
    }

    var isSystemAudioRecentlyActiveForAttribution: Bool { attribution.isSpeakerRecentlyActive(at: Date()) }

    var lastStreamedCommitAt: [AudioSource: Date] = [:]
    /// When each live lane's provider last ended a turn, whatever became of it.
    var lastStreamedTurnEndAt: [AudioSource: Date] = [:]
    /// When the last words of each lane's previous turn were spoken, by the
    /// lane's own clock. A lane that reports a turn's end late says nothing about
    /// when the next one may begin.
    var lastStreamedWordsEndAt: [AudioSource: Date] = [:]
    /// Echo suspects the user also spoke in: only their echo may be cut from them.
    var echoSuspectsWithOwnVoice: Set<UUID> = []
    /// Mic turns committed as the user's that the mic heard the speaker during,
    /// so their words may be the speaker's echo. A lagging speaker lane
    /// delivers its text after them (`reclaimCommittedMicEcho`).
    var echoSuspectTurnIDs: Set<UUID> = []
    /// Each live lane's last hypothesis, for the turn the provider never ends.
    var draftWatchdogs: [AudioSource: StreamedDraftWatchdog] = [:]
    var staleDraftTask: Task<Void, Never>?
    /// A turn committed from a stale hypothesis; the provider's own end of the
    /// same turn, if it comes, must not commit it a second time.
    var forcedStreamEnds: [AudioSource: (text: String, at: Date)] = [:]
    /// End of the last committed turn on each live socket's audio clock. A new
    /// socket starts its clock at zero, so a connection clears its lane.
    var lastStreamedTurnAudioEnd: [AudioSource: Double] = [:]
    /// Each live lane's audio clock against the wall (`StreamClock`).
    var streamClocks: [AudioSource: StreamClock] = [:]
    var streamedFinalLedgers: [AudioSource: StreamedFinalLedger] = [:]

    /// Whether system audio is actually flowing (chunks with speech arrived recently).
    var isSystemAudioFlowing: Bool { attribution.isSpeakerFlowing(at: Date()) }

    /// Throttling for high-frequency Apple Speech partial updates (jitter prevention).
    var lastApplePartialUpdateTime: [AudioSource: Date] = [:]
    let applePartialThrottleInterval: TimeInterval = 0.166 // ~6Hz updates

    /// Whether live captions can be drafted on-device while a cloud engine owns
    /// the finals. Re-evaluated when a meeting starts and cleared if the lane
    /// ever fails, so one bad pass cannot keep costing latency all session.
    var isLocalDraftLaneAvailable: Bool = false

    /// Judges capture-to-processing lag over time; see `PipelineLagMonitor`.
    var pipelineLag = PipelineLagMonitor()

    /// The device has been behind real time long enough to tell the user. Flips
    /// only on a sustained change, never per chunk, so observers do not redraw
    /// on every audio buffer and the overlay chip does not flicker.
    @Published public internal(set) var isDeviceFallingBehind = false

    /// The meeting's streaming lanes. Not live until every lane confirms, and
    /// not live after any failure — the pipeline then behaves exactly as it
    /// does for Nova-3, so a server without `DEEPGRAM_API_KEY` degrades instead
    /// of going silent.
    var lanes = StreamingLaneSet()
    var activeStreamingKind: StreamingLaneEngine.StreamKind = .flux
    /// Batch transcriptions of speech a dead lane lost (recoverLostStreamingSpeech).
    var lostSpeechRecoveryTasks: [UUID: (source: AudioSource, task: Task<Void, Never>)] = [:]
    /// Bumped when a meeting starts or stops. A transcription that began in
    /// one meeting must not land in the next: a lane-loss recovery started
    /// 1.5s before Stop came back 6s later and was committed as "You" in the
    /// meeting started in between.
    var listeningEpoch = 0
    var isFluxShutdownInProgress = false

    lazy var laneSuspension = LaneSuspensionController(host: self)
    var enginePreloader: EnginePreloader { EnginePreloader(host: self) }
    /// Session accounting, surfaced in the meeting report so the saving is
    /// visible rather than merely claimed.
    var fluxSuspendedSeconds: TimeInterval { lanes.suspendedSeconds }
    static let streamingReconnectDelays: [TimeInterval] = [1.5, 4, 10]
    /// Between single retries once the burst above is spent on a provider outage.
    static let streamingSlowReconnectDelay: TimeInterval = 60
    var streamingReconnectAttempts = 0
    var streamingReconnectTask: Task<Void, Never>?
    var configurationRefreshTask: Task<Void, Never>?
    var runningConfiguration: String?
    var streamingGeneration = UUID()
    /// Latency trace only: sources whose current turn already logged its first live words.
    var liveWordsLoggedSources: Set<AudioSource> = []

    var isReconcilingCandidateLiveTranscript = false
    /// When the audio of the last mic final ended, on the batch path.
    var lastMicFinalAudioEnd: Date?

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

    /// Called by MeetingPipeline after SystemAudioCaptureService successfully starts (or fails).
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
            || warningMessage == Self.captionServiceUnreachableWarning
            || warningMessage == Self.streamingDroppedWarning
        if !isOnline {
            let engine = currentTranscriptionEngine()
            let onDevice = engine == .whisper || engine == .appleDictation
            if ownsWarning { warningMessage = onDevice ? Self.offlineLocalWarning : Self.offlineWarning }
            return
        }
        if ownsWarning { warningMessage = nil }
        guard !isPaused, !lanes.isLive, !isFluxShutdownInProgress,
              currentTranscriptionEngine().detectsEndOfTurn else { return }
        AppLogger.stt.info("⚡ Network back — reconnecting live transcription")
        streamingReconnectAttempts = 0
        scheduleStreamingReconnect()
    }

    /// Called by MeetingPipeline when SystemAudioCaptureService stops.
    public func deactivateSystemAudioMode() {
        guard isSystemAudioServiceRunning else { return }
        isSystemAudioServiceRunning = false
        
        // Restore warning message if we're still listening (meeting active)
        if isListening {
            warningMessage = "No system audio. Turn it on in Settings to capture the other speaker."
        }
        
        attribution.forgetSpeaker()
        isSpeakerSpeechActive = false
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

    var cancellables = Set<AnyCancellable>()

    // MARK: - Singleton

    public static let shared = STTService()
    private init() {
        // Both pipelines share the detector instances `vads` hands to the audio
        // queues, so a `reset()` through the pipeline and a `process()` on the
        // source queue act on the same state machine.
        micPipeline = STTPipelineState(vad: vads.microphone)
        systemPipeline = STTPipelineState(vad: vads.systemAudio, source: .systemAudio)
    }

    // MARK: - Lifecycle

    public func startListening() {
        guard !isListening else { return }
        listeningEpoch += 1
        acousticEcho.setEnabled(UserDefaults.standard.bool(forKey: MeetingEchoFrontEnd.preferenceKey))
        runningConfiguration = transcriptionConfigurationKey
        isListening = true
        resetVoiceAnalysis()
        resetPipelineLag()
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
        lastMicSpeechEndTime = nil
        attribution.beginMeeting()
        lastStreamedCommitAt.removeAll()
        echoSuspectTurnIDs.removeAll()
        echoSuspectsWithOwnVoice.removeAll()
        lastStreamedTurnEndAt.removeAll()
        lastStreamedWordsEndAt.removeAll()
        draftWatchdogs.removeAll()
        forcedStreamEnds.removeAll()
        staleDraftTask?.cancel()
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

        subscribeToCaptureSources()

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
            await self?.enginePreloader.preload()
        }
    }

    public func stopListening() {
        listeningEpoch += 1
        for entry in lostSpeechRecoveryTasks.values { entry.task.cancel() }
        lostSpeechRecoveryTasks.removeAll()
        attribution.forgetRecentSpeakerFinals()
        configurationRefreshTask?.cancel()
        configurationRefreshTask = nil
        acousticEcho.reset()
        runningConfiguration = nil
        preloadTask?.cancel()
        preloadTask = nil
        streamingReconnectTask?.cancel()
        streamingReconnectTask = nil
        streamingReconnectAttempts = 0
        resetPipelineLag()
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
        cancellables.removeAll()
        micPipeline.reset()
        systemPipeline.reset()
        micTurn.reset()
        systemTurn.reset()
        attribution.reset()
        partialTranscript = ""
        speakerPartialTranscript = ""
        cancelTurnCommitTimers()
        systemAudioLevel = 0.0
        liveSystemAudioLevel = 0.0
        lastMicSpeechEndTime = nil
        lastStreamedCommitAt.removeAll()
        echoSuspectTurnIDs.removeAll()
        echoSuspectsWithOwnVoice.removeAll()
        lastStreamedTurnEndAt.removeAll()
        lastStreamedWordsEndAt.removeAll()
        draftWatchdogs.removeAll()
        forcedStreamEnds.removeAll()
        staleDraftTask?.cancel()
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
        acousticEcho.reset()
        resetVoiceAnalysis()
        resetPipelineLag()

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
        acousticEcho.setEnabled(UserDefaults.standard.bool(forKey: MeetingEchoFrontEnd.preferenceKey))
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
            await self?.enginePreloader.preload()
        }
        AppLogger.stt.info("▶️ STTService: resumed")
    }

    var transcriptionConfigurationKey: String {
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

    // MARK: - Lane and turn state


}

// MARK: - Module hosts

extension STTService: EnginePreloadHost {
    var preloadEngine: TranscriptionEngine { currentTranscriptionEngine() }
    var preloadsSmartSaver: Bool { currentTranscriptionRoutingMode() == .smartSaver }
    var isCapturingSpeaker: Bool { isSystemAudioServiceRunning }
    var lanesAreLive: Bool { lanes.isLive }

    /// A load that failed earlier (low disk or memory at launch, say) blocks
    /// every later attempt until Retry in Settings. Starting a meeting is an
    /// explicit request, so it tries once more; a download the user paused
    /// stays paused, and per-chunk loads still never retry.
    var retriesFailedWhisperLoad: Bool { WhisperState.shared.phase == .failed }

    func connectLanes(kind: StreamingLaneEngine.StreamKind) async {
        await connectStreamingLanes(kind: kind)
    }

    func engineIsReady() {
        lastSpeechEndTime = Date()
    }
}

extension STTService: SegmentTranscriptionHost {
    func selectedEngine(for source: AudioSource) -> TranscriptionEngine {
        currentTranscriptionEngine(for: source)
    }
}

extension STTService: LaneSuspensionHost {
    var lanesAreShuttingDown: Bool { isFluxShutdownInProgress }
    var engineDetectsEndOfTurn: Bool { currentTranscriptionEngine().detectsEndOfTurn }
    // Soniox recognizes a follow-up more accurately in the original session.
    // Keep its speaker context through candidate speech; genuine silence still suspends.
    var preservesConversationContext: Bool { activeStreamingKind == .soniox }

    func turnIsOpen(on source: AudioSource) -> Bool {
        turnAssembly(for: source).isTurnOpen
    }

    func laneSocket(for source: AudioSource) -> any SuspendableLaneSocket {
        RelayLaneSocket(engine: Self.streamingEngine(for: source, kind: activeStreamingKind))
    }

    func abandonLanes() {
        disconnectFluxLanes()
    }
}

private struct RelayLaneSocket: SuspendableLaneSocket {
    let engine: StreamingLaneEngine

    func suspend() async {
        await engine.suspend()
    }

    func resume() async throws {
        let token = try await SupabaseService.shared.getAccessToken()
        try await engine.resume(accessToken: token)
    }
}
