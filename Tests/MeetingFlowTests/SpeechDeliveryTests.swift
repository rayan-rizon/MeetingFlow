import XCTest
@testable import MeetingFlow

final class SpeechDeliveryTests: XCTestCase {
    @MainActor
    private func withService(_ check: (STTService) -> Void) {
        let service = STTService.shared
        service.resetVoiceAnalysis()
        service.micPipeline.isSpeechDetected = true
        defer {
            service.resetVoiceAnalysis()
            service.micPipeline.isSpeechDetected = false
            service.micPipeline.speechStartTime = nil
            service.micPipeline.resetPartialPeak()
            service.partialTranscript = ""
            service.speakerPartialTranscript = ""
            service.micTurn.reset()
            service.systemTurn.reset()
        }
        check(service)
    }

    @MainActor
    func testThreeOpeningWordsDoNotWarn() {
        withService { service in
            service.micPipeline.speechStartTime = Date().addingTimeInterval(-1.05)
            service.calculateWPM(text: "hello there friend")
            XCTAssertEqual(service.voiceDeliveryState, .good)
        }
    }

    @MainActor
    func testContractionsDoNotInflateThePace() {
        withService { service in
            service.micPipeline.speechStartTime = Date().addingTimeInterval(-4.1)
            service.calculateWPM(text: "I'm we're I've don't can't won't isn't wasn't")
            XCTAssertEqual(service.voiceDeliveryState, .good)
        }
    }

    @MainActor
    func testLateTranscriptWhileSilentDoesNotWarn() {
        withService { service in
            service.micPipeline.speechStartTime = Date().addingTimeInterval(-4.1)
            service.micPipeline.isSpeechDetected = false
            service.calculateWPM(text: Array(repeating: "delivery", count: 25).joined(separator: " "))
            XCTAssertEqual(service.voiceDeliveryState, .good)
        }
    }

    @MainActor
    func testSustainedFastSpeechWarnsAndResetClearsIt() {
        withService { service in
            let start = Date()
            service.micPipeline.speechStartTime = start
            service.calculateWPM(text: words(16), now: start.addingTimeInterval(4))
            XCTAssertEqual(service.voiceDeliveryState, .good, "One fast draft is insufficient")
            service.calculateWPM(text: words(20), now: start.addingTimeInterval(5))
            XCTAssertEqual(service.voiceDeliveryState, .tooFast)
            XCTAssertEqual(service.lastWPM, 240, accuracy: 0.001)

            service.resetVoiceAnalysis()
            XCTAssertEqual(service.voiceDeliveryState, .good)
            XCTAssertEqual(service.lastWPM, 0)
            XCTAssertTrue(service.pitchHistory.isEmpty)
            service.micPipeline.speechStartTime = start.addingTimeInterval(10)
            service.calculateWPM(text: "I'm ready", now: start.addingTimeInterval(11.05))
            XCTAssertEqual(service.voiceDeliveryState, .good)
        }
    }

    @MainActor
    func testAudioTickExpiresStalledPaceWithoutPitchEvents() {
        withService { service in
            let start = Date()
            service.micPipeline.speechStartTime = start
            service.calculateWPM(text: words(16), now: start.addingTimeInterval(4))
            service.calculateWPM(text: words(20), now: start.addingTimeInterval(5))
            XCTAssertEqual(service.voiceDeliveryState, .tooFast)
            service.refreshVoiceDeliveryState(now: start.addingTimeInterval(7.01))
            XCTAssertEqual(service.voiceDeliveryState, .good)
            XCTAssertEqual(service.lastWPM, 0)
        }
    }

    @MainActor
    func testPitchCannotReapplyWarningDuringSilence() {
        withService { service in
            let start = Date()
            service.micPipeline.speechStartTime = start
            service.calculateWPM(text: words(16), now: start.addingTimeInterval(4))
            service.calculateWPM(text: words(20), now: start.addingTimeInterval(5))
            XCTAssertEqual(service.voiceDeliveryState, .tooFast)
            service.micPipeline.isSpeechDetected = false
            service.handlePitchUpdate(0.2)
            XCTAssertEqual(service.voiceDeliveryState, .good)
            XCTAssertEqual(service.lastWPM, 0)
        }
    }

    @MainActor
    func testBoundedDraftUsesItsAudioDurationAfterLongSegment() {
        withService { service in
            let start = Date()
            service.micPipeline.speechStartTime = start
            service.applyStreamingPartial(fullPartial: words(32), processedText: words(32), source: .microphone,
                                          audioDuration: 8, now: start.addingTimeInterval(40))
            service.applyStreamingPartial(fullPartial: words(33), processedText: words(33), source: .microphone,
                                          audioDuration: 8, now: start.addingTimeInterval(41))
            XCTAssertEqual(service.voiceDeliveryState, .tooFast)
            XCTAssertEqual(service.lastWPM, 247.5, accuracy: 0.001)
        }
    }

    @MainActor
    func testProviderDraftsPauseResumeAndEmptyTurnEnd() {
        withService { service in
            let start = Date()
            service.micPipeline.speechStartTime = nil // Provider path bypasses batch segmentation.
            service.beginStreamingVoiceDelivery(now: start)
            service.handleStreamingEvent(.turnStarted, source: .microphone, now: start.addingTimeInterval(0.7))
            XCTAssertEqual(service.streamingPaceStartedAt, start, "Keep local onset before provider acknowledgement")
            service.handleStreamingEvent(.draft("hello there friend"), source: .microphone, now: start.addingTimeInterval(1.05))
            XCTAssertEqual(service.voiceDeliveryState, .good)
            service.handleStreamingEvent(.draft(words(16)), source: .microphone, now: start.addingTimeInterval(4))
            service.handleStreamingEvent(.draft(words(20)), source: .microphone, now: start.addingTimeInterval(5))
            XCTAssertEqual(service.voiceDeliveryState, .tooFast)

            service.suspendVoiceAnalysis()
            XCTAssertEqual(service.voiceDeliveryState, .good)
            service.beginStreamingVoiceDelivery(now: start.addingTimeInterval(10))
            service.handleStreamingEvent(.draft(words(23)), source: .microphone, now: start.addingTimeInterval(11.05))
            XCTAssertEqual(service.voiceDeliveryState, .good, "Earlier provider words are not new speech")

            service.handleStreamingEvent(.turnEnded(text: "", confidence: 1), source: .microphone)
            XCTAssertNil(service.streamingPaceStartedAt, "Even an unusable final must clear the pace clock")
            XCTAssertEqual(service.voiceDeliveryState, .good)
        }
    }

    @MainActor
    func testSystemDraftCannotSetCandidatePace() {
        withService { service in
            let text = words(30)
            service.applyStreamingPartial(fullPartial: text, processedText: text, source: .systemAudio)
            XCTAssertEqual(service.voiceDeliveryState, .good)
            XCTAssertEqual(service.lastWPM, 0)
        }
    }

    @MainActor
    func testStartPauseResumeAndStopClearPreviousFeedback() {
        let service = STTService.shared
        // Stay in one synchronous main-actor turn. Engine preparation tasks are
        // cancelled by pause/stop before they can open a transcription lane.
        func seedOldWarning() {
            service.voiceDeliveryState = .tooFast
            service.lastWPM = 240
            service.pitchHistory = [0.2]
            service.streamingPaceStartedAt = Date().addingTimeInterval(-10)
        }
        func assertCleared() {
            XCTAssertEqual(service.voiceDeliveryState, .good)
            XCTAssertEqual(service.lastWPM, 0)
            XCTAssertTrue(service.pitchHistory.isEmpty)
            XCTAssertNil(service.streamingPaceStartedAt)
        }
        seedOldWarning()
        service.startListening()
        assertCleared()
        seedOldWarning()
        service.pauseListening()
        assertCleared()
        seedOldWarning()
        service.resumeListening()
        assertCleared()
        seedOldWarning()
        service.stopListening()
        assertCleared()
    }

    /// Regression (live test, 2026-10-28): steady noise on a hot mic held the
    /// detector in "speech", and its flat pitch showed "Vary tone" before the
    /// candidate had said anything.
    @MainActor
    func testFlatNoiseWithoutWordsNeverShowsToneFeedback() {
        withService { service in
            for _ in 0..<20 { service.handlePitchUpdate(0.2) }
            XCTAssertEqual(service.voiceDeliveryState, .good)
            XCTAssertTrue(service.pitchHistory.isEmpty)
        }
    }

    @MainActor
    func testToneFeedbackFollowsTheCandidatesWords() {
        withService { service in
            let now = Date()
            service.micPipeline.speechStartTime = now
            service.calculateWPM(text: "so the main thing", now: now)
            for _ in 0..<12 { service.handlePitchUpdate(0.2) }
            XCTAssertEqual(service.voiceDeliveryState, .monotone, "a flat voice while talking is real feedback")

            let later = now.addingTimeInterval(AppConfig.deliveryFeedbackWordsWindowSeconds + 0.5)
            service.refreshVoiceDeliveryState(now: later)
            XCTAssertEqual(service.voiceDeliveryState, .good, "no new words: the person has stopped")
        }
    }

    @MainActor
    func testRepeatedHypothesisIsNotNewWordsForToneFeedback() {
        withService { service in
            let now = Date()
            service.micPipeline.speechStartTime = now
            service.calculateWPM(text: "thank you", now: now)
            let later = now.addingTimeInterval(AppConfig.deliveryFeedbackWordsWindowSeconds + 0.5)
            service.calculateWPM(text: "thank you", now: later)
            XCTAssertFalse(service.isCandidateVoiceAnalyzable(now: later))
        }
    }

    @MainActor
    func testSpeechHeldOpenByNoiseStopsToneFeedback() {
        withService { service in
            let now = Date()
            service.micPipeline.speechStartTime = now
            service.calculateWPM(text: "that is my answer", now: now)
            XCTAssertTrue(service.isCandidateVoiceAnalyzable(now: now))
            service.micPipeline.recordWordEvidence(text: "", audioAt: now)
            service.micPipeline.recordWordEvidence(
                text: "", audioAt: now.addingTimeInterval(AppConfig.noNewWordsSpeechEndSeconds)
            )
            XCTAssertFalse(service.isCandidateVoiceAnalyzable(now: now))
            service.micPipeline.beginSegment()
        }
    }

    private func words(_ count: Int) -> String {
        (0..<count).map { "word\($0)" }.joined(separator: " ")
    }
}

final class SpeechPaceTrackerTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    private func words(_ count: Int) -> String {
        (0..<count).map { "word\($0)" }.joined(separator: " ")
    }

    private func feed(_ tracker: inout SpeechPaceTracker, words count: Int, seconds: Double) -> SpeechPaceTracker.Snapshot {
        tracker.recordCumulative(text: words(count), seconds: seconds, now: start.addingTimeInterval(seconds))
    }

    func testWordCountingPreservesContractionsAndHyphens() {
        XCTAssertEqual(SpeechPaceTracker.wordCount("I'm ready"), 2)
        XCTAssertEqual(SpeechPaceTracker.wordCount("We’re building a well-tested product."), 5)
        XCTAssertEqual(SpeechPaceTracker.wordCount("… — !!!\n\t"), 0)
        XCTAssertEqual(SpeechPaceTracker.wordCount("one\ntwo\tthree"), 3)
    }

    func testMinimumWordsAndDurationAreBothRequired() {
        var tracker = SpeechPaceTracker()
        XCTAssertEqual(feed(&tracker, words: 3, seconds: 1.05).wordsPerMinute, 0)
        XCTAssertEqual(feed(&tracker, words: 12, seconds: 3.9).wordsPerMinute, 0)
        tracker.reset()
        XCTAssertEqual(feed(&tracker, words: 11, seconds: 4).wordsPerMinute, 0)
        XCTAssertEqual(feed(&tracker, words: 12, seconds: 4.5).wordsPerMinute, 160, accuracy: 0.001)
    }

    func testNormalSpeechNeverWarnsAcrossLongTurn() {
        var tracker = SpeechPaceTracker()
        for second in 1...60 {
            XCTAssertFalse(feed(&tracker, words: Int(Double(second) * 2.5), seconds: Double(second)).isTooFast)
        }
    }

    func testRecentFastSpeechIsNotDilutedByEarlierSlowSpeech() {
        var tracker = SpeechPaceTracker()
        for second in 1...20 { _ = feed(&tracker, words: second * 2, seconds: Double(second)) }
        var last = SpeechPaceTracker.Snapshot()
        for second in 21...30 {
            last = feed(&tracker, words: 40 + (second - 20) * 4, seconds: Double(second))
        }
        XCTAssertTrue(last.isTooFast)
        XCTAssertEqual(last.wordsPerMinute, 240, accuracy: 0.001)
    }

    func testEarlierFastSpeechFallsOutOfRollingWindow() {
        var tracker = SpeechPaceTracker()
        for second in 1...10 { _ = feed(&tracker, words: second * 4, seconds: Double(second)) }
        XCTAssertTrue(tracker.current(now: start.addingTimeInterval(10)).isTooFast)
        var last = SpeechPaceTracker.Snapshot()
        for second in 11...20 {
            last = feed(&tracker, words: 40 + (second - 10) * 2, seconds: Double(second))
        }
        XCTAssertFalse(last.isTooFast)
        XCTAssertEqual(last.wordsPerMinute, 120, accuracy: 0.001)
    }

    func testRepeatedHypothesisCannotConfirmFastSpeech() {
        var tracker = SpeechPaceTracker()
        _ = feed(&tracker, words: 30, seconds: 4)
        XCTAssertFalse(feed(&tracker, words: 30, seconds: 5).isTooFast)
        XCTAssertFalse(feed(&tracker, words: 30, seconds: 6).isTooFast)
    }

    func testStaleFeedbackRequiresNewConfirmation() {
        var tracker = SpeechPaceTracker()
        _ = feed(&tracker, words: 16, seconds: 4)
        XCTAssertTrue(feed(&tracker, words: 20, seconds: 5).isTooFast)
        XCTAssertEqual(tracker.current(now: start.addingTimeInterval(7.01)), .init())
        XCTAssertFalse(feed(&tracker, words: 32, seconds: 8).isTooFast)
        XCTAssertTrue(feed(&tracker, words: 36, seconds: 9).isTooFast)
    }

    func testResumeDoesNotRecountEarlierWordsInProviderTurn() {
        var tracker = SpeechPaceTracker()
        _ = feed(&tracker, words: 16, seconds: 4)
        XCTAssertTrue(feed(&tracker, words: 20, seconds: 5).isTooFast)
        tracker.clearFeedback()
        tracker.resume(at: 10)
        XCTAssertEqual(feed(&tracker, words: 23, seconds: 11.05), .init())
        XCTAssertEqual(feed(&tracker, words: 28, seconds: 14), .init())
        XCTAssertFalse(feed(&tracker, words: 32, seconds: 15).isTooFast)
    }

    func testThresholdRecoveryDoesNotReuseOldConfirmation() {
        var tracker = SpeechPaceTracker()
        _ = tracker.recordWindow(text: words(24), seconds: 8, now: start)
        XCTAssertTrue(tracker.recordWindow(text: words(25), seconds: 8, now: start.addingTimeInterval(1)).isTooFast)
        // 157.5 WPM keeps a previously confirmed warning stable.
        XCTAssertTrue(tracker.recordWindow(text: words(21), seconds: 8, now: start.addingTimeInterval(2)).isTooFast)
        XCTAssertFalse(tracker.recordWindow(text: words(20), seconds: 8, now: start.addingTimeInterval(3)).isTooFast)
        XCTAssertFalse(tracker.recordWindow(text: words(24), seconds: 8, now: start.addingTimeInterval(4)).isTooFast)
        XCTAssertTrue(tracker.recordWindow(text: words(25), seconds: 8, now: start.addingTimeInterval(5)).isTooFast)
    }

    func testInvalidDurationAndEmptyTextClearFeedback() {
        var tracker = SpeechPaceTracker()
        _ = feed(&tracker, words: 16, seconds: 4)
        XCTAssertTrue(feed(&tracker, words: 20, seconds: 5).isTooFast)
        XCTAssertEqual(tracker.recordWindow(text: words(30), seconds: .nan, now: start.addingTimeInterval(6)), .init())
        XCTAssertEqual(tracker.recordWindow(text: " ", seconds: 8, now: start.addingTimeInterval(7)), .init())
    }
}
