import XCTest
@testable import MeetingFlow

final class MeetingReportTests: XCTestCase {
    func testExplicitSessionStartPreservesDurationForSingleTurn() {
        let generatedAt = Date(timeIntervalSince1970: 10_120)
        let report = MeetingReport.build(
            turns: [ConversationTurn(
                speaker: .candidate,
                text: "A single useful answer",
                timestamp: generatedAt.addingTimeInterval(-10),
                confidence: 0.9
            )],
            responses: [],
            profileName: "Test",
            sessionCost: 0,
            inputTokens: 0,
            outputTokens: 0,
            sessionStartedAt: generatedAt.addingTimeInterval(-120),
            generatedAt: generatedAt
        )

        XCTAssertEqual(report.durationSeconds, 120)
        XCTAssertEqual(report.formattedDuration, "2m 0s")
    }

    @MainActor
    func testCompactSummaryIncludesCandidateOnlyConversation() {
        let summary = MeetingReportService.buildCompactSummary(
            turns: [ConversationTurn(
                speaker: .candidate,
                text: "We should retry failed jobs with bounded backoff",
                confidence: 0.9
            )],
            responses: []
        )

        XCTAssertTrue(summary.contains("You"))
        XCTAssertTrue(summary.contains("bounded backoff"))
        XCTAssertFalse(summary.contains("No transcribed speech"))
    }
}
