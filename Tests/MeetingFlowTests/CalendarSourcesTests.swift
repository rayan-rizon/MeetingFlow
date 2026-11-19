import XCTest
@testable import MeetingFlow

/// Combining calendar sources, and what the apps say about an upcoming meeting.
final class CalendarSourcesTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func meeting(
        _ title: String, at offset: TimeInterval, minutes: Double = 30,
        id: String = UUID().uuidString, source: CalendarMeeting.Source = .device
    ) -> CalendarMeeting {
        CalendarMeeting(
            id: id, title: title,
            start: base.addingTimeInterval(offset), end: base.addingTimeInterval(offset + minutes * 60),
            source: source
        )
    }

    // MARK: Merge

    func testTheSameMeetingInBothSourcesIsListedOnceAndTheMacCopyWins() {
        let mac = meeting("Weekly Sync", at: 600, source: .device)
        let google = meeting("weekly  sync!", at: 630, source: .google)
        let merged = CalendarMerge.merge(device: [mac], cloud: [google])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged.first?.source, .device)
    }

    func testDifferentMeetingsAtTheSameTimeAreBothKept() {
        let merged = CalendarMerge.merge(device: [meeting("Standup", at: 0)], cloud: [meeting("Dentist", at: 0, source: .google)])
        XCTAssertEqual(merged.count, 2)
    }

    func testTheSameTitleAnHourApartIsTwoMeetings() {
        let merged = CalendarMerge.merge(device: [meeting("Standup", at: 0)], cloud: [meeting("Standup", at: 3_600, source: .google)])
        XCTAssertEqual(merged.count, 2)
    }

    func testTwoConnectedAccountsHoldingOneInviteShowItOnce() {
        let merged = CalendarMerge.merge(
            device: [],
            cloud: [meeting("Board", at: 0, source: .google), meeting("Board", at: 0, source: .microsoft)]
        )
        XCTAssertEqual(merged.count, 1)
    }

    func testMergedMeetingsAreSortedAndCapped() {
        let device = (0..<10).map { meeting("D\($0)", at: Double($0) * 7_200) }
        let cloud = (0..<10).map { meeting("C\($0)", at: Double($0) * 7_200 + 3_600, source: .google) }
        let merged = CalendarMerge.merge(device: device, cloud: cloud, cap: 12)
        XCTAssertEqual(merged.count, 12)
        XCTAssertEqual(merged.map(\.start), merged.map(\.start).sorted())
    }

    // MARK: Credit check

    func testEnoughCreditsRaiseNoWarning() {
        XCTAssertEqual(CalendarCreditCheck.check(meetingMinutes: 30, creditsRemaining: 5_000, engine: .deepgramFlux), .enough)
    }

    func testAShortBalanceSaysHowMuchItCovers() {
        let perMinute = MeetingCreditEstimate.creditsPerMinute(engine: .deepgramFlux)!
        let result = CalendarCreditCheck.check(meetingMinutes: 60, creditsRemaining: perMinute * 20.5, engine: .deepgramFlux)
        XCTAssertEqual(result, .short(coversMinutes: 20, needsMinutes: 60))
    }

    func testUnlimitedPlansAndOnDeviceEnginesNeverWarn() {
        XCTAssertEqual(CalendarCreditCheck.check(meetingMinutes: 90, creditsRemaining: nil, engine: .deepgramFlux), .enough)
        XCTAssertEqual(CalendarCreditCheck.check(meetingMinutes: 90, creditsRemaining: 0, engine: .whisper), .enough)
    }

    func testAllDayPlaceholdersAreCappedNotWarnedAboutAsDays() {
        let perMinute = MeetingCreditEstimate.creditsPerMinute(engine: .deepgramFlux)!
        let result = CalendarCreditCheck.check(meetingMinutes: 1_440, creditsRemaining: perMinute * 10, engine: .deepgramFlux)
        XCTAssertEqual(result, .short(coversMinutes: 10, needsMinutes: 240))
    }

    // MARK: Reminder

    func testReminderOpensFiveMinutesBeforeAndClosesTenMinutesAfter() {
        let m = meeting("Interview", at: 0, minutes: 60, id: "a")
        func next(_ secondsFromStart: TimeInterval) -> CalendarMeeting? {
            CalendarReminder.next(in: [m], now: base.addingTimeInterval(secondsFromStart), dismissed: [])
        }
        XCTAssertNil(next(-301))
        XCTAssertNotNil(next(-299))
        XCTAssertNotNil(next(0))
        XCTAssertNotNil(next(599))
        XCTAssertNil(next(601))
    }

    func testDismissedAndFinishedMeetingsAreSkippedAndTheEarliestWins() {
        let early = meeting("A", at: 60, id: "early")
        let late = meeting("B", at: 120, id: "late")
        let now = base
        XCTAssertEqual(CalendarReminder.next(in: [late, early], now: now, dismissed: [])?.id, "early")
        XCTAssertEqual(CalendarReminder.next(in: [late, early], now: now, dismissed: ["early"])?.id, "late")
        let over = meeting("Over", at: -3_600, minutes: 10, id: "over")
        XCTAssertNil(CalendarReminder.next(in: [over], now: now, dismissed: []))
    }

    func testReminderWording() {
        let m = meeting("Technical interview", at: 0, id: "a")
        XCTAssertEqual(CalendarReminder.message(for: m, now: base.addingTimeInterval(-240)), "“Technical interview” starts in 4 min.")
        XCTAssertEqual(CalendarReminder.message(for: m, now: base.addingTimeInterval(-20)), "“Technical interview” is starting now.")
        XCTAssertEqual(CalendarReminder.message(for: m, now: base.addingTimeInterval(190)), "“Technical interview” started 3 min ago.")
        XCTAssertEqual(CalendarReminder.message(for: meeting("", at: 0), now: base.addingTimeInterval(-120)), "Your meeting starts in 2 min.")
        let long = meeting(String(repeating: "x", count: 100), at: 0)
        XCTAssertTrue(CalendarReminder.message(for: long, now: base.addingTimeInterval(-120)).contains("…"))
    }

    // MARK: Server wire format

    func testServerEventsBecomeMeetingsWithTheirSourceAndSelfMarker() throws {
        let json = """
        {"events":[{"id":"google:abc","title":"Scope review","start":"2026-10-19T09:00:00.000Z",
        "end":"2026-10-19T09:30:00.000Z","attendees":[{"name":"","email":"me@mine.com","self":true},
        {"name":"Ana","email":"ana@acme.com","self":false}],"location":"https://meet.google.com/abc",
        "notes":"","source":"google","account":"me@mine.com"}],
        "connections":[{"id":"c1","provider":"google","account":"me@mine.com","status":"active"}]}
        """
        let response = try JSONDecoder().decode(CloudCalendarWire.EventsResponse.self, from: Data(json.utf8))
        let meetings = CloudCalendarWire.meetings(from: response.events)
        XCTAssertEqual(meetings.count, 1)
        XCTAssertEqual(meetings[0].source, .google)
        XCTAssertEqual(meetings[0].conferencing, .googleMeet)
        XCTAssertEqual(meetings[0].others.map(\.email), ["ana@acme.com"])
        XCTAssertEqual(meetings[0].end.timeIntervalSince(meetings[0].start), 1_800)
    }

    func testConnectionListDecodesTheServersSnakeCaseFields() throws {
        // Exactly what `calendar-oauth` returns for action "list".
        let json = #"{"connections":[{"id":"c1","provider":"microsoft","account_email":"a@b.com","status":"needs_reauth","connected_at":"2026-10-19T09:00:00+00:00","last_synced_at":null}],"available":["google","microsoft"]}"#
        let response = try JSONDecoder().decode(CloudCalendarWire.ListResponse.self, from: Data(json.utf8))
        XCTAssertTrue(response.connections[0].needsReconnect)
        XCTAssertEqual(response.connections[0].providerKind, .microsoft)
        XCTAssertEqual(response.connections[0].accountEmail, "a@b.com")
        XCTAssertEqual(response.available, ["google", "microsoft"])
    }

    // MARK: Browser callback

    func testCallbackOutcomes() {
        func outcome(_ query: String) -> CloudCalendarService.Outcome {
            CloudCalendarService.outcome(of: URL(string: "meetingflow://calendar?\(query)")!)
        }
        XCTAssertEqual(outcome("status=connected&provider=google"), .connected)
        XCTAssertEqual(outcome("status=cancelled&provider=google"), .cancelled)
        XCTAssertEqual(outcome("status=ready&provider=google&ticket=abc123"), .ready(ticket: "abc123"))
        guard case .failed = outcome("status=ready&provider=google") else { return XCTFail("a ready callback without a ticket cannot be claimed") }
        guard case .failed(let tooMany) = outcome("status=error&reason=too_many") else { return XCTFail() }
        XCTAssertTrue(tooMany.contains("limit"))
        guard case .failed(let generic) = outcome("status=error&reason=exchange_failed") else { return XCTFail() }
        XCTAssertFalse(generic.contains("exchange_failed"), "internal reason codes never reach the user")
        guard case .failed = outcome("") else { return XCTFail("a callback with no status is a failure") }
    }
}
