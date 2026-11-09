import XCTest
@testable import MeetingFlow

final class InterviewPreflightTests: XCTestCase {
    func testReadySnapshotShowsAllCriticalChecksReady() {
        let snapshot = InterviewPreflightEngine.snapshot(for: InterviewPreflightInputs(
            microphone: .authorized,
            screenRecordingGranted: true,
            transcriptionEngine: .whisper,
            transcriptionReady: true,
            networkOnline: true,
            networkLatencyMs: 42,
            aiReady: true
        ))

        XCTAssertEqual(snapshot.overallState, .ready)
        XCTAssertEqual(snapshot.statusLabel, "Ready for meeting")
        XCTAssertTrue(snapshot.checks.allSatisfy { $0.state == .ready })
        let aiAccess = snapshot.checks.first(where: { $0.id == "ai-response" })
        XCTAssertEqual(aiAccess?.title, "AI access")
        XCTAssertEqual(aiAccess?.detail, "Account and credits ready · model checked when needed")
    }

    func testAccountStillLoadingIsCheckingNotLimited() {
        func ai(ready: Bool, checking: Bool) -> InterviewPreflightCheck? {
            InterviewPreflightEngine.snapshot(for: InterviewPreflightInputs(
                microphone: .authorized, screenRecordingGranted: true, transcriptionEngine: .whisper,
                transcriptionReady: true, networkOnline: true, aiReady: ready, aiChecking: checking
            )).checks.first { $0.id == "ai-response" }
        }
        XCTAssertEqual(ai(ready: false, checking: true)?.state, .checking)
        XCTAssertEqual(ai(ready: true, checking: true)?.state, .ready)
        XCTAssertEqual(ai(ready: false, checking: false)?.state, .limited)
    }

    func testOnDeviceModelStillLoadingIsCheckingNotUnavailable() {
        func transcription(loading: Bool, detail: String? = nil) -> InterviewPreflightCheck? {
            InterviewPreflightEngine.snapshot(for: InterviewPreflightInputs(
                microphone: .authorized, screenRecordingGranted: true, transcriptionEngine: .whisper,
                transcriptionReady: false, transcriptionDetail: detail, transcriptionLoading: loading,
                networkOnline: true, aiReady: true
            )).checks.first { $0.id == "transcription" }
        }
        let loading = transcription(loading: true)
        XCTAssertEqual(loading?.state, .checking)
        XCTAssertEqual(loading?.detail, "On-device model is loading. This only takes a moment.")
        XCTAssertEqual(transcription(loading: false)?.state, .limited, "a model that is not coming is still limited")
        XCTAssertEqual(transcription(loading: true, detail: "Not enough storage")?.state, .limited, "a real failure wins over loading")
    }

    func testTheModelCountsAsLoadingWhileItIsDownloadingOrCompilingButNotWhenFailed() {
        XCTAssertTrue(InterviewPreflightEngine.isModelPreparing(phase: .loading, isDownloading: false))
        XCTAssertTrue(InterviewPreflightEngine.isModelPreparing(phase: .downloading, isDownloading: true))
        XCTAssertTrue(InterviewPreflightEngine.isModelPreparing(phase: .idle, isDownloading: true))
        XCTAssertFalse(InterviewPreflightEngine.isModelPreparing(phase: .failed, isDownloading: false))
        XCTAssertFalse(InterviewPreflightEngine.isModelPreparing(phase: .paused, isDownloading: false))
        XCTAssertFalse(InterviewPreflightEngine.isModelPreparing(phase: .ready, isDownloading: false))
    }

    func testCloudCaptionsWithTheMicModelStillLoadingAreCheckingNotLimited() {
        func transcription(ready: Bool = false, loading: Bool, detail: String? = nil, needed: Bool = true) -> InterviewPreflightCheck? {
            InterviewPreflightEngine.snapshot(for: InterviewPreflightInputs(
                microphone: .authorized, screenRecordingGranted: true, transcriptionEngine: .soniox,
                transcriptionReady: ready, transcriptionDetail: detail, transcriptionLoading: loading, whisperNeeded: needed,
                networkOnline: true, aiReady: true
            )).checks.first { $0.id == "transcription" }
        }
        let loading = transcription(loading: true)
        XCTAssertEqual(loading?.state, .checking)
        XCTAssertEqual(loading?.detail, "Live cloud captions · uses credits. Your microphone model is loading.")
        XCTAssertEqual(transcription(ready: true, loading: false)?.state, .ready)
        XCTAssertEqual(transcription(ready: true, loading: false)?.detail, "Live cloud captions · uses credits")
        XCTAssertEqual(transcription(loading: false, needed: false)?.state, .ready, "a model nothing will use is not a limitation")
        let failed = transcription(loading: false, detail: "Not enough storage")
        XCTAssertEqual(failed?.state, .limited)
        XCTAssertEqual(failed?.detail, "Live cloud captions · uses credits. Microphone model: Not enough storage")
    }

    func testWhisperIsNeededWhereverTheMeetingWillUseIt() {
        XCTAssertTrue(TranscriptionRoutingMode.usesWhisper(routing: .smartSaver, selected: .soniox), "Smart Saver transcribes the mic on-device")
        XCTAssertTrue(TranscriptionRoutingMode.usesWhisper(routing: .localPrivacy, selected: .nova3))
        XCTAssertFalse(TranscriptionRoutingMode.usesWhisper(routing: .cloudQuality, selected: .whisper))
        XCTAssertFalse(TranscriptionRoutingMode.usesWhisper(routing: .cloudQuality, selected: .nova3))
    }

    func testAModelThatHasNotStartedYetIsPreparing() {
        XCTAssertTrue(InterviewPreflightEngine.isModelPreparing(phase: .idle, isDownloading: false))
    }

    func testMissingScreenPermissionIsActionableButDoesNotHideOtherChecks() {
        let snapshot = InterviewPreflightEngine.snapshot(for: InterviewPreflightInputs(
            microphone: .authorized,
            screenRecordingGranted: false,
            transcriptionEngine: .whisper,
            transcriptionReady: true,
            networkOnline: true,
            networkLatencyMs: 80,
            aiReady: true
        ))

        XCTAssertEqual(snapshot.overallState, .needsAttention)
        XCTAssertEqual(snapshot.checks.first(where: { $0.id == "interview-audio" })?.detail,
                       "Allow Screen & System Audio Recording to hear the other speaker")
    }

    func testCloudTranscriptionDisclosesCreditsWithoutMakingAHealthRequest() {
        let snapshot = InterviewPreflightEngine.snapshot(for: InterviewPreflightInputs(
            microphone: .authorized,
            screenRecordingGranted: false,
            transcriptionEngine: .deepgramFlux,
            transcriptionReady: false,
            networkOnline: true,
            networkLatencyMs: 0,
            aiReady: false
        ))

        let transcription = snapshot.checks.first(where: { $0.id == "transcription" })
        XCTAssertEqual(transcription?.state, .ready)
        XCTAssertTrue(transcription?.detail.contains("uses credits") == true)
        // Online with no measurement yet is not a limitation — see
        // `testUnmeasuredLatencyDoesNotRaiseAFalseWarningBeforeAnInterview`.
        XCTAssertEqual(snapshot.checks.first(where: { $0.id == "network" })?.state, .ready)
    }

    /// The pre-flight panel is the last thing a user sees before walking into an
    /// interview, so a warning on it has to mean something. Latency starts at 0
    /// because nothing has measured it yet; treating that as `.limited` put every
    /// first launch behind an orange "Ready with limitations" headline with
    /// nothing actually wrong.
    func testUnmeasuredLatencyDoesNotRaiseAFalseWarningBeforeAnInterview() {
        let snapshot = InterviewPreflightEngine.snapshot(for: InterviewPreflightInputs(
            microphone: .authorized,
            screenRecordingGranted: true,
            transcriptionEngine: .whisper,
            transcriptionReady: true,
            networkOnline: true,
            networkLatencyMs: 0,
            aiReady: true
        ))

        let network = snapshot.checks.first(where: { $0.id == "network" })
        XCTAssertEqual(network?.state, .ready)
        XCTAssertFalse(
            network?.detail.contains("not measured") == true,
            "the detail line should not advertise the app's own pending work: \(network?.detail ?? "")"
        )
        XCTAssertEqual(snapshot.overallState, .ready)
        XCTAssertEqual(snapshot.statusLabel, "Ready for meeting")
    }

    /// A genuinely slow link still has to warn — the fix above must not have
    /// disarmed the check entirely.
    func testAMeasuredSlowConnectionStillWarns() {
        let snapshot = InterviewPreflightEngine.snapshot(for: InterviewPreflightInputs(
            microphone: .authorized,
            screenRecordingGranted: true,
            transcriptionEngine: .whisper,
            transcriptionReady: true,
            networkOnline: true,
            networkLatencyMs: 450,
            aiReady: true
        ))

        XCTAssertEqual(snapshot.checks.first(where: { $0.id == "network" })?.state, .limited)
        XCTAssertEqual(snapshot.overallState, .limited)
    }

    /// "· no credits" sat directly above a row reading "credits ready", so it
    /// parsed as "you have no credits" rather than "this costs nothing".
    func testFreeTranscriptionSaysItCostsNothingRatherThanThatYouHaveNothing() {
        let snapshot = InterviewPreflightEngine.snapshot(for: InterviewPreflightInputs(
            microphone: .authorized,
            screenRecordingGranted: true,
            transcriptionEngine: .whisper,
            transcriptionReady: true,
            networkOnline: true,
            networkLatencyMs: 40,
            aiReady: true
        ))

        let detail = snapshot.checks.first(where: { $0.id == "transcription" })?.detail ?? ""
        XCTAssertTrue(detail.contains("uses no credits"), detail)
    }

    func testDeniedMicrophoneIsTheOnlyBlockingPermissionSignal() {
        let snapshot = InterviewPreflightEngine.snapshot(for: InterviewPreflightInputs(
            microphone: .denied,
            screenRecordingGranted: false,
            transcriptionEngine: .whisper,
            transcriptionReady: true,
            networkOnline: true,
            networkLatencyMs: 40,
            aiReady: true
        ))

        XCTAssertEqual(snapshot.overallState, .needsAttention)
        XCTAssertEqual(snapshot.checks.first(where: { $0.id == "microphone" })?.detail,
                       "Allow access in System Settings")
        XCTAssertEqual(snapshot.checks.first(where: { $0.id == "transcription" })?.state, .ready)
    }

    func testAppleDictationIsExplicitlyFreeAndHonorsSpeechPermission() {
        let snapshot = InterviewPreflightEngine.snapshot(for: InterviewPreflightInputs(
            microphone: .authorized,
            screenRecordingGranted: false,
            transcriptionEngine: .appleDictation,
            transcriptionReady: true,
            speechPermission: .denied,
            networkOnline: false,
            aiReady: false
        ))

        let transcription = snapshot.checks.first(where: { $0.id == "transcription" })
        XCTAssertEqual(transcription?.state, .needsAttention)
        XCTAssertEqual(transcription?.detail, "Allow Speech Recognition in System Settings")
        XCTAssertEqual(snapshot.checks.first(where: { $0.id == "network" })?.state, .needsAttention)
    }

    // MARK: Granting speaker access

    func testGrantUsesTheSystemPromptOnceThenSendsTheUserToSettings() {
        typealias Action = SystemAudioStatus.AccessAction
        XCTAssertEqual(Action.choose(granted: true, promptShown: false), .alreadyGranted)
        XCTAssertEqual(Action.choose(granted: true, promptShown: true), .alreadyGranted)
        XCTAssertEqual(Action.choose(granted: false, promptShown: false), .showSystemPrompt)
        // macOS never shows its prompt twice: a second press must open System Settings,
        // or someone who dismissed the prompt could never grant the access.
        XCTAssertEqual(Action.choose(granted: false, promptShown: true), .openSystemSettings)
    }

    func testMissingSpeakerPermissionNeedsAttentionAndHasNoOffState() {
        let snapshot = InterviewPreflightEngine.snapshot(for: InterviewPreflightInputs(
            microphone: .authorized, screenRecordingGranted: false, transcriptionEngine: .whisper,
            transcriptionReady: true, networkOnline: true, aiReady: true))
        let speaker = snapshot.checks.first { $0.id == "interview-audio" }
        XCTAssertEqual(speaker?.state, .needsAttention)
    }
}
