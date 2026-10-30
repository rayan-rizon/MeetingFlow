import XCTest
@testable import MeetingFlow

/// A loudspeaker playing "What's your name? And where are you from?" reaches
/// the mic as well as the system lane. Live lanes file it as two sentences;
/// the mic's copy arrives as one line, a second or so late.
final class SpeakerEchoTests: XCTestCase {
    private let question = "What's your name? And where are you from?"

    func testMicCopyOfTwoSpeakerSentencesIsWhollyBleed() {
        let speaker = ["What's your name?", "And where are you from?"]
        XCTAssertTrue(STTService.isWhollySpeakerBleed(question, speakerTexts: speaker))
        // The second sentence still live on the speaker lane counts too.
        XCTAssertTrue(STTService.isWhollySpeakerBleed(question, speakerTexts: ["What's your name?", "And where are you from"]))
        // Before the fix this read as "nothing to remove", i.e. the candidate's.
        XCTAssertNil(STTService.textWithoutSpeakerBleed(question, speakerTexts: speaker))
    }

    func testCandidatesOwnSentenceIsNotWhollyBleed() {
        let speaker = ["What's your name?", "And where are you from?"]
        XCTAssertFalse(STTService.isWhollySpeakerBleed("What's your name? I'm Rayan and I'm from Dhaka.", speakerTexts: speaker))
        XCTAssertEqual(
            STTService.textWithoutSpeakerBleed("What's your name? I'm Rayan and I'm from Dhaka.", speakerTexts: speaker),
            "I'm Rayan and I'm from Dhaka."
        )
        // One sentence is the whole-line checks' call, not this one's.
        XCTAssertFalse(STTService.isWhollySpeakerBleed("What's your name?", speakerTexts: speaker))
        XCTAssertFalse(STTService.isWhollySpeakerBleed(question, speakerTexts: []))
    }

    func testShortEchoFragmentIsTheSpeakers() {
        let speaker = ["What's your name?", "And where are you from?"]
        XCTAssertTrue(STTService.isSpeakerEchoFragment("from.", speakerTexts: speaker))
        XCTAssertTrue(STTService.isSpeakerEchoFragment("are you from", speakerTexts: speaker))
        // Words out of order, or not theirs, are the candidate's.
        XCTAssertFalse(STTService.isSpeakerEchoFragment("from where", speakerTexts: speaker))
        XCTAssertFalse(STTService.isSpeakerEchoFragment("Dhaka.", speakerTexts: speaker))
        XCTAssertFalse(STTService.isSpeakerEchoFragment("Yes, I can hear you.", speakerTexts: ["Can you hear me okay?"]))
        // Longer lines are the sentence checks' call.
        XCTAssertFalse(STTService.isSpeakerEchoFragment("And where are you from?", speakerTexts: speaker))
    }

    func testMicTurnOverlapsSpeakerOnlyWhenTheOverlapIsInsideTheTurn() {
        let start = Date()
        XCTAssertFalse(AttributionArbiter.micTurnOverlappedSpeaker(turnStartedAt: start, overlapAt: nil))
        XCTAssertFalse(AttributionArbiter.micTurnOverlappedSpeaker(turnStartedAt: nil, overlapAt: start))
        // A live lane opens its turn after the first words: one chunk of slack.
        XCTAssertTrue(AttributionArbiter.micTurnOverlappedSpeaker(turnStartedAt: start, overlapAt: start.addingTimeInterval(-0.2)))
        XCTAssertTrue(AttributionArbiter.micTurnOverlappedSpeaker(turnStartedAt: start, overlapAt: start.addingTimeInterval(2)))
        // Echo of the question before this turn does not make the reply bleed.
        XCTAssertFalse(AttributionArbiter.micTurnOverlappedSpeaker(turnStartedAt: start, overlapAt: start.addingTimeInterval(-1)))
    }

    func testEchoWaitsForTheLaggingSpeakerLane() {
        func context(elapsed: TimeInterval, echo: Bool, dominant: Bool = false) -> STTService.CandidateAttributionDeferralContext {
            .init(
                systemAudioEnabled: true,
                hasSpeakerOverride: false,
                micClearlyDominant: dominant,
                systemSpeechActive: false,
                systemFinalPending: false,
                systemTranscribing: false,
                recentSystemActivity: false,
                elapsed: elapsed,
                // No speaker words yet, so nothing on the mic matches them.
                textDistinctFromSpeaker: true,
                systemSpeechOverlapsTurn: true,
                hasCurrentSpeakerText: false,
                echoAwaitsSpeakerText: echo
            )
        }
        XCTAssertTrue(STTService.shouldDeferCandidateAttribution(context(elapsed: 0.2, echo: true)))
        XCTAssertTrue(STTService.shouldDeferCandidateAttribution(context(elapsed: 5, echo: true)))
        // Bounded: a lane that never answers cannot hold the candidate forever.
        XCTAssertFalse(STTService.shouldDeferCandidateAttribution(context(elapsed: AppConfig.speakerAttributionOverlapWindow, echo: true)))
        // A loud echo still waits: room echo can out-read the tap.
        XCTAssertTrue(STTService.shouldDeferCandidateAttribution(context(elapsed: 0.2, echo: true, dominant: true)))
        // Unchanged without echo.
        XCTAssertFalse(STTService.shouldDeferCandidateAttribution(context(elapsed: 0.2, echo: false)))
    }
}
