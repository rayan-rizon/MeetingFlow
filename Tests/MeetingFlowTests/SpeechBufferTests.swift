import XCTest
@testable import MeetingFlow

/// The buffer a speech segment is collected in. The rules for opening it,
/// growing it and bounding it lived inline in `handleSpeechChunk`, where the only
/// way to reach them was a live capture.
@MainActor
final class SpeechBufferTests: XCTestCase {

    private func pipeline() -> STTPipelineState { STTPipelineState() }

    // MARK: Opening a segment

    func testASegmentOpensWithTheQuietChunkBeforeIt() {
        let p = pipeline()
        p.preRoll = [0.1, 0.2]

        p.adoptPreRollIfSegmentIsEmpty()

        XCTAssertEqual(p.speechFrames, [0.1, 0.2])
    }

    func testAnOpenSegmentDoesNotTakeInThePreRollAgain() {
        let p = pipeline()
        p.speechFrames = [0.9]
        p.preRoll = [0.1, 0.2]

        p.adoptPreRollIfSegmentIsEmpty()

        XCTAssertEqual(p.speechFrames, [0.9])
    }

    // MARK: Taking in speech

    func testSpeechIsAppendedMarkedAndItsLevelRecordedWhereItEnds() {
        let p = pipeline()
        p.preRoll = [0.1]

        p.appendSpeech(AudioChunk(samples: [0.5, 0.5]), rms: 0.4)
        p.appendSpeech(AudioChunk(samples: [0.7]), rms: 0.6)

        XCTAssertEqual(p.speechFrames, [0.5, 0.5, 0.7])
        XCTAssertTrue(p.isSpeechDetected)
        XCTAssertTrue(p.preRoll.isEmpty, "the pre-roll was spent opening the segment")
        XCTAssertEqual(p.segmentChunkLevels.map(\.end), [2, 3])
        XCTAssertEqual(p.segmentChunkLevels.map(\.rms), [0.4, 0.6])
    }

    // MARK: Pre-roll

    private var preRollLimit: Int { Int(AppConfig.speechPreRollSeconds * AppConfig.audioSampleRate) }

    func testThePreRollKeepsOnlyTheNewestAudio() {
        let p = pipeline()
        p.preRoll = [9, 9, 9]
        let newest = (0..<preRollLimit).map(Float.init)

        p.keepPreRoll(adding: AudioChunk(samples: newest))

        XCTAssertEqual(p.preRoll, newest, "older audio makes way for the newest")
    }

    func testThePreRollKeepsTheTailOfAChunkLongerThanItsLimit() {
        let p = pipeline()
        let long = (0..<(preRollLimit + 5)).map(Float.init)

        p.keepPreRoll(adding: AudioChunk(samples: long))

        XCTAssertEqual(p.preRoll, Array(long.suffix(preRollLimit)))
    }

    func testThePreRollGrowsFreelyUnderItsLimit() {
        let p = pipeline()
        p.preRoll = [1]

        p.keepPreRoll(adding: AudioChunk(samples: [2, 3]))

        XCTAssertEqual(p.preRoll, [1, 2, 3])
    }

    // MARK: Bounding the buffer

    private let limits = SpeechBufferLimits(maxSamples: 10, heldByNoiseMaxSamples: 4)

    func testABufferWithinBoundsIsLeftAlone() {
        let p = pipeline()
        p.speechFrames = Array(repeating: 0.1, count: 8)

        p.boundSpeechBuffer(limits)

        XCTAssertEqual(p.speechFrames.count, 8)
    }

    func testAnOverlongBufferKeepsOnlyTheNewestAudio() {
        let p = pipeline()
        p.speechFrames = (0..<12).map(Float.init)

        p.boundSpeechBuffer(limits)

        XCTAssertEqual(p.speechFrames, (2..<12).map(Float.init))
    }

    /// Held open by noise and already handed on: only enough to open the next
    /// utterance is worth keeping.
    func testNoiseThatWasAlreadyHandedOnIsTrimmedToTheShortBuffer() {
        let p = pipeline()
        p.speechFrames = (0..<8).map(Float.init)
        p.heldByNoiseHandled = true

        p.boundSpeechBuffer(limits)

        XCTAssertEqual(p.speechFrames, [4, 5, 6, 7])
    }

    func testTheStandardLimitsFollowTheConfiguredSeconds() {
        let standard = SpeechBufferLimits.standard

        XCTAssertEqual(standard.maxSamples, Int(AppConfig.maxWhisperContextSeconds * AppConfig.audioSampleRate))
        XCTAssertEqual(standard.heldByNoiseMaxSamples, Int(AppConfig.noiseHeldBufferSeconds * AppConfig.audioSampleRate))
        XCTAssertLessThan(standard.heldByNoiseMaxSamples, standard.maxSamples, "noise is kept shorter than a real segment")
    }

    // MARK: Final generations

    func testEachFinalGetsItsOwnIncreasingGeneration() {
        let p = pipeline()
        let first = p.beginFinalGeneration()
        let second = p.beginFinalGeneration()

        XCTAssertEqual(second, first + 1)
        XCTAssertEqual(p.transcriptionGeneration, second)
    }
}
