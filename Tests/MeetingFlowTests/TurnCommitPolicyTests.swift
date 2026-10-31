import XCTest
@testable import MeetingFlow

/// What the speech-end timer does with an accumulated transcript: wait, drop it, hold it for
/// the other side's words, or commit it. The elapsed time is an input, so the whole ladder is
/// replayable without a meeting or a clock.
final class TurnCommitPolicyTests: XCTestCase {
    private typealias Attribution = STTService.CandidateAttributionDeferralContext

    private func decide(
        speechActive: Bool = false,
        pendingFinals: Int = 0,
        hasConfirmedText: Bool = true,
        attribution: Attribution? = nil
    ) -> TurnCommit.Decision {
        TurnCommitPolicy.decide(
            TurnCommitFacts(isSpeechActive: speechActive, pendingFinalCount: pendingFinals, hasConfirmedText: hasConfirmedText),
            attribution: { attribution })
    }

    /// A mic line that overlapped the other side while their final is still being transcribed.
    private func overlappingSpeaker(elapsed: TimeInterval) -> Attribution {
        Attribution(
            systemAudioEnabled: true, hasSpeakerOverride: false, micClearlyDominant: false,
            systemSpeechActive: false, systemFinalPending: true, systemTranscribing: true,
            recentSystemActivity: true, elapsed: elapsed)
    }

    func testATurnWaitsWhileSpeechContinuesOrFinalsAreStillRunning() {
        XCTAssertEqual(decide(speechActive: true), .waitForSpeechToSettle)
        XCTAssertEqual(decide(pendingFinals: 1), .waitForSpeechToSettle,
                       "recovered speech is the start of this turn; committing without it files the end first")
    }

    func testWaitingComesBeforeEverythingElse() {
        let decision = decide(
            speechActive: true, hasConfirmedText: false, attribution: overlappingSpeaker(elapsed: 0.1))
        XCTAssertEqual(decision, .waitForSpeechToSettle)
    }

    func testAnEmptySegmentIsDroppedNotCommitted() {
        XCTAssertEqual(decide(hasConfirmedText: false), .discardEmptySegment,
                       "a cough must not hold a start time that the next real sentence would inherit")
    }

    func testAnEmptySegmentIsDroppedEvenWhenAttributionIsOpen() {
        XCTAssertEqual(
            decide(hasConfirmedText: false, attribution: overlappingSpeaker(elapsed: 0.1)),
            .discardEmptySegment)
    }

    func testAMicLineThatOverlappedTheSpeakerIsHeldForTheirWords() {
        XCTAssertEqual(decide(attribution: overlappingSpeaker(elapsed: 0.2)),
                       .holdForSpeakerWords)
    }

    func testTheHoldIsBoundedAndTheSameLineThenCommitsAsTheSpeaker() {
        // Past the pending-final window the wait ends. The speaker's final never landed, and
        // their lane was busy when the mic spoke, so the words are filed with the speaker.
        let late = overlappingSpeaker(elapsed: AppConfig.speakerAttributionPendingFinalWindow + 0.5)
        XCTAssertEqual(decide(attribution: late), .commit(asSpeaker: true))
    }

    func testWordsTheSpeakerNeverSaidStayWithTheCandidateWhenTheHoldEnds() {
        let mine = Attribution(
            systemAudioEnabled: true, hasSpeakerOverride: false, micClearlyDominant: false,
            systemSpeechActive: false, systemFinalPending: false, systemTranscribing: false,
            recentSystemActivity: true, elapsed: AppConfig.speakerAttributionOverlapWindow + 1,
            textDistinctFromSpeaker: true)
        XCTAssertEqual(decide(attribution: mine), .commit(asSpeaker: false))
    }

    func testANoAttributionQuestionCommitsStraightAway() {
        XCTAssertEqual(decide(), .commit(asSpeaker: false),
                       "the speaker lane and a muted system capture never wait on attribution")
    }
}
