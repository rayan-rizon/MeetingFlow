import XCTest
@testable import MeetingFlow

/// Regressions found by replaying scripted meetings through the live pipeline
/// (`meetingflow://debug/replay`, 2026-10-28). Each test names the run it covers.
final class CandidateTranscriptReliabilityTests: XCTestCase {

    private func defers(
        distinct: Bool,
        overlaps: Bool,
        speakerText: Bool,
        speakerActive: Bool,
        dominant: Bool = false,
        elapsed: TimeInterval = 0.2
    ) -> Bool {
        STTService.shouldDeferCandidateAttribution(.init(
            systemAudioEnabled: true,
            hasSpeakerOverride: false,
            micClearlyDominant: dominant,
            systemSpeechActive: speakerActive,
            systemFinalPending: false,
            systemTranscribing: false,
            recentSystemActivity: true,
            elapsed: elapsed,
            startedDuringSystemAudioActivity: true,
            textDistinctFromSpeaker: distinct,
            systemSpeechOverlapsTurn: overlaps,
            hasCurrentSpeakerText: speakerText
        ))
    }

    /// "Can you hear me okay?" → "Yes." → the speaker's next question. The reply
    /// was held through the next question, blanked, then merged into the
    /// candidate's following answer and filed after that question.
    func testReplyIsNotHeldForSpeechThatStartedAfterIt() {
        XCTAssertFalse(defers(distinct: true, overlaps: false, speakerText: true, speakerActive: true))
    }

    /// The candidate answered over the end of the question; by the time their
    /// turn closed, the speaker's turn was final. The candidate's line was
    /// blanked and held 1.5s for nothing.
    func testReplyIsNotHeldOnceTheOverlappedSpeakerTurnIsFinal() {
        XCTAssertFalse(defers(distinct: true, overlaps: true, speakerText: false, speakerActive: false))
    }

    /// Loudspeaker echo while the speaker's lane is still mid-sentence: the
    /// partial cannot prove the words differ, so wait for the final.
    func testDistinctReplyUsesTheAvailableSpeakerReferenceWithoutWaitingForItsFinal() {
        XCTAssertFalse(defers(distinct: true, overlaps: true, speakerText: true, speakerActive: false))
        XCTAssertTrue(defers(distinct: true, overlaps: true, speakerText: false, speakerActive: true))
        XCTAssertFalse(
            defers(distinct: true, overlaps: true, speakerText: true, speakerActive: true,
                   elapsed: AppConfig.speakerAttributionOverlapWindow),
            "the wait is bounded"
        )
    }

    func testAClearlyLouderLocalVoiceIsNeverHeldWhenItsWordsAreItsOwn() {
        XCTAssertFalse(defers(distinct: true, overlaps: true, speakerText: true, speakerActive: true, dominant: true))
    }

    /// The overlap wait must outlast the slowest measured speaker final
    /// (4.0s after a lane resumed from idle).
    func testOverlapWindowCoversAResumingSpeakerLane() {
        XCTAssertGreaterThan(AppConfig.speakerAttributionOverlapWindow, 4.0)
    }

    // MARK: - Live line of a long utterance

    /// Past the 8s caption window each caption began mid-sentence and the
    /// candidate's opening words vanished from the live line.
    func testWindowedCaptionKeepsTheOpeningWords() {
        let previous = "Hi, thanks for having me, I am really excited to be here today and I have been looking forward to this conversation all week."
        let window = "Thanks for having me, I am really excited to be here today and I have been looking forward to this conversation all week."
        XCTAssertEqual(
            STTService.stitchWindowedPartial(previous: previous, window: window),
            "Hi, thanks for having me, I am really excited to be here today and I have been looking forward to this conversation all week."
        )
        let later = "having me, I am really excited to be here today and I have been looking forward to this conversation all week, so."
        XCTAssertEqual(
            STTService.stitchWindowedPartial(previous: previous, window: later),
            "Hi, thanks for having me, I am really excited to be here today and I have been looking forward to this conversation all week, so."
        )
    }

    func testCaptionThatStillStartsAtTheBeginningIsUsedAsIs() {
        XCTAssertEqual(
            STTService.stitchWindowedPartial(previous: "I have five years of experience", window: "I have five years of experience building apps"),
            "I have five years of experience building apps"
        )
    }

    /// No three-word anchor means no safe seam: never splice fragments.
    func testCaptionWithoutAnAnchorIsNotSpliced() {
        XCTAssertEqual(
            STTService.stitchWindowedPartial(previous: "we shipped the payments app in May", window: "plan for the future"),
            "plan for the future"
        )
        XCTAssertEqual(STTService.stitchWindowedPartial(previous: "", window: "anything at all here"), "anything at all here")
    }
}
