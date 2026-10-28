import XCTest
@testable import MeetingFlow

/// Steady room noise above the voice detector's threshold keeps a batch segment
/// open for good, so an answer was transcribed and then never committed. A
/// segment now also ends once the recognizer has heard no new word for a few
/// seconds of audio.
@MainActor
final class NoiseHeldSpeechTests: XCTestCase {

    private let start = Date(timeIntervalSinceReferenceDate: 1000)

    func testNewWordsKeepTheSegmentOpen() {
        let pipeline = STTPipelineState()
        for second in 0..<10 {
            pipeline.recordWordEvidence(text: "word number \(second)", audioAt: start.addingTimeInterval(Double(second)))
        }
        XCTAssertFalse(pipeline.speechIsHeldByNoise)
    }

    func testWordlessAudioEndsTheSegmentAfterTheLimit() {
        let pipeline = STTPipelineState()
        pipeline.recordWordEvidence(text: "my answer", audioAt: start)
        let limit = AppConfig.noNewWordsSpeechEndSeconds
        pipeline.recordWordEvidence(text: "", audioAt: start.addingTimeInterval(1))
        pipeline.recordWordEvidence(text: "", audioAt: start.addingTimeInterval(1 + limit - 0.5))
        XCTAssertFalse(pipeline.speechIsHeldByNoise)
        pipeline.recordWordEvidence(text: "", audioAt: start.addingTimeInterval(1 + limit))
        XCTAssertTrue(pipeline.speechIsHeldByNoise)
    }

    /// A recognizer repeating the same hallucination over noise is not hearing words.
    func testRepeatedIdenticalTextCountsAsNoNewWords() {
        let pipeline = STTPipelineState()
        pipeline.recordWordEvidence(text: "Thank you.", audioAt: start)
        for step in 1...12 {
            pipeline.recordWordEvidence(text: "Thank you.", audioAt: start.addingTimeInterval(Double(step) * 0.3))
        }
        XCTAssertTrue(pipeline.speechIsHeldByNoise)
    }

    func testANewWordResetsTheCountdown() {
        let pipeline = STTPipelineState()
        pipeline.recordWordEvidence(text: "", audioAt: start)
        pipeline.recordWordEvidence(text: "", audioAt: start.addingTimeInterval(2.9))
        pipeline.recordWordEvidence(text: "and then I", audioAt: start.addingTimeInterval(3.2))
        pipeline.recordWordEvidence(text: "", audioAt: start.addingTimeInterval(4))
        XCTAssertFalse(pipeline.speechIsHeldByNoise)
    }

    /// A slow decoder answers late; what counts is when its audio was captured.
    func testEvidenceIsMeasuredInAudioTimeNotArrivalTime() {
        let pipeline = STTPipelineState()
        pipeline.recordWordEvidence(text: "", audioAt: start)
        pipeline.recordWordEvidence(text: "", audioAt: start.addingTimeInterval(0.3))
        XCTAssertFalse(pipeline.speechIsHeldByNoise)
    }

    /// Regression (live test, mic RMS 0.2-0.5): the detector never goes quiet, so
    /// a turn must stop counting as "speech active" once the words stop.
    func testSpeechStopsBlockingTheCommitOnceTheWordsStop() {
        let pipeline = STTPipelineState()
        pipeline.isSpeechDetected = true
        pipeline.recordWordEvidence(text: "how are you doing", audioAt: start)
        XCTAssertTrue(pipeline.isSpeechEffectivelyActive)
        for step in 1...8 {
            pipeline.recordWordEvidence(text: "how are you doing", audioAt: start.addingTimeInterval(Double(step) * 0.3))
        }
        XCTAssertTrue(pipeline.isSpeechDetected, "the detector still hears speech")
        XCTAssertFalse(pipeline.isSpeechEffectivelyActive)
    }

    func testNewWordsMakeSpeechActiveAgainAndRearmTheHandler() {
        let pipeline = STTPipelineState()
        pipeline.isSpeechDetected = true
        pipeline.recordWordEvidence(text: "first thing", audioAt: start)
        pipeline.recordWordEvidence(text: "first thing", audioAt: start.addingTimeInterval(1))
        pipeline.recordWordEvidence(text: "first thing", audioAt: start.addingTimeInterval(2.6))
        pipeline.heldByNoiseHandled = true
        XCTAssertFalse(pipeline.isSpeechEffectivelyActive)

        pipeline.recordWordEvidence(text: "and a second thing", audioAt: start.addingTimeInterval(3.5))
        XCTAssertTrue(pipeline.isSpeechEffectivelyActive)
        XCTAssertFalse(pipeline.heldByNoiseHandled)
    }

    func testNoSpeechDetectedMeansNotActiveRegardlessOfEvidence() {
        let pipeline = STTPipelineState()
        pipeline.recordWordEvidence(text: "hello", audioAt: start)
        XCTAssertFalse(pipeline.isSpeechEffectivelyActive)
    }

    func testANewSegmentForgetsTheEvidence() {
        let pipeline = STTPipelineState()
        pipeline.recordWordEvidence(text: "", audioAt: start)
        pipeline.recordWordEvidence(text: "", audioAt: start.addingTimeInterval(10))
        pipeline.heldByNoiseHandled = true
        pipeline.beginSegment()
        XCTAssertFalse(pipeline.speechIsHeldByNoise)
        XCTAssertFalse(pipeline.heldByNoiseHandled)
    }
}
