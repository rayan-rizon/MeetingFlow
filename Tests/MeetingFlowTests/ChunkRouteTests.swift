import XCTest
@testable import MeetingFlow

/// Where an audio chunk goes. These decisions used to sit inline in
/// `handleAudioChunk`, interleaved with the work that follows from them, so the
/// only way to check one was to run the live capture path.
final class ChunkRouteTests: XCTestCase {

    // MARK: Admission

    private func admits(
        _ source: AudioSource,
        paused: Bool = false,
        micTranscribed: Bool = true,
        micMuted: Bool = false
    ) -> Bool {
        ChunkRoute.admits(
            source: source,
            isPaused: paused,
            microphoneTranscribed: micTranscribed,
            microphoneMutedInCall: micMuted
        )
    }

    func testAChunkIsAdmittedWhenNothingHoldsItBack() {
        XCTAssertTrue(admits(.microphone))
        XCTAssertTrue(admits(.systemAudio))
    }

    func testPausingStopsBothLanes() {
        XCTAssertFalse(admits(.microphone, paused: true))
        XCTAssertFalse(admits(.systemAudio, paused: true))
    }

    func testSpeakerOnlyTranscriptKeepsTheMicrophoneOutOfTheEngineButNotTheSpeaker() {
        XCTAssertFalse(admits(.microphone, micTranscribed: false))
        XCTAssertTrue(admits(.systemAudio, micTranscribed: false))
    }

    func testBeingMutedInTheCallSilencesOnlyTheMicrophone() {
        XCTAssertFalse(admits(.microphone, micMuted: true))
        XCTAssertTrue(admits(.systemAudio, micMuted: true))
    }

    /// `isMicrophoneMutedInCall()` expires a lapsed report as it answers, so
    /// asking when the answer is not needed would change state for nothing.
    func testTheMuteStateIsOnlyAskedAboutWhenTheMicrophoneIsStillInPlay() {
        var asked = 0
        func ask(_ source: AudioSource, paused: Bool = false, micTranscribed: Bool = true) {
            _ = ChunkRoute.admits(
                source: source,
                isPaused: paused,
                microphoneTranscribed: micTranscribed,
                microphoneMutedInCall: { asked += 1; return false }()
            )
        }
        ask(.systemAudio)
        ask(.microphone, paused: true)
        ask(.microphone, micTranscribed: false)
        XCTAssertEqual(asked, 0)

        ask(.microphone)
        XCTAssertEqual(asked, 1)
    }

    // MARK: Route

    func testSpeakerBleedIsDroppedBeforeAnythingElseIsConsidered() {
        XCTAssertEqual(ChunkRoute.of(droppedAsBleed: true, streams: true, isSpeech: true), .dropAsBleed)
        XCTAssertEqual(ChunkRoute.of(droppedAsBleed: true, streams: false, isSpeech: false), .dropAsBleed)
    }

    func testAConnectedStreamOwnsSegmentationSoSpeechAndSilenceBothGoToTheSocket() {
        XCTAssertEqual(ChunkRoute.of(droppedAsBleed: false, streams: true, isSpeech: true), .streamToSocket)
        XCTAssertEqual(ChunkRoute.of(droppedAsBleed: false, streams: true, isSpeech: false), .streamToSocket)
    }

    func testWithoutAStreamTheVoiceVerdictPicksBetweenBufferingAndWindingDown() {
        XCTAssertEqual(ChunkRoute.of(droppedAsBleed: false, streams: false, isSpeech: true), .speech)
        XCTAssertEqual(ChunkRoute.of(droppedAsBleed: false, streams: false, isSpeech: false), .silence)
    }

    /// Dropping a chunk publishes the mic level as it decides; whether a stream
    /// is connected is only worth asking once the chunk is kept.
    func testTheStreamQuestionIsSkippedForADroppedChunk() {
        var asked = false
        _ = ChunkRoute.of(droppedAsBleed: true, streams: { asked = true; return true }(), isSpeech: true)
        XCTAssertFalse(asked)

        _ = ChunkRoute.of(droppedAsBleed: false, streams: { asked = true; return true }(), isSpeech: true)
        XCTAssertTrue(asked)
    }

    // MARK: Level

    func testAMeasuredLevelIsUsedAsIs() {
        XCTAssertEqual(STTService.level(of: [1, 1, 1, 1], precomputed: 0.25), 0.25)
        XCTAssertEqual(STTService.level(of: [1, 1, 1, 1], precomputed: 0), 0, "silence is a measurement, not a missing one")
    }

    func testAMissingLevelIsMeasuredFromTheSamples() {
        XCTAssertEqual(STTService.level(of: [0.5, -0.5, 0.5, -0.5], precomputed: -1), 0.5, accuracy: 0.0001)
    }
}
