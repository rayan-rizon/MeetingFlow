import XCTest
@testable import MeetingFlow

final class SessionTitleTests: XCTestCase {
    private func turn(_ speaker: SpeakerLabel, _ text: String) -> ConversationTurn {
        ConversationTurn(speaker: speaker, text: text, timestamp: Date(), confidence: 0.9)
    }

    func testTitleIsTheFirstQuestion() {
        let turns = [turn(.candidate, "Hi there."), turn(.interviewer, "Tell me about yourself."), turn(.interviewer, "Why us?")]
        XCTAssertEqual(InterviewSession.title(from: turns), "Tell me about yourself.")
    }

    func testLongQuestionIsCutAtAWordBoundary() {
        let long = "How would you design a rate limiter for a public API that serves millions of requests every day?"
        let title = InterviewSession.title(from: [turn(.interviewer, long)])
        XCTAssertNotNil(title)
        XCTAssertTrue(title!.hasSuffix("…"))
        XCTAssertLessThanOrEqual(title!.count, 61)
        XCTAssertFalse(title!.dropLast().hasSuffix(" "))
    }

    func testNoQuestionGivesNoTitle() {
        XCTAssertNil(InterviewSession.title(from: [turn(.candidate, "Just me talking.")]))
    }

    func testOlderSummaryFallsBackToTheTime() {
        let summary = SessionSummary(id: UUID(), date: Date(), profileName: "Default Profile", turnCount: 2, questionCount: 1, durationSeconds: 60)
        XCTAssertTrue(summary.displayTitle.hasPrefix("Meeting at "))
    }

    func testSummaryDecodesWithoutATitle() throws {
        let json = #"{"id":"\#(UUID().uuidString)","date":0,"profileName":"P","turnCount":1,"questionCount":1,"durationSeconds":5}"#
        let summary = try JSONDecoder().decode(SessionSummary.self, from: Data(json.utf8))
        XCTAssertNil(summary.title)
    }
}
