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

    // MARK: - Live line with no usable final

    /// Regression (live test, 2026-10-29): "Friday." stayed on the live row for
    /// a minute after Whisper rejected its final as too unlikely to be speech.
    func testRejectedFinalLeavesNoLiveLine() {
        XCTAssertTrue(STTService.shouldClearStaleLiveText(
            liveText: "Friday.", currentHypothesis: "", isSpeechActive: true, transcriptionsInFlight: 0
        ), "the detector still hears noise, but no words are live")
        XCTAssertTrue(STTService.shouldClearStaleLiveText(
            liveText: "Friday.", currentHypothesis: "Friday.", isSpeechActive: false, transcriptionsInFlight: 0
        ), "speech is over")
    }

    func testWordsStillBeingSaidStayOnTheLiveLine() {
        XCTAssertFalse(STTService.shouldClearStaleLiveText(
            liveText: "and then we", currentHypothesis: "and then we", isSpeechActive: true, transcriptionsInFlight: 0
        ))
    }

    func testALiveLineWaitingForItsFinalStays() {
        XCTAssertFalse(STTService.shouldClearStaleLiveText(
            liveText: "Friday.", currentHypothesis: "", isSpeechActive: false, transcriptionsInFlight: 1
        ))
    }

    func testAnEmptyLiveLineNeedsNoClearing() {
        XCTAssertFalse(STTService.shouldClearStaleLiveText(
            liveText: " ", currentHypothesis: "", isSpeechActive: false, transcriptionsInFlight: 0
        ))
    }

    // MARK: - Rejected finals and stock phrases

    private func tone(_ rms: Float, seconds: Double, hz: Float = 220) -> [Float] {
        let count = Int(seconds * AppConfig.audioSampleRate)
        let amplitude = rms * Float(2).squareRoot()
        return (0..<count).map { sin(Float($0) * hz * 2 * Float.pi / Float(AppConfig.audioSampleRate)) * amplitude }
    }

    /// Regression (live test, 2026-10-29): "Friday." over room noise was shown
    /// live and then dropped, because Whisper rejected the one-word final.
    func testAWordOverNoiseKeepsItsLiveCaption() {
        let samples = tone(0.04, seconds: 1.8) + tone(0.5, seconds: 0.6) + tone(0.04, seconds: 0.9)
        XCTAssertTrue(STTService.rejectedFinalMayKeepHypothesis(hypothesis: "Friday.", samples: samples))
    }

    /// Regression (live test, 2026-10-29): in a quiet room a short segment is
    /// mostly voice, so measuring against its median dropped a real four-word
    /// reply. Only the pre-roll and the detector's hangover are quiet.
    func testAShortReplyInAQuietRoomKeepsItsLiveCaption() {
        var voice: [Float] = []
        for syllable in 0..<6 { voice += tone(syllable.isMultiple(of: 2) ? 0.06 : 0.035, seconds: 0.15) }
        let samples = tone(0.002, seconds: 0.3) + voice + tone(0.003, seconds: 0.2)
        XCTAssertTrue(STTService.rejectedFinalMayKeepHypothesis(hypothesis: "can you hear me", samples: samples))
    }

    func testAPhantomWordOverFlatNoiseStaysRejected() {
        let samples = tone(0.15, seconds: 3)
        XCTAssertFalse(STTService.rejectedFinalMayKeepHypothesis(hypothesis: "Thank you.", samples: samples))
    }

    /// Fan-like noise: random, low-passed, fluctuating window to window.
    func testAPhantomWordOverFluctuatingNoiseStaysRejected() {
        var seed: UInt32 = 12_345
        var level: Float = 0
        let samples: [Float] = (0..<Int(3 * AppConfig.audioSampleRate)).map { _ in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            level = 0.9 * level + (Float(seed >> 8) / Float(1 << 24) - 0.5) * 0.2
            return level
        }
        XCTAssertFalse(STTService.rejectedFinalMayKeepHypothesis(hypothesis: "Thank you.", samples: samples))
    }

    /// Whisper's rule is low log-prob AND no speech; a clear voice is speech,
    /// whatever the hypothesis's length.
    func testALongRejectedSegmentWithAClearVoiceIsRecovered() {
        let samples = tone(0.04, seconds: 1.8) + tone(0.5, seconds: 2) + tone(0.04, seconds: 0.9)
        XCTAssertTrue(STTService.rejectedFinalMayKeepHypothesis(
            hypothesis: "this is a much longer line of words", samples: samples
        ))
    }

    func testALongPhantomLineOverNoiseStaysRejected() {
        XCTAssertFalse(STTService.rejectedFinalMayKeepHypothesis(
            hypothesis: "the road to the city is now closed", samples: tone(0.15, seconds: 4)
        ))
    }

    /// Regression (replay, 2026-10-29): "Thank you.", "Bye." and "Thanks."
    /// spoken in a quiet room were all filtered as Whisper stock phrases.
    func testASpokenThankYouIsKept() {
        let samples = tone(0.002, seconds: 0.3) + tone(0.05, seconds: 0.5) + tone(0.002, seconds: 0.3)
        XCTAssertTrue(STTService.micStockPhraseIsSpoken(samples: samples, couldBeSpeakerBleed: false))
    }

    func testAThankYouOverNoiseIsStillFiltered() {
        XCTAssertFalse(STTService.micStockPhraseIsSpoken(samples: tone(0.15, seconds: 2), couldBeSpeakerBleed: false))
    }

    /// The tail of the other person's audio through the loudspeakers is a
    /// clear voice too; while their lane is active it stays filtered.
    func testAThankYouDuringSpeakerAudioIsStillFiltered() {
        let samples = tone(0.002, seconds: 0.3) + tone(0.05, seconds: 0.5) + tone(0.002, seconds: 0.3)
        XCTAssertFalse(STTService.micStockPhraseIsSpoken(samples: samples, couldBeSpeakerBleed: true))
    }

    func testNoHypothesisNothingToKeep() {
        let samples = tone(0.04, seconds: 1.8) + tone(0.5, seconds: 0.6)
        XCTAssertFalse(STTService.rejectedFinalMayKeepHypothesis(hypothesis: "", samples: samples))
        XCTAssertFalse(STTService.rejectedFinalMayKeepHypothesis(hypothesis: nil, samples: samples))
    }

    func testTooLittleAudioToJudge() {
        XCTAssertFalse(STTService.audioHasVoicedPeak(tone(0.5, seconds: 0.3)))
    }
}
