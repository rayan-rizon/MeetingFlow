import XCTest
@testable import MeetingFlow

/// Attribution driven by scripted timelines: no audio, sockets or clock.
final class AttributionArbiterTests: XCTestCase {

    private let t0 = Date(timeIntervalSinceReferenceDate: 10_000)
    private let chunk = AppConfig.audioChunkDuration

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private func capturing() -> AttributionArbiter {
        var arbiter = AttributionArbiter()
        arbiter.isCapturingSpeaker = true
        return arbiter
    }

    /// The speaker talks from `start` for `duration`, one chunk at a time.
    private func speakerTalks(_ arbiter: inout AttributionArbiter, from start: TimeInterval, for duration: TimeInterval) {
        var t = start
        while t < start + duration {
            arbiter.hearSpeakerChunk(rms: 0.05, at: at(t))
            arbiter.hearVoiceDecision(on: .systemAudio, isSpeech: true, at: at(t))
            t += chunk
        }
    }

    // MARK: Speaker activity windows

    func testSpeakerCountsAsPlayingForTwoSecondsAfterTheirLastSound() {
        var arbiter = capturing()
        arbiter.hearSpeakerChunk(rms: 0.05, at: at(0))
        XCTAssertTrue(arbiter.isSpeakerPlaying(at: at(1.9)))
        XCTAssertFalse(arbiter.isSpeakerPlaying(at: at(2.1)))
        XCTAssertTrue(arbiter.isSpeakerRecentlyActive(at: at(0.4)))
        XCTAssertFalse(arbiter.isSpeakerRecentlyActive(at: at(0.5)))
    }

    func testRoomNoiseOnTheSpeakerLaneIsNotSound() {
        var arbiter = capturing()
        XCTAssertFalse(arbiter.hearSpeakerChunk(rms: AppConfig.systemAudioEnergyThreshold, at: at(0)))
        XCTAssertFalse(arbiter.isSpeakerPlaying(at: at(0.1)))
        XCTAssertFalse(arbiter.speakerSounding(at: at(0.1)))
    }

    func testNothingIsPlayingWhileTheSpeakerLaneIsNotCaptured() {
        var arbiter = AttributionArbiter()
        arbiter.hearSpeakerChunk(rms: 0.05, at: at(0))
        XCTAssertFalse(arbiter.isSpeakerPlaying(at: at(0.1)))
        XCTAssertFalse(arbiter.isSpeakerRecentlyActive(at: at(0.1)))
        // Raw sound questions do not depend on capture state.
        XCTAssertTrue(arbiter.speakerSounding(at: at(0.1)))
        XCTAssertTrue(arbiter.speakerSoundedAfter(at(-1)))
        XCTAssertFalse(arbiter.speakerSoundedAfter(at(0)))
    }

    func testSpeechFlowLastsTenSeconds() {
        var arbiter = capturing()
        speakerTalks(&arbiter, from: 0, for: 1)
        XCTAssertTrue(arbiter.isSpeakerFlowing(at: at(10)))
        XCTAssertFalse(arbiter.isSpeakerFlowing(at: at(11)))
    }

    // MARK: Echo heard during the speaker's speech

    func testMicSpeechOverTheSpeakerForTwoChunksIsPossibleEcho() {
        var arbiter = capturing()
        arbiter.hearVoiceDecision(on: .systemAudio, isSpeech: true, at: at(0))
        XCTAssertFalse(arbiter.hearVoiceDecision(on: .microphone, isSpeech: true, at: at(0.1)))
        arbiter.hearVoiceDecision(on: .systemAudio, isSpeech: true, at: at(0.3))
        XCTAssertTrue(arbiter.hearVoiceDecision(on: .microphone, isSpeech: true, at: at(0.4)))
        XCTAssertEqual(arbiter.micSpeakerOverlapAt, at(0.4))
        // Reported once per run.
        arbiter.hearVoiceDecision(on: .systemAudio, isSpeech: true, at: at(0.6))
        XCTAssertFalse(arbiter.hearVoiceDecision(on: .microphone, isSpeech: true, at: at(0.7)))
    }

    func testAnAnswerStartedAfterTheQuestionIsNotEcho() {
        var arbiter = capturing()
        speakerTalks(&arbiter, from: 0, for: 3)
        // One chunk of overlap at most, then the speaker is quiet.
        arbiter.hearVoiceDecision(on: .microphone, isSpeech: true, at: at(3.0))
        for t in stride(from: 3.6, to: 6, by: chunk) {
            arbiter.hearVoiceDecision(on: .microphone, isSpeech: true, at: at(t))
        }
        XCTAssertNil(arbiter.micSpeakerOverlapAt)
        XCTAssertFalse(arbiter.micTurnCouldBeBleed(startedAt: at(3.0), startedDuringSpeakerSound: false, at: at(6)))
    }

    func testEchoInsideTheTurnMakesItPossibleBleedUntilTheSpeakersWordsArrive() {
        var arbiter = capturing()
        speakerTalks(&arbiter, from: 0, for: 2)
        for t in stride(from: 0.1, to: 2, by: chunk) {
            arbiter.hearVoiceDecision(on: .microphone, isSpeech: true, at: at(t))
        }
        let turnStart = at(0.1)
        XCTAssertTrue(arbiter.micTurnCouldBeBleed(startedAt: turnStart, startedDuringSpeakerSound: false, at: at(5)))
        XCTAssertTrue(arbiter.echoAwaitsSpeakerText(turnStartedAt: turnStart))
        arbiter.hearSpeakerText(at: at(2.5))
        XCTAssertFalse(arbiter.echoAwaitsSpeakerText(turnStartedAt: turnStart))
        // A turn that began after the echo is not affected by it.
        XCTAssertFalse(arbiter.micTurnCouldBeBleed(startedAt: at(4), startedDuringSpeakerSound: false, at: at(5)))
    }

    // MARK: Bursts

    func testBurstsRestartAfterAPauseAndOverlapIsJudgedAgainstTheMic() {
        var arbiter = capturing()
        speakerTalks(&arbiter, from: 0, for: 1)
        XCTAssertEqual(arbiter.speakerBurstStartedAt, at(0))
        speakerTalks(&arbiter, from: 3, for: 1)
        XCTAssertEqual(arbiter.speakerBurstStartedAt, at(3))
        // The user spoke before the second burst: no overlap.
        arbiter.hearVoiceDecision(on: .microphone, isSpeech: true, at: at(2))
        XCTAssertFalse(arbiter.speakerBurstOverlapsMicSpeech(at: at(5)))
        arbiter.hearVoiceDecision(on: .microphone, isSpeech: true, at: at(3.5))
        XCTAssertTrue(arbiter.speakerBurstOverlapsMicSpeech(at: at(5)))
    }

    func testStreamedTurnOnsetUsesTheLocalBurstAfterTheLastCommit() {
        var arbiter = capturing()
        speakerTalks(&arbiter, from: 0, for: 2)
        // The provider's StartOfTurn arrived 9s late.
        XCTAssertEqual(arbiter.streamedTurnOnset(for: .systemAudio, lastCommitAt: nil, at: at(9)), at(0))
        XCTAssertEqual(arbiter.streamedTurnOnset(for: .systemAudio, lastCommitAt: at(1), at: at(9)), at(1))
        XCTAssertEqual(arbiter.streamedTurnOnset(for: .microphone, lastCommitAt: nil, at: at(9)), at(9))
    }

    // MARK: Duplicates across lanes

    func testMicCopyOfTheSpeakersLineIsADuplicateOnlyIfItCouldBeBleed() {
        var arbiter = capturing()
        _ = arbiter.recordSpeakerFinal("Can you walk me through the design?", capturedAt: at(3), at: at(3.2))
        var other = arbiter
        XCTAssertEqual(arbiter.recordMicFinal("Can you walk me through the design", capturedAt: at(3.5), couldBeBleed: true),
                       .repeatsSpeakerFinal)
        XCTAssertEqual(other.recordMicFinal("Can you walk me through the design", capturedAt: at(3.5), couldBeBleed: false),
                       .kept)
        XCTAssertEqual(other.lastMicFinal?.text, "Can you walk me through the design")
    }

    func testMicLineHeardWholeMatchesTheSpeakersSentencesTogether() {
        var arbiter = capturing()
        _ = arbiter.recordSpeakerFinal("What's your name?", capturedAt: at(1), at: at(1))
        _ = arbiter.recordSpeakerFinal("And where are you from?", capturedAt: at(3), at: at(3))
        XCTAssertEqual(arbiter.recordMicFinal("What's your name? And where are you from?", capturedAt: at(3.2), couldBeBleed: true),
                       .spansSpeakerFinals)
    }

    func testSpeakerFinalArrivingLateRollsBackTheMicCopy() {
        var arbiter = capturing()
        XCTAssertEqual(arbiter.recordMicFinal("Tell me about your last project", capturedAt: at(2), couldBeBleed: true), .kept)
        XCTAssertEqual(arbiter.recordSpeakerFinal("Tell me about your last project.", capturedAt: at(2.4), at: at(6)),
                       "Tell me about your last project")
        XCTAssertNil(arbiter.lastMicFinal)
        XCTAssertEqual(arbiter.lastSpeakerTextAt, at(6))
    }

    func testTheUsersOwnReplyIsNeverRolledBack() {
        var arbiter = capturing()
        XCTAssertEqual(arbiter.recordMicFinal("Yes, I can hear you.", capturedAt: at(3), couldBeBleed: false), .kept)
        XCTAssertNil(arbiter.recordSpeakerFinal("Can you hear me okay?", capturedAt: at(2), at: at(4)))
        XCTAssertEqual(arbiter.lastMicFinal?.text, "Yes, I can hear you.")
    }

    func testDuplicatesAreOnlyLookedForWithinEightSeconds() {
        var arbiter = capturing()
        _ = arbiter.recordSpeakerFinal("Can you walk me through the design?", capturedAt: at(0), at: at(0))
        XCTAssertEqual(arbiter.recordMicFinal("Can you walk me through the design", capturedAt: at(9), couldBeBleed: true), .kept)
    }

    func testSpeakerTextsKeepTheLastSixFinalsOfTheLastEightSeconds() {
        var arbiter = capturing()
        for i in 0..<8 {
            _ = arbiter.recordSpeakerFinal("line \(i)", capturedAt: at(Double(i) * 0.5), at: at(Double(i) * 0.5))
        }
        let texts = arbiter.speakerTexts(livePartial: "still talking", openTurn: " ", at: at(4))
        XCTAssertEqual(texts.first, "still talking")
        XCTAssertEqual(texts.filter { $0.hasPrefix("line") }, ["line 7", "line 2", "line 3", "line 4", "line 5", "line 6", "line 7"])
        XCTAssertEqual(arbiter.speakerTexts(livePartial: "", openTurn: "", at: at(20)), ["line 7"])
        XCTAssertEqual(arbiter.provenSpeakerTexts(openTurn: "open turn"), ["open turn", "line 7"])
    }

    // MARK: Replies that reuse the speaker's words

    private let proposal = "I think we should delay the launch by a week."

    func testAnAgreeingReplyIsNotTheSpeakersLineAgain() {
        // Live replay S4, 2026-10-30: deleted as a duplicate when the echo
        // before it was transcribed as silence.
        var arbiter = capturing()
        _ = arbiter.recordSpeakerFinal(proposal, capturedAt: at(3), at: at(3))
        XCTAssertEqual(arbiter.recordMicFinal("I think we should delay the launch too.", capturedAt: at(7), couldBeBleed: true), .kept)
        XCTAssertEqual(arbiter.recordMicFinal("I don't think we should delay the launch by a week.", capturedAt: at(7), couldBeBleed: true), .kept)
        // The echo, even misheard, still is.
        XCTAssertEqual(arbiter.recordMicFinal("I said we should delay the launch by a week.", capturedAt: at(3.4), couldBeBleed: true),
                       .repeatsSpeakerFinal)
    }

    func testTheSpeakersLateLineDoesNotRollBackAnAgreement() {
        var arbiter = capturing()
        XCTAssertEqual(arbiter.recordMicFinal("I think we should delay the launch too.", capturedAt: at(5), couldBeBleed: true), .kept)
        XCTAssertNil(arbiter.recordSpeakerFinal(proposal, capturedAt: at(3), at: at(6)))
        XCTAssertNotNil(arbiter.lastMicFinal)
    }

    func testEveryMicSideMatcherKeepsTheAgreement() {
        let agreement = "I think we should delay the launch too."
        XCTAssertFalse(STTService.candidateTextMatchesSpeakerText(.init(candidateText: agreement, speakerTexts: [proposal])))
        XCTAssertTrue(STTService.candidateTextMatchesSpeakerText(.init(candidateText: proposal, speakerTexts: [proposal])))
        // Echo then the user's agreement on one mic line: only the echo goes.
        XCTAssertEqual(STTService.textWithoutSpeakerBleed("\(proposal) \(agreement)", speakerTexts: [proposal]), agreement)
        XCTAssertFalse(STTService.isWhollySpeakerBleed("\(proposal) \(agreement)", speakerTexts: [proposal]))
    }

    // MARK: Resets

    func testANewMeetingForgetsTheTimelineButAStopForgetsEverything() {
        var arbiter = capturing()
        speakerTalks(&arbiter, from: 0, for: 1)
        arbiter.hearVoiceDecision(on: .microphone, isSpeech: true, at: at(0.5))
        _ = arbiter.recordSpeakerFinal("Hello there", capturedAt: at(1), at: at(1))

        arbiter.beginMeeting()
        XCTAssertNil(arbiter.speakerBurstStartedAt)
        XCTAssertNil(arbiter.lastMicSpeechAt)
        XCTAssertNil(arbiter.lastSpeakerTextAt)
        XCTAssertNotNil(arbiter.lastSpeakerFinal)

        arbiter.reset()
        XCTAssertNil(arbiter.lastSpeakerFinal)
        XCTAssertNil(arbiter.lastSpeakerSoundAt)
        XCTAssertTrue(arbiter.recentSpeakerFinals.isEmpty)
        XCTAssertTrue(arbiter.isCapturingSpeaker, "capture state belongs to the audio service")
    }

    func testSpeakerCaptureStoppingForgetsTheSpeakerOnly() {
        var arbiter = capturing()
        speakerTalks(&arbiter, from: 0, for: 1)
        _ = arbiter.recordMicFinal("my own words here", capturedAt: at(1), couldBeBleed: false)
        arbiter.forgetSpeaker()
        XCTAssertNil(arbiter.lastSpeakerSoundAt)
        XCTAssertNil(arbiter.lastSpeakerSpeechAt)
        XCTAssertNil(arbiter.lastMicFinal)
        XCTAssertNotNil(arbiter.speakerBurstStartedAt)
    }
}
