import XCTest
@testable import MeetingFlow

/// 2026-11-10, Smart Saver, talking over Google Translate: the user said
/// "I'm good." and then the speaker played "Hey, what's up? What are you
/// doing?" again. The echo's first words ("Hey!", "Hey, what?") were appended to
/// the user's open line on their row, and the echo's words counted as
/// continued speech, so the user's turn waited ~9s to commit.
///
/// The speaker's lane runs behind the mic, so the words alone cannot say it is
/// echo yet. The audio can: the open segment ran over the speaker's sound and
/// carried no voice of the user's (the evidence the segment's final already
/// uses, `micSegmentIsEchoOnly`).
final class EchoAfterOwnWordsTests: XCTestCase {
    /// The user's turn holds "I'm good."; the speaker has played for 5s; the
    /// mic's open segment (the last 1.5s) is under the speaker's sound. The
    /// speaker's lane delivered the same phrase from the play before, as it had
    /// in the real run (it is still on file and is what the live gates compare to).
    @MainActor
    private func withOpenSegmentUnderSpeaker(
        userVoiceInSegment: Bool = false,
        _ body: (STTService) async throws -> Void
    ) async rethrows {
        ProfileManager.shared.debugOverrideActiveProfile(UserProfile())
        defer { ProfileManager.shared.debugOverrideActiveProfile(nil) }
        let service = STTService.shared
        let wasRunning = service.isSystemAudioServiceRunning
        service.cancelTurnCommitTimers()
        service.micTurn.reset()
        service.systemTurn.reset()
        service.attribution.reset()
        service.partialTranscript = ""
        service.speakerPartialTranscript = ""
        service.micPipeline.reset()
        service.isSystemAudioServiceRunning = true
        service.attribution.isCapturingSpeaker = true
        defer {
            service.cancelTurnCommitTimers()
            service.micTurn.reset()
            service.attribution.reset()
            service.partialTranscript = ""
            service.speakerPartialTranscript = ""
            service.micPipeline.reset()
            service.micPipeline.speechFrames = []
            service.micPipeline.isSpeechDetected = false
            service.isSystemAudioServiceRunning = wasRunning
        }

        let chunk = AppConfig.audioChunkDuration
        let now = Date()
        var t = now.addingTimeInterval(-5.0)
        while t <= now {
            service.attribution.hearSpeakerChunk(rms: 0.1, at: t)
            service.attribution.hearVoiceDecision(on: .systemAudio, isSpeech: true, at: t)
            // Echo reaches the mic at a fifth of the speaker's level.
            service.attribution.hearMicChunk(rms: 0.02, isSpeech: true, at: t.addingTimeInterval(0.05))
            service.attribution.hearVoiceDecision(on: .microphone, isSpeech: true, at: t.addingTimeInterval(0.05))
            t = t.addingTimeInterval(chunk)
        }
        if userVoiceInSegment {
            for offset in [-1.2, -0.9, -0.6] {
                service.attribution.hearMicChunk(rms: 0.09, isSpeech: true, at: now.addingTimeInterval(offset))
            }
        }
        _ = service.attribution.recordSpeakerFinal(
            "Hey, what's up? What are you doing?", capturedAt: now.addingTimeInterval(-12), at: now.addingTimeInterval(-9)
        )
        service.micTurn.startedAt = now.addingTimeInterval(-9)
        service.micTurn.appendConfirmedText("I'm good.")
        service.micPipeline.speechFrames = [Float](repeating: 0, count: Int(1.5 * AppConfig.audioSampleRate))
        service.micPipeline.isSpeechDetected = true
        try await body(service)
    }

    // MARK: The live row

    @MainActor
    func testTheEchoStartingAfterTheUsersWordsDoesNotJoinThemOnTheRow() async throws {
        try await withOpenSegmentUnderSpeaker { service in
            service.setPartialTranscript("I'm good. Hey!", for: .microphone)
            XCTAssertEqual(service.partialTranscript, "I'm good.", "the speaker's first word joined the user's line")
            service.setPartialTranscript("I'm good. Hey, what?", for: .microphone)
            XCTAssertEqual(service.partialTranscript, "I'm good.")
        }
    }

    @MainActor
    func testTheUsersWordsSaidOverTheSpeakerStayOnTheRow() async throws {
        try await withOpenSegmentUnderSpeaker(userVoiceInSegment: true) { service in
            service.setPartialTranscript("I'm good. Can you hear me?", for: .microphone)
            XCTAssertEqual(service.partialTranscript, "I'm good. Can you hear me?")
        }
    }

    // MARK: The user's turn commits

    @MainActor
    func testEchoWordsDoNotKeepTheUsersFinishedTurnOpen() async throws {
        try await withOpenSegmentUnderSpeaker { service in
            service.micPipeline.lastPartialText = "Hey!"
            XCTAssertFalse(service.speechBlocksTurnCommit(pipeline: service.micPipeline, turn: service.micTurn),
                           "the speaker's echo deferred the user's commit")
        }
    }

    @MainActor
    func testTheUsersOwnContinuationStillKeepsTheirTurnOpen() async throws {
        try await withOpenSegmentUnderSpeaker(userVoiceInSegment: true) { service in
            service.micPipeline.lastPartialText = "and also I wanted to say"
            XCTAssertTrue(service.speechBlocksTurnCommit(pipeline: service.micPipeline, turn: service.micTurn))
        }
    }
}
