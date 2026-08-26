import XCTest
@testable import MeetingFlow
#if canImport(MeetingFlowCore)
import MeetingFlowCore
#endif

#if canImport(MeetingFlowCore)
/// `ConversationTurn` crosses into the shared Rust core for context assembly,
/// follow-up prediction and text processing. Its `timestamp` has to survive that
/// trip: `is_cross_speaker_duplicate` admits a pair as mic-bleed only when they
/// are within `CROSS_SPEAKER_DEDUP_WINDOW_MS` (8s) of each other, and it reads
/// that gap from `timestampMs`.
///
/// The conversion used to stamp `Date()` instead. Callers convert whole
/// histories at once, so every turn in a batch got the same instant, every gap
/// computed as ~0ms, and the window accepted every pair in the meeting.
final class TurnConversionTests: XCTestCase {

    // Both MeetingFlow and MeetingFlowCore export `ConversationTurn` and
    // `SpeakerLabel`, so every reference here is module-qualified.
    private func turn(
        text: String,
        speaker: MeetingFlow.SpeakerLabel,
        at date: Date
    ) -> MeetingFlow.ConversationTurn {
        MeetingFlow.ConversationTurn(speaker: speaker, text: text, timestamp: date, confidence: 1.0)
    }

    func testTimestampSurvivesConversionToRust() {
        let moment = Date(timeIntervalSince1970: 1_700_000_000)
        let converted = turn(text: "Tell me about yourself", speaker: MeetingFlow.SpeakerLabel.interviewer, at: moment).toRust()

        XCTAssertEqual(
            converted.timestampMs, Int64(moment.timeIntervalSince1970 * 1000),
            "The turn's own timestamp must be sent, not the time of conversion."
        )
    }

    func testTimestampSurvivesRoundTrip() {
        let moment = Date(timeIntervalSince1970: 1_700_000_000)
        let original = turn(text: "I led the billing migration", speaker: MeetingFlow.SpeakerLabel.candidate, at: moment)
        let roundTripped = original.toRust().toSwift()

        XCTAssertEqual(
            roundTripped.timestamp.timeIntervalSince1970,
            moment.timeIntervalSince1970,
            accuracy: 0.001,
            "A round trip through the core must not reset the turn's time."
        )
        XCTAssertEqual(roundTripped.id, original.id)
        XCTAssertEqual(roundTripped.text, original.text)
        XCTAssertEqual(roundTripped.speaker, original.speaker)
    }

    /// The property that actually matters: converting a batch must preserve the
    /// *relative* spacing between turns. This is what the dedup window reads.
    func testBatchConversionPreservesGapsBetweenTurns() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let history = [
            turn(text: "First question", speaker: MeetingFlow.SpeakerLabel.interviewer, at: base),
            turn(text: "First answer", speaker: MeetingFlow.SpeakerLabel.candidate, at: base.addingTimeInterval(30)),
            turn(text: "Much later question", speaker: MeetingFlow.SpeakerLabel.interviewer, at: base.addingTimeInterval(1_200)),
        ]

        let converted = history.map { $0.toRust() }

        XCTAssertEqual(converted[1].timestampMs - converted[0].timestampMs, 30_000)
        XCTAssertEqual(converted[2].timestampMs - converted[1].timestampMs, 1_170_000)

        // 20 minutes apart must be far outside the 8s cross-speaker window.
        let widestGapMs = converted[2].timestampMs - converted[0].timestampMs
        XCTAssertGreaterThan(
            widestGapMs, 8_000,
            "Turns 20 minutes apart must not look simultaneous to the dedup window."
        )
    }
}
#endif
