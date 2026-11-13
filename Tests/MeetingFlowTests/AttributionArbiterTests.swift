import XCTest
@testable import MeetingFlow

/// Attribution driven by scripted timelines: no audio, sockets or clock.
final class AttributionArbiterTests: XCTestCase {
    func testCompletedSpeakerBurstDoesNotOverlapALaterCandidateReply() {
        var arbiter = AttributionArbiter()
        let start = Date(timeIntervalSince1970: 1000)
        arbiter.hearVoiceDecision(on: .systemAudio, isSpeech: true, at: start)
        arbiter.hearVoiceDecision(on: .microphone, isSpeech: true, at: start.addingTimeInterval(3))
        XCTAssertFalse(arbiter.speakerBurstOverlapsMicSpeech(at: start.addingTimeInterval(3.3)))
    }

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
        speakerTalks(&arbiter, from: 0, for: 0.1)
        XCTAssertFalse(arbiter.hearVoiceDecision(on: .microphone, isSpeech: true, at: at(0.1)))
        speakerTalks(&arbiter, from: 0.3, for: 0.1)
        XCTAssertTrue(arbiter.hearVoiceDecision(on: .microphone, isSpeech: true, at: at(0.4)))
        XCTAssertEqual(arbiter.micSpeakerOverlapAt, at(0.4))
        // Reported once per run.
        speakerTalks(&arbiter, from: 0.6, for: 0.1)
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

    /// The speaker's voice detector keeps saying "speech" for over a second
    /// after their audio stops. Mic speech in that hangover ran over silence,
    /// so it must not re-open a wait the speaker's final has already answered:
    /// "I would start with the slow query log." waited 5s for the speaker's
    /// next question (soniox replay, 2026-11-13).
    func testVoiceDetectorHangoverAfterTheSpeakersSoundIsNotOverlap() {
        var arbiter = capturing()
        speakerTalks(&arbiter, from: 0, for: 2)
        for t in stride(from: 0.1, to: 3.4, by: chunk) {
            if t >= 2 { arbiter.hearVoiceDecision(on: .systemAudio, isSpeech: true, at: at(t)) }
            arbiter.hearVoiceDecision(on: .microphone, isSpeech: true, at: at(t + 0.05))
        }
        _ = arbiter.recordSpeakerFinal("What would you check first?", capturedAt: at(1.8), at: at(2.9))
        XCTAssertLessThan(try XCTUnwrap(arbiter.micSpeakerOverlapAt), at(2.9))
        XCTAssertFalse(arbiter.echoAwaitsSpeakerText(turnStartedAt: at(0.1)))
    }

    /// Once the speaker's lane has delivered a final after their last sound, it
    /// has transcribed everything it heard: waiting longer cannot change who
    /// said the mic's words.
    func testASpeakerFinalAfterTheirLastSoundEndsTheWaitForTheirWords() {
        var arbiter = capturing()
        speakerTalks(&arbiter, from: 0, for: 2)
        for t in stride(from: 0.1, to: 2.0, by: chunk) {
            arbiter.hearVoiceDecision(on: .microphone, isSpeech: true, at: at(t))
        }
        // The mic's last chunk still runs over the speaker's last sound.
        arbiter.hearVoiceDecision(on: .microphone, isSpeech: true, at: at(2.1))
        _ = arbiter.recordSpeakerFinal("What would you check first?", capturedAt: at(1.8), at: at(2.0))
        XCTAssertGreaterThan(try XCTUnwrap(arbiter.micSpeakerOverlapAt), at(2.0))
        XCTAssertFalse(arbiter.echoAwaitsSpeakerText(turnStartedAt: at(0.1)))
        // The speaker talking on after that final is audio their lane has not
        // transcribed yet: the wait is back.
        arbiter.hearSpeakerChunk(rms: 0.05, at: at(2.4))
        XCTAssertTrue(arbiter.echoAwaitsSpeakerText(turnStartedAt: at(0.1)))
    }

    /// Ending the wait early must not let the speaker's own words, heard by the
    /// mic, stay under "You": they match the final that ended the wait.
    func testEchoOfTheSpeakersFinalWordsIsStillTheirsAfterTheWaitEnds() {
        var arbiter = capturing()
        speakerTalks(&arbiter, from: 0, for: 2)
        for t in stride(from: 0.1, to: 2, by: chunk) {
            arbiter.hearVoiceDecision(on: .microphone, isSpeech: true, at: at(t))
        }
        _ = arbiter.recordSpeakerFinal("Can you walk me through the design?", capturedAt: at(1.8), at: at(2.5))
        XCTAssertFalse(arbiter.echoAwaitsSpeakerText(turnStartedAt: at(0.1)))
        XCTAssertTrue(arbiter.micTurnCouldBeBleed(startedAt: at(0.1), startedDuringSpeakerSound: true, at: at(3)))

        let echo = "Can you walk me through the design"
        let speakerTexts = arbiter.speakerTexts(livePartial: "", openTurn: "", at: at(3))
        XCTAssertTrue(STTService.candidateTextMatchesSpeakerText(.init(candidateText: echo, speakerTexts: speakerTexts)))
        let context = STTService.CandidateAttributionDeferralContext(
            systemAudioEnabled: true, hasSpeakerOverride: false, micClearlyDominant: false,
            systemSpeechActive: false, systemFinalPending: false, systemTranscribing: false,
            recentSystemActivity: false, elapsed: 0, startedDuringSystemAudioActivity: true,
            textDistinctFromSpeaker: false, hasCurrentSpeakerText: false, echoAwaitsSpeakerText: false)
        XCTAssertTrue(STTService.shouldResolveCandidateAsInterviewerAfterDeferral(context))
        XCTAssertEqual(arbiter.recordMicFinal(echo, capturedAt: at(1.9), couldBeBleed: true), .repeatsSpeakerFinal)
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

    /// A relay that opens 7s late delivers the first question after the reply
    /// to it was spoken. It keeps its own burst, not the newest one.
    func testALaneThatIsBehindStampsItsTurnsInOrder() {
        var arbiter = capturing()
        speakerTalks(&arbiter, from: 0.5, for: 2)
        speakerTalks(&arbiter, from: 6, for: 4)

        let first = arbiter.streamedTurnOnset(for: .systemAudio, lastCommitAt: nil, at: at(8))
        XCTAssertEqual(first.timeIntervalSince(at(0.5)), 0, accuracy: 0.5)
        arbiter.claimSpeakerBursts(through: first)

        let second = arbiter.streamedTurnOnset(for: .systemAudio, lastCommitAt: at(9), at: at(10))
        XCTAssertLessThan(second.timeIntervalSince(first), 10)
        XCTAssertLessThanOrEqual(second, at(10))
    }

    func testABurstNoTurnCameFromIsForgotten() {
        var arbiter = capturing()
        speakerTalks(&arbiter, from: 0, for: 1)
        speakerTalks(&arbiter, from: 30, for: 2)
        let onset = arbiter.streamedTurnOnset(for: .systemAudio, lastCommitAt: nil, at: at(31))
        XCTAssertEqual(onset.timeIntervalSince(at(30)), 0, accuracy: 0.5)
    }

    /// A mic whose voice detector never went quiet stamped the user's reply
    /// with a burst that began when the meeting did: two minutes before the
    /// speaker line it answered.
    func testAStreamedTurnCannotHaveBegunBeforeItsOwnWordsDid() {
        let ended = at(120)
        let earliest = AttributionArbiter.earliestStreamedOnset(endedAt: ended, speechSeconds: 3)
        XCTAssertEqual(earliest, ended.addingTimeInterval(-(3 + AttributionArbiter.streamedOnsetLagAllowance)))
        XCTAssertGreaterThan(earliest, at(0), "a burst from the start of the meeting is not this turn's")
        // The turn the provider reports as long as the burst is left alone.
        XCTAssertLessThan(AttributionArbiter.earliestStreamedOnset(endedAt: ended, speechSeconds: 40), at(80))
    }

    func testRepliesAfterAnEchoStartWhenTheEchoEnded() {
        var arbiter = capturing()
        speakerTalks(&arbiter, from: 10, for: 6)
        // The mic's turn began with the echo, 1s into the speaker's line.
        XCTAssertEqual(
            arbiter.onsetAfterEcho(turnStartedAt: at(11)).timeIntervalSince(at(16)),
            0, accuracy: chunk
        )
        // A turn that began after the speaker went quiet keeps its own start.
        XCTAssertEqual(arbiter.onsetAfterEcho(turnStartedAt: at(20)), at(20))
        // With no speaker sound known there is nothing to move it to.
        XCTAssertEqual(capturing().onsetAfterEcho(turnStartedAt: at(5)), at(5))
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

    func testSpeakerTextsKeepTheFinalsOfTheEightSecondsAroundTheAudio() {
        var arbiter = capturing()
        for i in 0..<14 {
            _ = arbiter.recordSpeakerFinal("line \(i)", capturedAt: at(Double(i) * 0.5), at: at(Double(i) * 0.5))
        }
        let texts = arbiter.speakerTexts(livePartial: "still talking", openTurn: " ", at: at(4))
        XCTAssertEqual(texts.first, "still talking")
        XCTAssertEqual(texts.filter { $0.hasPrefix("line") }, ["line 13"] + (2...13).map { "line \($0)" })
        XCTAssertEqual(arbiter.speakerTexts(livePartial: "", openTurn: "", at: at(20)), ["line 13"])
        XCTAssertEqual(arbiter.provenSpeakerTexts(openTurn: "open turn"), ["open turn", "line 13"])
    }

    /// Whisper can deliver a mic segment 15s after its audio ran. The speaker's
    /// sentence from that moment must still be there to compare it with.
    func testLateMicFinalStillFindsTheSpeakerLineOfItsOwnTime() {
        var arbiter = capturing()
        _ = arbiter.recordSpeakerFinal("Can you hear me okay?", capturedAt: at(2.7), at: at(2.7))
        _ = arbiter.recordSpeakerFinal("I think we should delay the launch by a week.", capturedAt: at(9.4), at: at(9.4))
        _ = arbiter.recordSpeakerFinal("What do you think?", capturedAt: at(11), at: at(11))
        XCTAssertTrue(arbiter.speakerTexts(livePartial: "", openTurn: "", at: at(2.5)).contains("Can you hear me okay?"))
        XCTAssertEqual(
            arbiter.recordMicFinal("Can you hear me okay?", capturedAt: at(2.5), couldBeBleed: true),
            .repeatsSpeakerFinal
        )
    }

    /// The mic's line was split on the speaker's first sentence while their
    /// second was still on its way; the tail is theirs once it lands.
    func testResidualIsRolledBackOnlyByACloseSpeakerFinal() {
        var arbiter = capturing()
        XCTAssertEqual(
            arbiter.recordMicFinal("What do you think?", capturedAt: at(10), couldBeBleed: true, isBleedResidual: true),
            .kept
        )
        XCTAssertNil(arbiter.recordSpeakerFinal("Do you think about it much?", capturedAt: at(10.5), at: at(10.5)))
        XCTAssertEqual(arbiter.recordSpeakerFinal("What do you think?", capturedAt: at(11), at: at(11)), "What do you think?")
    }

    func testMicAudioInTheSpeakersPauseIsNotTheirEcho() {
        var arbiter = capturing()
        for t in stride(from: 0.8, through: 2.3, by: 0.3) { arbiter.hearSpeakerChunk(rms: 0.05, at: at(t)) }
        for t in stride(from: 6.2, through: 10.1, by: 0.3) { arbiter.hearSpeakerChunk(rms: 0.05, at: at(t)) }

        XCTAssertTrue(arbiter.micAudioOverlapsSpeaker(at(0.6)...at(2.4)), "the echo of the first line")
        XCTAssertFalse(arbiter.micAudioOverlapsSpeaker(at(2.0)...at(5.2)), "a reply that clips the last word")
        XCTAssertTrue(arbiter.micAudioOverlapsSpeaker(at(8)...at(8.5)), "a short echo fragment")
        XCTAssertFalse(arbiter.micAudioOverlapsSpeaker(at(11)...at(13.5)), "a reply after they stopped")
    }

    func testForgettingTheSpeakerForgetsTheirSound() {
        var arbiter = capturing()
        arbiter.hearSpeakerChunk(rms: 0.05, at: at(1))
        arbiter.forgetSpeaker()
        XCTAssertFalse(arbiter.micAudioOverlapsSpeaker(at(0)...at(2)))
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

    // MARK: Own voice versus echo

    /// The speaker talks for `duration` and the mic hears only their echo at
    /// `echo` of their energy, speech to the voice detector all the while.
    private func echoOnly(_ arbiter: inout AttributionArbiter, from start: TimeInterval, for duration: TimeInterval, speaker: Float = 0.1, echo: Float = 0.02) {
        var t = start
        while t < start + duration {
            arbiter.hearSpeakerChunk(rms: speaker, at: at(t))
            arbiter.hearVoiceDecision(on: .systemAudio, isSpeech: true, at: at(t))
            arbiter.hearMicChunk(rms: echo, isSpeech: true, at: at(t + 0.05))
            arbiter.hearVoiceDecision(on: .microphone, isSpeech: true, at: at(t + 0.05))
            t += chunk
        }
    }

    func testAMicThatOnlyHeardTheSpeakersEchoHadNoVoiceOfItsOwn() {
        var arbiter = capturing()
        echoOnly(&arbiter, from: 0, for: 9)
        XCTAssertFalse(arbiter.micHadOwnVoice(since: at(0)))
    }

    func testSpeechOnTheMicAfterTheSpeakerStoppedIsTheUsers() {
        var arbiter = capturing()
        echoOnly(&arbiter, from: 0, for: 9)
        arbiter.hearMicChunk(rms: 0.08, isSpeech: true, at: at(11))
        XCTAssertTrue(arbiter.micHadOwnVoice(since: at(0)))
        XCTAssertFalse(arbiter.micHadOwnVoice(since: at(12)), "only since the date asked")
    }

    func testAVoiceLouderThanTheEchoOverTheSpeakerIsTheUsersToo() {
        var arbiter = capturing()
        echoOnly(&arbiter, from: 0, for: 4)
        // Talking over them: the mic jumps to several times the echo level.
        arbiter.hearSpeakerChunk(rms: 0.1, at: at(4))
        arbiter.hearMicChunk(rms: 0.09, isSpeech: true, at: at(4.05))
        XCTAssertTrue(arbiter.micHadOwnVoice(since: at(3)))
        XCTAssertFalse(arbiter.micHadOwnVoice(since: at(5)))
    }

    func testAnEchoThatSwellsALittleIsStillEcho() {
        var arbiter = capturing()
        echoOnly(&arbiter, from: 0, for: 4, echo: 0.02)
        arbiter.hearSpeakerChunk(rms: 0.1, at: at(4))
        arbiter.hearMicChunk(rms: 0.035, isSpeech: true, at: at(4.05))
        XCTAssertFalse(arbiter.micHadOwnVoice(since: at(0)))
    }

    func testRoomNoiseTheVoiceDetectorIgnoredIsNotAVoice() {
        var arbiter = capturing()
        arbiter.hearMicChunk(rms: 0.05, isSpeech: false, at: at(20))
        XCTAssertFalse(arbiter.micHadOwnVoice(since: at(0)))
    }

    func testTheUsersVoiceBeginsWhereTheMicFirstRodeAboveTheEcho() {
        var arbiter = capturing()
        echoOnly(&arbiter, from: 0, for: 4)
        arbiter.hearSpeakerChunk(rms: 0.1, at: at(4))
        arbiter.hearMicChunk(rms: 0.09, isSpeech: true, at: at(4.05))
        arbiter.hearSpeakerChunk(rms: 0.1, at: at(4.3))
        arbiter.hearMicChunk(rms: 0.09, isSpeech: true, at: at(4.35))
        XCTAssertEqual(arbiter.firstOwnVoice(since: at(0)), at(4.05))
        XCTAssertNil(arbiter.firstOwnVoice(since: at(5)))
    }
}
