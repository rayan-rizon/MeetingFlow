import AppKit
import AVFoundation
import Foundation

enum MeetingReportNotice: String {
    case noSpeech = "No speech captured. Check your mic and speaker sources."
    case screenOnly = "No speech captured; report covers screen captures only."

    var compactMessage: String {
        switch self {
        case .noSpeech: "No speech captured"
        case .screenOnly: "No speech captured · screen-only report"
        }
    }
}

// MARK: - Seams

/// The microphone as the meeting pipeline uses it.
@MainActor
protocol MicrophoneCapturing: AnyObject {
    var isCapturing: Bool { get }
    func requestMicrophonePermission() async -> Bool
    func startCapture() async throws
    func stopCapture()
}

extension AudioCaptureService: MicrophoneCapturing {}

/// The speaker tap as the meeting pipeline uses it.
@MainActor
protocol SpeakerAudioTap: AnyObject {
    var isCapturing: Bool { get }
    var captureStartedAt: Date? { get }
    var lastAudioOutputAt: Date? { get }
    func startCapture() async throws
    func stopCapture()
}

extension SystemAudioCaptureService: SpeakerAudioTap {}

/// What the meeting pipeline drives and reads on transcription.
@MainActor
protocol MeetingTranscription: AnyObject {
    var isListening: Bool { get }
    var errorMessage: String? { get set }
    var warningMessage: String? { get set }
    func startListening()
    func stopListening()
    func activateSystemAudioMode(error: String?)
    func deactivateSystemAudioMode()
    func clearSystemAudioWarning()
}

extension STTService: MeetingTranscription {}

// MARK: - MeetingPipeline

/// Starts, recovers and ends a meeting's capture: microphone, then speaker tap,
/// then transcription.
///
/// The pipeline owns both capture sources for the length of a meeting, and the
/// speaker tap's health loop and bounded recovery. Every start and stop entry
/// point comes through here. Permissions, the tap and the clock are injected,
/// so stall and recovery paths run in a test with a fake tap.
@MainActor
final class MeetingPipeline {

    @MainActor
    struct Dependencies {
        var transcription: any MeetingTranscription
        var status: SystemAudioStatus
        var defaults: UserDefaults
        var microphoneAuthorization: () -> AVAuthorizationStatus
        var screenRecordingGranted: () -> Bool
        /// The System Audio Recording grant the speaker tap needs. Separate from
        /// Screen Recording: macOS lists them apart and one does not imply the other.
        var systemAudioGranted: () -> Bool = { true }
        var makeMicrophone: () -> any MicrophoneCapturing
        var makeSpeakerTap: (_ onUnexpectedStop: @escaping @MainActor @Sendable (Error) -> Void) -> any SpeakerAudioTap
        var now: () -> Date
        var sleep: @MainActor (Duration) async -> Void
        /// Runs before transcription starts, on a fresh start and on a resume.
        var prepareMeeting: () -> Void
        /// Runs once a fresh start is fully up.
        var meetingDidStart: () -> Void
        /// Runs after transcription stops, on every stop.
        var meetingDidStop: () -> Void
        /// Snapshots the session, publishes its report and saves it. Returns
        /// the warning to leave on screen once the meeting has ended.
        var publishReport: () -> String?
        /// Shows the finished report, or collapses the panel when there is none.
        var presentMeetingEnd: () -> Void
    }

    enum StartBlocker: Equatable {
        case screenRecordingPermission
        case systemAudioPermission
    }

    static let stealthOnMeetingStartKey = "stealthOnMeetingStart"

    private let dependencies: Dependencies
    private var microphone: (any MicrophoneCapturing)?
    private var speakerTap: (any SpeakerAudioTap)?
    private var speakerRestartTask: Task<Void, Never>?
    private var speakerHealthTask: Task<Void, Never>?
    private var speakerRestartAttempt = 0

    private var transcription: any MeetingTranscription { dependencies.transcription }
    private var status: SystemAudioStatus { dependencies.status }

    init(dependencies: Dependencies) {
        self.dependencies = dependencies
    }

    nonisolated static func startBlocker(screenRecordingGranted: Bool, systemAudioGranted: Bool = true) -> StartBlocker? {
        if !screenRecordingGranted { return .screenRecordingPermission }
        if !systemAudioGranted { return .systemAudioPermission }
        return nil
    }

    // MARK: - Launch

    func warmUpAtLaunch() {
        // Whisper warm-up: load and prime the model in the background so the Neural Engine
        // is ready before the user speaks. Eliminates the 400–800ms cold-start latency on
        // first inference that can race against the turn commit timer.
        Task.detached(priority: .utility) {
            let engineRaw = UserDefaults.standard.string(forKey: "transcriptionEngine")
                ?? TranscriptionEngine.defaultEngine.rawValue
            let modeRaw = UserDefaults.standard.string(forKey: "transcriptionRoutingMode")
                ?? TranscriptionRoutingMode.defaultMode.rawValue
            // Only warm Whisper when something will use it. This used to warm for
            // every engine, so a Nova-3 user paid for a
            // multi-hundred-megabyte model load at every launch — and if the model
            // was not on disk yet, `loadModel` downloads it, which is why a cloud
            // user saw a model-download banner for an engine they never selected.
            // Smart Saver (the default) always transcribes the microphone with
            // Whisper, whatever the engine preference says; skipping it there
            // left a ~28s cold load for the first meeting.
            // Judge by the engine the meeting will really run, not the raw
            // preference: Cloud Quality never runs Whisper, Local Privacy does.
            let mode = TranscriptionRoutingMode(rawValue: modeRaw) ?? TranscriptionRoutingMode.defaultMode
            let selected = TranscriptionEngine(rawValue: engineRaw) ?? TranscriptionEngine.defaultEngine
            let whisperInUse = TranscriptionRoutingMode.usesWhisper(routing: mode, selected: selected)
            guard whisperInUse else {
                AppLogger.app.info("Skipping Whisper warm-up — engine is \(engineRaw, privacy: .public)")
                return
            }
            do {
                try await WhisperEngine.shared.loadModel(WhisperModelResolver.resolvedModel())
                await WhisperEngine.shared.warmup()
                AppLogger.app.info("✅ Whisper model pre-warmed at launch")
            } catch {
                AppLogger.app.warning("⚠️ Whisper warmup failed at launch: \(error.localizedDescription)")
            }
        }

        // Use Task.detached to fully detach from MainActor isolation.
        Task.detached(priority: .utility) {
            // Start companion server immediately if previously enabled
            let isAuthenticated = await MainActor.run { SupabaseService.shared.isAuthenticated }
            if UserDefaults.standard.bool(forKey: "companionModeEnabled")
                && isAuthenticated {
                await MainActor.run { LocalWebServer.shared.start() }
                AppLogger.app.info("✅ Companion server started (restored from settings)")
            }
        }
    }

    // MARK: - Start

    /// Starts the audio capture → system capture → STT pipeline only after the
    /// required permissions are ready. The meeting timer must not start while a
    /// source is blocked, so callers await the success result.
    @discardableResult
    func start() async -> Bool {
        if let blocker = Self.startBlocker(screenRecordingGranted: dependencies.screenRecordingGranted(),
                                           systemAudioGranted: dependencies.systemAudioGranted()) {
            status.setFailure(AppError.audioPermissionDenied)
            transcription.errorMessage = nil
            transcription.warningMessage = nil
            AppLogger.audio.warning("Meeting start blocked — \(blocker == .systemAudioPermission ? "System Audio Recording" : "Screen Recording", privacy: .public) permission is required")
            return false
        }

        enableStealthForMeetingStart()

        guard !resumeExistingPipelineIfPossible() else { return true }

        let capture = microphone ?? dependencies.makeMicrophone()
        microphone = capture
        return await start(using: capture)
    }

    /// Every start path (control bar, menu bar, detected call, shortcut) comes
    /// through here, so the overlay is hidden from the share before the first
    /// caption or answer can appear. Turning stealth off mid-meeting still sticks.
    private func enableStealthForMeetingStart() {
        let defaults = dependencies.defaults
        guard defaults.bool(forKey: Self.stealthOnMeetingStartKey),
              !defaults.bool(forKey: "isStealthMode") else { return }
        defaults.set(true, forKey: "isStealthMode")
        AppLogger.app.info("Stealth Mode turned on for meeting start")
    }

    private func resumeExistingPipelineIfPossible() -> Bool {
        guard let existing = microphone, existing.isCapturing else { return false }

        if !transcription.isListening {
            dependencies.prepareMeeting()
            transcription.startListening()
        }
        AppLogger.audio.info("Audio pipeline already running")
        return true
    }

    private func start(using capture: any MicrophoneCapturing) async -> Bool {
        guard await ensureMicrophonePermission(for: capture) else { return false }

        do {
            try await capture.startCapture()
            guard await startConfiguredSpeakerCapture() else {
                capture.stopCapture()
                microphone = nil
                AppLogger.audio.warning("Meeting start rolled back — speaker capture did not become active")
                return false
            }
            dependencies.prepareMeeting()
            transcription.startListening()
            dependencies.meetingDidStart()
            AppLogger.audio.info("✅ Audio pipeline started — isCapturing=\(capture.isCapturing) isListening=\(self.transcription.isListening)")
            return true
        } catch {
            AppLogger.logError(error, context: "MeetingPipeline.startCapture", logger: AppLogger.audio)
            transcription.errorMessage = ErrorPresentation.message(for: error, fallback: "Couldn’t start the microphone. Check Microphone access in System Settings and your selected audio device, then try again.")
            return false
        }
    }

    private func ensureMicrophonePermission(for capture: any MicrophoneCapturing) async -> Bool {
        let authorization = dependencies.microphoneAuthorization()
        switch authorization {
        case .authorized:
            AppLogger.audio.info("Microphone already authorized — skipping permission request")
            return true
        case .notDetermined:
            let granted = await capture.requestMicrophonePermission()
            if !granted {
                AppLogger.audio.warning("⚠️ Microphone permission denied at startup")
                transcription.errorMessage = "⚠️ Microphone access denied."
            }
            return granted
        case .denied, .restricted:
            handleUnavailableMicrophonePermission(authorization)
            return false
        @unknown default:
            AppLogger.audio.warning("⚠️ Unknown microphone authorization status")
            transcription.errorMessage = "⚠️ Unknown microphone authorization status."
            return false
        }
    }

    private func handleUnavailableMicrophonePermission(_ authorization: AVAuthorizationStatus) {
        let statusName = authorization == .denied ? "denied" : "restricted"
        AppLogger.audio.warning("⚠️ Microphone permission \(statusName) — cannot start capture")
        EventBus.shared.publish(.errorOccurred(.audioPermissionDenied))
        transcription.errorMessage = "⚠️ Microphone access denied. Check System Settings > Privacy & Security."
    }

    private func startConfiguredSpeakerCapture() async -> Bool {
        await startSpeakerCapture()
        return status.isActive
    }

    // MARK: - Stop

    /// End the meeting the way a user means it: capture the session, publish the
    /// report, then tear the pipeline down.
    ///
    /// Every stop entry point routes through here. Only the control bar used to
    /// build the report, so stopping from the menu bar silently discarded the
    /// whole session.
    func finish() {
        // Publish the final warning as part of the stop transaction. Posting the
        // hide first let SwiftUI draw a banner after the native panel had already
        // shrunk to the bar height, which produced a clipped strip on stop.
        stop(preservingWarning: dependencies.publishReport())
    }

    /// Stops the full audio capture → STT pipeline.
    ///
    /// Prefer `finish()` for a user-initiated stop; this is the teardown half on
    /// its own, for sign-out and other involuntary ends.
    func stop(preservingWarning: String? = nil) {
        transcription.stopListening()
        dependencies.meetingDidStop()
        transcription.errorMessage = nil
        transcription.warningMessage = nil
        microphone?.stopCapture()
        microphone = nil

        // Fully stop system audio so it cleans up SCK streams
        stopSpeakerCapture()

        if let preservingWarning {
            transcription.warningMessage = preservingWarning
        }
        dependencies.presentMeetingEnd()

        AppLogger.audio.info("Audio pipeline stopped")
    }

    /// App termination: no report, no status changes, just release the hardware.
    func shutDown() {
        transcription.stopListening()
        microphone?.stopCapture()
        speakerRestartTask?.cancel()
        speakerHealthTask?.cancel()
        speakerTap?.stopCapture()
    }

    // MARK: - Speaker Capture

    /// Start capturing system audio (interviewer speaker output).
    func startSpeakerCapture() async {
        AppLogger.audio.debug("System audio capture requested")
        if let existing = speakerTap, existing.isCapturing {
            AppLogger.audio.info("System audio capture already running")
            status.setActive()
            transcription.activateSystemAudioMode(error: nil)
            startSpeakerHealthMonitoring(for: existing)
            return
        }

        // Permission is an explicit preflight. Capture never raises a surprise
        // system prompt after the meeting has already started.
        if !dependencies.screenRecordingGranted() || !dependencies.systemAudioGranted() {
            AppLogger.audio.debug("System-audio start blocked — Screen or System Audio Recording not granted")
            status.setFailure(AppError.audioPermissionDenied)
            transcription.activateSystemAudioMode(error: "Screen Recording permission required")
            return
        }

        status.setStarting()
        speakerTap = nil
        let tap = dependencies.makeSpeakerTap { [weak self] error in
            self?.handleUnexpectedSpeakerStop(error)
        }
        speakerTap = tap
        do {
            try await tap.startCapture()
            // Signal STTService that dual-source mode is now active.
            // Mic audio will be locked as .candidate; system audio as .interviewer.
            status.setActive()
            transcription.activateSystemAudioMode(error: nil)
            speakerRestartAttempt = 0
            speakerRestartTask = nil
            startSpeakerHealthMonitoring(for: tap)
            AppLogger.audio.info("✅ System audio capture active — dual-source mode ON")
        } catch {
            speakerHealthTask?.cancel()
            speakerHealthTask = nil
            let errorMsg = error.localizedDescription
            AppLogger.logError(error, context: "SystemAudioCapture.start", logger: AppLogger.audio)
            speakerTap = nil

            // The stored preference stays ON so a transient failure doesn't force
            // the user to re-toggle it. `SystemAudioStatus` carries the real state
            // so the settings switch can show "Permission needed" instead of
            // silently reading as if capture were running. This is recorded on
            // silent background retries too — that is exactly when the user has no
            // other signal that speaker audio is missing.
            status.setFailure(error)
            transcription.activateSystemAudioMode(error: errorMsg)
            AppLogger.audio.warning("⚠️ System audio capture failed to start — STT falls back to text heuristics")
        }
    }

    /// Picks speaker capture back up once both speaker grants are in place.
    func retrySpeakerCaptureIfPermissionGranted() {
        guard status.state == .permissionRequired else { return }
        guard dependencies.screenRecordingGranted(), dependencies.systemAudioGranted() else { return }

        AppLogger.audio.info("🔓 Speaker permissions granted — retrying speaker capture")
        transcription.clearSystemAudioWarning()
        status.setStarting()

        Task { [weak self] in
            guard let self else { return }
            guard self.transcription.isListening else {
                self.status.setIdle()
                return
            }
            await self.startSpeakerCapture()
        }
    }

    private func handleUnexpectedSpeakerStop(_ error: Error) {
        guard speakerTap?.isCapturing == false else { return }

        speakerHealthTask?.cancel()
        speakerHealthTask = nil
        speakerTap = nil
        status.setDegraded("The speaker stream stopped unexpectedly")
        transcription.deactivateSystemAudioMode()
        transcription.warningMessage = "⚠️ Speaker audio stopped. Meeting Flow is reconnecting."
        AppLogger.audio.warning("System audio interrupted; scheduling recovery: \(error.localizedDescription, privacy: .public)")
        scheduleSpeakerRecovery()
    }

    /// ScreenCaptureKit does not always call `didStopWithError` when its output
    /// queue disappears. Poll the last decoded buffer instead of trusting only
    /// the stream's `isCapturing` flag, then route the failure through the same
    /// bounded recovery path used for explicit stream errors.
    private func startSpeakerHealthMonitoring(for tap: any SpeakerAudioTap) {
        speakerHealthTask?.cancel()
        guard let startedAt = tap.captureStartedAt else { return }

        speakerHealthTask = Task { [weak self, weak tap] in
            while !Task.isCancelled {
                await self?.dependencies.sleep(.seconds(2))
                guard !Task.isCancelled,
                      let self,
                      let tap,
                      self.speakerTap === tap,
                      tap.isCapturing,
                      self.transcription.isListening else {
                    return
                }

                if SystemAudioOutputHealth.requiresRecovery(
                    lastOutputAt: tap.lastAudioOutputAt,
                    startedAt: startedAt,
                    now: self.dependencies.now()
                ) {
                    self.handleStalledSpeakerOutput(for: tap)
                    return
                }
            }
        }
    }

    private func handleStalledSpeakerOutput(for tap: any SpeakerAudioTap) {
        guard speakerTap === tap, tap.isCapturing else { return }

        speakerHealthTask?.cancel()
        speakerHealthTask = nil
        speakerTap = nil
        tap.stopCapture()
        status.setDegraded()
        transcription.deactivateSystemAudioMode()
        transcription.warningMessage = "⚠️ Speaker audio paused. Meeting Flow is reconnecting."
        AppLogger.audio.error("System audio output stalled while SCStream remained active; rebuilding capture")
        scheduleSpeakerRecovery()
    }

    private func scheduleSpeakerRecovery() {
        guard transcription.isListening else { return }

        speakerRestartAttempt += 1
        guard let delay = SystemAudioCaptureRetryPolicy.delaySeconds(forAttempt: speakerRestartAttempt) else {
            transcription.warningMessage = "⚠️ System audio stopped. Toggle System Audio in Settings to retry."
            AppLogger.audio.error("System audio recovery exhausted after \(SystemAudioCaptureRetryPolicy.maxAttempts) attempts")
            return
        }

        speakerRestartTask?.cancel()
        speakerRestartTask = Task { [weak self] in
            await self?.dependencies.sleep(.seconds(delay))
            guard !Task.isCancelled, let self else { return }
            guard self.transcription.isListening else { return }

            await self.startSpeakerCapture()
            if self.speakerTap?.isCapturing != true {
                self.scheduleSpeakerRecovery()
            }
        }
    }

    /// Stop system audio capture.
    func stopSpeakerCapture() {
        speakerRestartTask?.cancel()
        speakerRestartTask = nil
        speakerHealthTask?.cancel()
        speakerHealthTask = nil
        speakerRestartAttempt = 0
        speakerTap?.stopCapture()
        speakerTap = nil
        status.setIdle()
        // Signal STTService to fall back to text-heuristic labeling.
        transcription.deactivateSystemAudioMode()
        AppLogger.audio.info("System audio capture stopped — dual-source mode OFF")
    }
}

// MARK: - Live Dependencies

extension MeetingPipeline.Dependencies {
    static var live: Self {
        Self(
            transcription: STTService.shared,
            status: .shared,
            defaults: .standard,
            microphoneAuthorization: { AVCaptureDevice.authorizationStatus(for: .audio) },
            screenRecordingGranted: { SystemAudioStatus.hasScreenRecordingPermission() },
            systemAudioGranted: { SystemAudioStatus.hasSystemAudioPermission() },
            makeMicrophone: { AudioCaptureService() },
            makeSpeakerTap: { SystemAudioCaptureService(onUnexpectedStop: $0) },
            now: { Date() },
            sleep: { try? await Task.sleep(for: $0) },
            prepareMeeting: { ResponseManager.shared.prepareForMeetingStart() },
            meetingDidStart: {
                warnIfAIAnswersUnavailable()
                MicrophoneMuteMonitor.shared.start()
            },
            meetingDidStop: { MicrophoneMuteMonitor.shared.stop() },
            publishReport: { publishMeetingReport() },
            presentMeetingEnd: { presentMeetingEnd() }
        )
    }

    /// Captions work without AI access; answers do not, so say so once. Account
    /// data that has not loaded yet reads as "no plan, no credits": checked at
    /// once, the banner flashed at most starts and vanished seconds later.
    private static func warnIfAIAnswersUnavailable() {
        Task { @MainActor in
            let subscription = SubscriptionService.shared
            if !subscription.hasLoadedInitialData || subscription.isLoading {
                await subscription.refresh()
            }
            guard let banner = STTService.aiUnavailableBanner(
                isListening: STTService.shared.isListening,
                isOnline: NetworkMonitorService.shared.isOnline,
                hasLoadedAccount: subscription.hasLoadedInitialData,
                canStartBillableRequest: subscription.canStartBillableRequest,
                accountUnreachable: subscription.isAccountUnreachable,
                currentWarning: STTService.shared.warningMessage
            ) else { return }
            STTService.shared.warningMessage = banner
        }
    }

    private static func publishMeetingReport() -> String? {
        StopMeetingConfirmation.shared.disarm()
        let stt = STTService.shared
        let turns = stt.reportSnapshot(merging: ConversationContextManager.shared.history)
        // Snapshot before `stop()` — stopping clears the capture state, and a
        // capture-only session is still a session worth reporting.
        let captures = ScreenCaptureViewModel.shared.sessionCaptures

        if !turns.isEmpty || !captures.isEmpty {
            MeetingReportService.shared.generateReport(
                turns: turns,
                responses: ResponseManager.shared.responseHistory,
                profileName: ProfileManager.shared.activeProfile.profileName,
                sessionCost: ResponseManager.shared.sessionCost,
                inputTokens: ResponseManager.shared.inputTokensThisSession,
                outputTokens: ResponseManager.shared.outputTokensThisSession,
                sessionStartedAt: stt.listeningStartedAt,
                captures: captures
            )
        }

        // Save while `currentReport` is still set — `startNewSession()` dismisses
        // the report, and a deferred save would then have nothing to attach to.
        ResponseManager.shared.saveCurrentSession()

        if turns.isEmpty && captures.isEmpty {
            // Silence here reads as a broken app: the meeting just ends and the
            // panel collapses with nothing to show for it.
            return MeetingReportNotice.noSpeech.rawValue
        }
        if turns.isEmpty {
            // Captures alone still produce a report; say why it has no transcript
            // rather than letting the empty talk-balance read as a bug.
            return MeetingReportNotice.screenOnly.rawValue
        }
        return nil
    }

    /// A meeting can be stopped while a response/final transcription task is
    /// still unwinding. Collapse the *real* panel immediately; otherwise its
    /// old transcript-sized mouse surface remains above the app underneath.
    ///
    /// A finished report is the one thing worth keeping the surface open for.
    /// Hiding unconditionally raced the report publisher — both land on the
    /// main run loop — and when the hide won, the report was never drawn.
    private static func presentMeetingEnd() {
        if MeetingReportService.shared.currentReport == nil {
            NotificationCenter.default.post(name: .hideTranscript, object: nil)
        } else {
            NotificationCenter.default.post(name: .showTranscript, object: nil)
        }
    }
}
