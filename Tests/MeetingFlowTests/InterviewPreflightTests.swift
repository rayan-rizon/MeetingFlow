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
        XCTAssertEqual(snapshot.checks.first(where: { $0.id == "network" })?.state, .limited)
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
