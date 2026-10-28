import XCTest
@testable import MeetingFlow

/// Smart Saver transcribes the candidate in segments that end at a silence.
/// One unbroken answer used to grow a single segment, and past 30s only its
/// newest audio was kept: a 39s answer was committed without its first three
/// sentences. Long segments are now cut at a pause and transcribed in pieces.
final class LongSpeechSegmentTests: XCTestCase {

    private let speech: Float = 0.08
    private let breath: Float = 0.01

    func testShortSegmentIsNeverCut() {
        let levels = [Float](repeating: speech, count: 12) + [breath]
        XCTAssertNil(STTService.longSegmentCutIndex(levels: levels, segmentSeconds: 3.9))
    }

    func testPauseAfterMinimumLengthCutsAtThatPause() {
        let levels = [Float](repeating: speech, count: 20) + [breath]
        XCTAssertEqual(STTService.longSegmentCutIndex(levels: levels, segmentSeconds: 6.3), 20)
    }

    func testNoPauseKeepsGrowingUntilHardLimit() {
        let levels = [Float](repeating: speech, count: 40)
        XCTAssertNil(STTService.longSegmentCutIndex(levels: levels, segmentSeconds: 12))
    }

    func testHardLimitCutsAtQuietestChunkInSecondHalf() {
        var levels = [Float](repeating: speech, count: 70)
        levels[10] = 0.001 // first half: too early to cut there
        levels[50] = 0.05
        let cut = STTService.longSegmentCutIndex(levels: levels, segmentSeconds: AppConfig.longSegmentCutHardSeconds + 1)
        XCTAssertEqual(cut, 50)
    }

    func testHardLimitStaysBelowTheContextThatUsedToDropAudio() {
        XCTAssertLessThan(AppConfig.longSegmentCutHardSeconds, AppConfig.maxWhisperContextSeconds)
        XCTAssertLessThanOrEqual(AppConfig.longSegmentCutMinSeconds, AppConfig.maxPartialAudioSeconds)
    }

    /// An answer's last sentence ends in a pause; the first quiet chunk of it
    /// cuts the whole segment, while the VAD hangover still reports speech.
    func testAnswerEndingInAPauseIsCutAtItsLastChunk() {
        let levels = [Float](repeating: speech, count: 30) + [breath]
        XCTAssertEqual(STTService.longSegmentCutIndex(levels: levels, segmentSeconds: 9.3), 30)
    }

    /// Regression: with nothing buffered, the end of speech used to be ignored,
    /// so the answer was never committed.
    func testSilenceAfterAFullyCutSegmentStillEndsTheTurn() {
        XCTAssertEqual(
            STTService.speechEndAction(isSpeechDetected: true, hasBufferedSpeech: false),
            .finishFullyCutSegment
        )
    }

    func testSilenceWithBufferedSpeechFinishesTheSegment() {
        XCTAssertEqual(
            STTService.speechEndAction(isSpeechDetected: true, hasBufferedSpeech: true),
            .finishSegment
        )
    }

    func testSilenceWithNoOpenSegmentDoesNothing() {
        XCTAssertEqual(
            STTService.speechEndAction(isSpeechDetected: false, hasBufferedSpeech: false),
            .stayIdle
        )
    }

    @MainActor
    func testSegmentLoudnessRetiresWithTheSegment() {
        let pipeline = STTPipelineState()
        pipeline.cutHeadPeakRMS = 0.07
        pipeline.beginSegment()
        XCTAssertEqual(pipeline.cutHeadPeakRMS, 0)
    }

    @MainActor
    func testTakingTheHeadKeepsTheTailAndShiftsChunkOffsets() {
        let pipeline = STTPipelineState()
        pipeline.speechFrames = (0..<9).map(Float.init)
        pipeline.segmentChunkLevels = [(end: 3, rms: 1), (end: 6, rms: 2), (end: 9, rms: 3)]
        pipeline.lastTranscribedFrameCount = 7
        pipeline.lastPartialText = "head words"

        let head = pipeline.takeSegmentHead(6)

        XCTAssertEqual(head, [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(pipeline.speechFrames, [6, 7, 8])
        XCTAssertEqual(pipeline.segmentChunkLevels.map(\.end), [3])
        XCTAssertEqual(pipeline.lastTranscribedFrameCount, 1)
        XCTAssertEqual(pipeline.lastPartialText, "")
    }
}
