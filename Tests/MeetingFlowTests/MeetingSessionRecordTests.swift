import XCTest
@testable import MeetingFlow

final class MeetingSessionRecordTests: XCTestCase {
    private func report(recap: MeetingRecap?) -> MeetingReport {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let turns = [
            ConversationTurn(speaker: .interviewer, text: "Tell me about a recent outage?", timestamp: start, confidence: 0.9, questionCategory: .behavioral),
            ConversationTurn(speaker: .candidate, text: "I rolled back within ten minutes.", timestamp: start.addingTimeInterval(1_500), confidence: 0.9),
        ]
        var report = MeetingReport.build(turns: turns, responses: [], profileName: "Test", sessionCost: 0,
                                         inputTokens: 0, outputTokens: 0, sessionStartedAt: start)
        report.meetingType = .interview
        report.recap = recap
        return report
    }

    func testRecordCarriesLengthQuestionsAndTheSameSessionID() {
        let report = report(recap: nil)
        let record = MeetingReportService.sessionRecord(for: report)
        XCTAssertEqual(record.sessionID, report.sessionId)
        XCTAssertEqual(record.meetingType, "Interview")
        XCTAssertEqual(record.questionCount, report.interviewerQuestions)
        XCTAssertEqual(record.durationMinutes, Int((report.durationSeconds / 60).rounded()))
        XCTAssertEqual(record.endedAt.timeIntervalSince(record.startedAt), report.durationSeconds, accuracy: 0.001)
        XCTAssertNil(record.summary, "No recap means no summary, never an invented one")
    }

    func testSummaryIsTheRecapTitleAndFirstPointCappedAt500() {
        let long = String(repeating: "a", count: 900)
        let recap = MeetingRecap(title: "First round", summary: [MeetingRecapEntry(text: long, source: 0, quote: "", owner: nil, due: nil, seconds: nil)],
                                 decisions: [], actions: [], openQuestions: [])
        let summary = MeetingReportService.sessionRecord(for: report(recap: recap)).summary
        XCTAssertTrue(summary?.hasPrefix("First round — aaa") == true)
        XCTAssertEqual(summary?.count, 500)
    }
}
