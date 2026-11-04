import XCTest
@testable import MeetingFlow

final class MeetingHistoryGroupingTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func summary(daysAgo: Double, from now: Date) -> SessionSummary {
        SessionSummary(id: UUID(), date: now.addingTimeInterval(-daysAgo * 86_400), profileName: "P",
                       turnCount: 2, questionCount: 1, durationSeconds: 60)
    }

    func testMeetingsGroupByRecencyThenMonthInOrder() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 17, hour: 15))!
        let items = [0, 1, 3, 12, 45, 400].map { summary(daysAgo: Double($0), from: now) }
        let groups = HistoryDateGroup.group(items, now: now, calendar: calendar)
        XCTAssertEqual(groups.map(\.title).prefix(4), ["Today", "Yesterday", "Previous 7 Days", "Previous 30 Days"])
        XCTAssertEqual(groups.count, 6, "45 days and 400 days ago fall in different months")
        XCTAssertTrue(groups[5].title.contains("2025"), "older years name the year")
        XCTAssertFalse(groups[4].title.contains("2026"), "this year's months do not repeat the year")
        XCTAssertEqual(groups.flatMap(\.items).map(\.id), items.map(\.id), "order is preserved")
    }

    func testDurationReadsLikeAPerson() {
        XCTAssertNil(HistoryFormat.duration(0))
        XCTAssertEqual(HistoryFormat.duration(20), "Under 1 min")
        XCTAssertEqual(HistoryFormat.duration(14 * 60 + 10), "14 min")
        XCTAssertEqual(HistoryFormat.duration(65 * 60), "1 h 5 min")
        XCTAssertEqual(HistoryFormat.duration(120 * 60), "2 h")
        XCTAssertNil(HistoryFormat.profile("Default Profile"))
        XCTAssertEqual(HistoryFormat.profile("Acme SWE"), "Acme SWE")
    }
}

final class MeetingRecapCoverageTests: XCTestCase {
    private func turns(_ count: Int, length: Int) -> [ConversationTurn] {
        let start = Date(timeIntervalSince1970: 1_000_000)
        return (0..<count).map { index in
            let marker = "Topic \(index). "
            return ConversationTurn(speaker: index.isMultiple(of: 2) ? .interviewer : .candidate,
                                    text: marker + String(repeating: "x", count: max(0, length - marker.count)),
                                    timestamp: start.addingTimeInterval(Double(index) * 20), confidence: 1)
        }
    }

    private static let emptyRecap = #"{"summary":[],"decisions":[],"actions":[],"openQuestions":[]}"#

    /// The turn indices the recap prompt carries, in prompt order.
    private func promptedIndices(_ turns: [ConversationTurn]) -> [Int] {
        MeetingRecapBuilder.prompt(turns: turns, language: "en").split(separator: "\n").compactMap { line in
            guard line.hasPrefix("["), let close = line.firstIndex(of: "]") else { return nil }
            return Int(line[line.index(after: line.startIndex)..<close])
        }
    }

    func testShortMeetingGoesInWholeAndIsNotPartial() throws {
        let short = turns(80, length: 120)
        XCTAssertEqual(promptedIndices(short).count, 80)
        let recap = try MeetingRecapBuilder.parse(Self.emptyRecap, turns: short, startedAt: short[0].timestamp)
        XCTAssertEqual(recap.isPartial, false, "80 short turns used to be cut to 48 and marked partial")
    }

    func testLongMeetingSamplesTheMiddleInsteadOfDroppingIt() throws {
        let long = turns(400, length: 300)
        let selected = promptedIndices(long)
        let recap = try MeetingRecapBuilder.parse(Self.emptyRecap, turns: long, startedAt: long[0].timestamp)
        XCTAssertEqual(recap.isPartial, true)
        XCTAssertEqual(Array(selected.prefix(12)), Array(0..<12), "the opening is kept")
        XCTAssertEqual(Array(selected.suffix(36)), Array(364..<400), "the close is kept")
        XCTAssertTrue(selected.contains { (150..<250).contains($0) }, "the middle of the call is represented")
        XCTAssertEqual(selected, selected.sorted(), "turns stay in conversation order")
        let prompt = MeetingRecapBuilder.prompt(turns: long, language: "en")
        XCTAssertLessThan(prompt.count, 30_000 + 4_000, "the 30,000-character transcript budget plus instructions")
    }

    func testTitleIsParsedCleanedAndUsedForHistory() throws {
        let source = turns(2, length: 60)
        let json = #"{"title":"  \"Quarterly roadmap review.\"\nignored","summary":[{"text":"Roadmap reviewed.","source":0,"quote":"\#(source[0].text.prefix(20))"}],"decisions":[],"actions":[],"openQuestions":[]}"#
        let recap = try MeetingRecapBuilder.parse(json, turns: source, startedAt: source[0].timestamp)
        XCTAssertEqual(recap.title, "Quarterly roadmap review")

        var report = MeetingReport.build(turns: source, responses: [], profileName: "P", sessionCost: 0,
                                         inputTokens: 0, outputTokens: 0, sessionStartedAt: source[0].timestamp)
        report.recap = recap
        report.meetingType = .clientCall
        let session = InterviewSession(profileName: "P", turns: source, report: report)
        XCTAssertEqual(session.summary.title, "Quarterly roadmap review", "notes name the meeting in history")
        XCTAssertTrue(session.summary.hasNotes)
        XCTAssertFalse(session.summary.isInterview)
    }

    func testOverlongTitleIsCutAtAWordAndShortOnesAreDropped() throws {
        func title(_ raw: String) throws -> String? {
            let json = #"{"title":"\#(raw)","summary":[],"decisions":[],"actions":[],"openQuestions":[]}"#
            return try MeetingRecapBuilder.parse(json, turns: [], startedAt: Date()).title
        }
        XCTAssertNil(try title("ok"))
        let long = try title(String(repeating: "planning ", count: 20))
        XCTAssertNotNil(long)
        XCTAssertLessThanOrEqual(long!.count, 61)
        XCTAssertTrue(long!.hasSuffix("…"))
    }

    func testOlderIndexRowsDecodeWithoutTypeOrNotes() throws {
        let json = #"{"id":"\#(UUID().uuidString)","date":0,"profileName":"P","turnCount":1,"questionCount":1,"durationSeconds":5,"hasReport":true}"#
        let summary = try JSONDecoder().decode(SessionSummary.self, from: Data(json.utf8))
        XCTAssertNil(summary.meetingType)
        XCTAssertFalse(summary.hasNotes)
        XCTAssertTrue(summary.isInterview, "sessions from before meeting types were interviews")
    }
}

final class ReportDurationFormatTests: XCTestCase {
    func testLongMeetingsReadInHours() {
        func report(_ seconds: TimeInterval) -> MeetingReport {
            let start = Date(timeIntervalSince1970: 0)
            let turns = [ConversationTurn(speaker: .interviewer, text: "Hello there.", timestamp: start, confidence: 1),
                         ConversationTurn(speaker: .candidate, text: "Hi.", timestamp: start.addingTimeInterval(seconds), confidence: 1)]
            return MeetingReport.build(turns: turns, responses: [], profileName: "P", sessionCost: 0,
                                       inputTokens: 0, outputTokens: 0, sessionStartedAt: nil)
        }
        XCTAssertEqual(report(45).formattedDuration, "45s")
        XCTAssertEqual(report(390).formattedDuration, "6m 30s")
        XCTAssertEqual(report(7_505).formattedDuration, "2h 5m", "used to read 125m 5s")
    }
}
