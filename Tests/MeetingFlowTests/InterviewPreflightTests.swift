import XCTest
@testable import MeetingFlow

final class InterviewPreflightTests: XCTestCase {
    func testReadySnapshotShowsAllCriticalChecksReady() {
        let snapshot = InterviewPreflightEngine.snapshot(for: InterviewPreflightInputs(
            microphone: .authorized,
            systemAudioEnabled: true,
            screenRecordingGranted: true,
            transcriptionEngine: .whisper,
            transcriptionReady: true,
            networkOnline: true,
            networkLatencyMs: 42,
            aiReady: true,
            screenContextAvailable: true
        ))

        XCTAssertEqual(snapshot.overallState, .ready)
        XCTAssertEqual(snapshot.statusLabel, "Ready for interview")
        XCTAssertTrue(snapshot.checks.allSatisfy { $0.state == .ready })
        let aiAccess = snapshot.checks.first(where: { $0.id == "ai-response" })
        XCTAssertEqual(aiAccess?.title, "AI access")
        XCTAssertEqual(aiAccess?.detail, "Account and credits ready · model checked when needed")
    }

    func testMissingScreenPermissionIsActionableButDoesNotHideOtherChecks() {
        let snapshot = InterviewPreflightEngine.snapshot(for: InterviewPreflightInputs(
            microphone: .authorized,
            systemAudioEnabled: true,
            screenRecordingGranted: false,
            transcriptionEngine: .whisper,
            transcriptionReady: true,
            networkOnline: true,
            networkLatencyMs: 80,
            aiReady: true,
            screenContextAvailable: false
        ))

        XCTAssertEqual(snapshot.overallState, .needsAttention)
        XCTAssertEqual(snapshot.checks.first(where: { $0.id == "interview-audio" })?.detail,
                       "Allow Screen Recording to hear the other speaker")
        XCTAssertEqual(snapshot.checks.first(where: { $0.id == "screen-context" })?.state, .limited)
    }

    func testCloudTranscriptionDisclosesCreditsWithoutMakingAHealthRequest() {
        let snapshot = InterviewPreflightEngine.snapshot(for: InterviewPreflightInputs(
            microphone: .authorized,
            systemAudioEnabled: false,
            screenRecordingGranted: false,
            transcriptionEngine: .deepgramFlux,
            transcriptionReady: false,
            networkOnline: true,
            networkLatencyMs: 0,
            aiReady: false,
            screenContextAvailable: false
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
            systemAudioEnabled: true,
            screenRecordingGranted: true,
            transcriptionEngine: .whisper,
            transcriptionReady: true,
            networkOnline: true,
            networkLatencyMs: 0,
            aiReady: true,
            screenContextAvailable: true
        ))

        let network = snapshot.checks.first(where: { $0.id == "network" })
        XCTAssertEqual(network?.state, .ready)
        XCTAssertFalse(
            network?.detail.contains("not measured") == true,
            "the detail line should not advertise the app's own pending work: \(network?.detail ?? "")"
        )
        XCTAssertEqual(snapshot.overallState, .ready)
        XCTAssertEqual(snapshot.statusLabel, "Ready for interview")
    }

    /// A genuinely slow link still has to warn — the fix above must not have
    /// disarmed the check entirely.
    func testAMeasuredSlowConnectionStillWarns() {
        let snapshot = InterviewPreflightEngine.snapshot(for: InterviewPreflightInputs(
            microphone: .authorized,
            systemAudioEnabled: true,
            screenRecordingGranted: true,
            transcriptionEngine: .whisper,
            transcriptionReady: true,
            networkOnline: true,
            networkLatencyMs: 450,
            aiReady: true,
            screenContextAvailable: true
        ))

        XCTAssertEqual(snapshot.checks.first(where: { $0.id == "network" })?.state, .limited)
        XCTAssertEqual(snapshot.overallState, .limited)
    }

    /// "· no credits" sat directly above a row reading "credits ready", so it
    /// parsed as "you have no credits" rather than "this costs nothing".
    func testFreeTranscriptionSaysItCostsNothingRatherThanThatYouHaveNothing() {
        let snapshot = InterviewPreflightEngine.snapshot(for: InterviewPreflightInputs(
            microphone: .authorized,
            systemAudioEnabled: true,
            screenRecordingGranted: true,
            transcriptionEngine: .whisper,
            transcriptionReady: true,
            networkOnline: true,
            networkLatencyMs: 40,
            aiReady: true,
            screenContextAvailable: true
        ))

        let detail = snapshot.checks.first(where: { $0.id == "transcription" })?.detail ?? ""
        XCTAssertTrue(detail.contains("uses no credits"), detail)
    }

    func testDeniedMicrophoneIsTheOnlyBlockingPermissionSignal() {
        let snapshot = InterviewPreflightEngine.snapshot(for: InterviewPreflightInputs(
            microphone: .denied,
            systemAudioEnabled: false,
            screenRecordingGranted: false,
            transcriptionEngine: .whisper,
            transcriptionReady: true,
            networkOnline: true,
            networkLatencyMs: 40,
            aiReady: true,
            screenContextAvailable: false
        ))

        XCTAssertEqual(snapshot.overallState, .needsAttention)
        XCTAssertEqual(snapshot.checks.first(where: { $0.id == "microphone" })?.detail,
                       "Allow access in System Settings")
        XCTAssertEqual(snapshot.checks.first(where: { $0.id == "transcription" })?.state, .ready)
    }

    func testAppleDictationIsExplicitlyFreeAndHonorsSpeechPermission() {
        let snapshot = InterviewPreflightEngine.snapshot(for: InterviewPreflightInputs(
            microphone: .authorized,
            systemAudioEnabled: false,
            screenRecordingGranted: false,
            transcriptionEngine: .appleDictation,
            transcriptionReady: true,
            speechPermission: .denied,
            networkOnline: false,
            aiReady: false,
            screenContextAvailable: false
        ))

        let transcription = snapshot.checks.first(where: { $0.id == "transcription" })
        XCTAssertEqual(transcription?.state, .needsAttention)
        XCTAssertEqual(transcription?.detail, "Allow Speech Recognition in System Settings")
        XCTAssertEqual(snapshot.checks.first(where: { $0.id == "network" })?.state, .needsAttention)
    }
}
