import XCTest
@testable import MeetingFlow

/// A meeting is named for what it was about, then who it was with; never for the first thing said.
final class SessionTitleTests: XCTestCase {
    private func turn(_ speaker: SpeakerLabel, _ text: String) -> ConversationTurn {
        ConversationTurn(speaker: speaker, text: text, timestamp: Date(), confidence: 0.9)
    }

    private func summary(title: String? = nil, notes: Bool = false, type: MeetingType? = nil, company: String? = nil) -> SessionSummary {
        SessionSummary(id: UUID(), date: Date(), profileName: "Default Profile", turnCount: 2, questionCount: 1, durationSeconds: 60,
                       title: title, meetingType: type, hasNotes: notes, company: company)
    }

    func testNotesNameTheMeetingAndTheContextLineSaysWhoItWasWith() {
        let s = summary(title: "Rescheduling tomorrow's plans", notes: true, type: .clientCall, company: "Acme")
        XCTAssertEqual(s.displayTitle, "Rescheduling tomorrow's plans")
        XCTAssertEqual(s.contextLine, "Client call · Acme")
        XCTAssertTrue(s.hasTopicTitle)
    }

    func testWithoutNotesTheTitleIsTheTypeAndCompany() {
        XCTAssertEqual(summary(type: .clientCall, company: "Acme").displayTitle, "Client call · Acme")
        XCTAssertEqual(summary(type: .casual).displayTitle, "Conversation")
        XCTAssertEqual(summary(type: nil).displayTitle, "Interview", "sessions saved before the type was recorded were interviews")
        XCTAssertFalse(summary(type: .casual).hasTopicTitle)
    }

    func testAnOldFirstSentenceTitleIsNotShownWhenThereAreNoNotes() {
        let s = summary(title: "Hello, can you hear me okay?", notes: false, type: .clientCall)
        XCTAssertEqual(s.displayTitle, "Client call")
    }

    func testBlankCompanyIsIgnored() {
        XCTAssertEqual(summary(type: .meeting, company: "  ").displayTitle, "Team meeting")
    }

    func testASavedSessionCarriesItsCompanyAndNoFirstQuestionTitle() {
        let session = InterviewSession(profileName: "P", turns: [turn(.interviewer, "Tell me about yourself.")], company: "Northwind")
        XCTAssertEqual(session.summary.company, "Northwind")
        XCTAssertNil(session.summary.title)
        XCTAssertEqual(session.summary.displayTitle, "Interview · Northwind")
    }

    func testOlderFilesDecodeWithoutACompany() throws {
        let json = #"{"id":"\#(UUID().uuidString)","date":0,"profileName":"P","turnCount":1,"questionCount":1,"durationSeconds":5}"#
        let decoded = try JSONDecoder().decode(SessionSummary.self, from: Data(json.utf8))
        XCTAssertNil(decoded.title)
        XCTAssertNil(decoded.company)
    }
}
