import XCTest
@testable import MeetingFlow

/// Which day a meeting belongs to, and which state the Today strip shows.
final class CalendarEmptyStateTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Dhaka")!
        return c
    }

    private func date(_ s: String) -> Date {
        let f = ISO8601DateFormatter()
        f.timeZone = TimeZone(identifier: "Asia/Dhaka")!
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)!
    }

    private func meeting(_ title: String, _ start: String, _ end: String) -> CalendarMeeting {
        CalendarMeeting(id: title, title: title, start: date(start), end: date(end))
    }

    // MARK: Days

    func testMeetingsSplitIntoTodayAndTomorrowAndTheRestAreDropped() {
        let now = date("2026-10-19T14:00:00+06:00")
        let parts = CalendarDay.partition([
            meeting("done", "2026-10-19T09:00:00+06:00", "2026-10-19T10:00:00+06:00"),
            meeting("now", "2026-10-19T13:30:00+06:00", "2026-10-19T14:30:00+06:00"),
            meeting("late", "2026-10-19T23:30:00+06:00", "2026-10-20T00:30:00+06:00"),
            meeting("tomorrow", "2026-10-20T09:00:00+06:00", "2026-10-20T10:00:00+06:00"),
            meeting("later", "2026-10-21T09:00:00+06:00", "2026-10-21T10:00:00+06:00")
        ], now: now, calendar: calendar)
        XCTAssertEqual(parts.today.map(\.title), ["now", "late"])
        XCTAssertEqual(parts.tomorrow.map(\.title), ["tomorrow"])
    }

    func testAMeetingRunningPastMidnightIsStillToday() {
        let now = date("2026-10-19T23:50:00+06:00")
        let parts = CalendarDay.partition([meeting("night", "2026-10-19T23:00:00+06:00", "2026-10-20T01:00:00+06:00")], now: now, calendar: calendar)
        XCTAssertEqual(parts.today.map(\.title), ["night"])
        XCTAssertTrue(parts.tomorrow.isEmpty)
    }

    func testTheWindowReachesTheEndOfTomorrowButNeverPastTheServerLimit() {
        let morning = date("2026-10-19T00:10:00+06:00")
        let window = CalendarDay.window(now: morning, calendar: calendar)
        XCTAssertEqual(window.start, morning)
        XCTAssertLessThanOrEqual(window.duration, 48 * 3_600, "the server rejects anything longer")
        XCTAssertGreaterThan(window.end, date("2026-10-20T23:00:00+06:00"))

        let afternoon = date("2026-10-19T15:00:00+06:00")
        XCTAssertEqual(CalendarDay.window(now: afternoon, calendar: calendar).end, date("2026-10-21T00:00:00+06:00"))
    }

    func testTheWindowStaysUnderTheLimitOnA25HourDay() {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        let f = ISO8601DateFormatter()
        // 2026-11-01 has 25 hours in New York (clocks go back).
        let now = f.date(from: "2026-11-01T04:30:00Z")!   // 00:30 local, start of the long day
        XCTAssertLessThanOrEqual(CalendarDay.window(now: now, calendar: c).duration, 48 * 3_600)
    }

    // MARK: Content

    func testBeforeTheFirstLoadAnEmptyListIsLoadingNotClear() {
        XCTAssertEqual(TodayContent.resolve(today: [], tomorrow: [], hasLoaded: false, lastRefreshFailed: false), .loading)
    }

    func testAFailureBeforeAnyLoadIsUnavailableButAfterALoadItKeepsWhatWasShown() {
        XCTAssertEqual(TodayContent.resolve(today: [], tomorrow: [], hasLoaded: false, lastRefreshFailed: true), .unavailable)
        XCTAssertEqual(TodayContent.resolve(today: [], tomorrow: [], hasLoaded: true, lastRefreshFailed: true), .clear(next: nil))
    }

    func testAnEmptyDayIsClearAndNamesTomorrowsFirstMeeting() {
        let first = meeting("standup", "2026-10-20T09:00:00+06:00", "2026-10-20T09:15:00+06:00")
        let second = meeting("review", "2026-10-20T11:00:00+06:00", "2026-10-20T12:00:00+06:00")
        XCTAssertEqual(TodayContent.resolve(today: [], tomorrow: [first, second], hasLoaded: true, lastRefreshFailed: false), .clear(next: first))
        XCTAssertEqual(TodayContent.resolve(today: [], tomorrow: [], hasLoaded: true, lastRefreshFailed: false), .clear(next: nil))
    }

    func testMeetingsLeftTodayAlwaysWin() {
        let m = meeting("now", "2026-10-19T13:30:00+06:00", "2026-10-19T14:30:00+06:00")
        XCTAssertEqual(TodayContent.resolve(today: [m], tomorrow: [], hasLoaded: false, lastRefreshFailed: true), .meetings)
    }
}

/// Smart prep (kind, company, agenda, credit warning) is for paid plans.
final class CalendarSmartPrepTests: XCTestCase {
    func testPaidPlansUnlockOnceThePlanHasLoaded() {
        XCTAssertTrue(CalendarSmartPrep.isUnlocked(planId: "pro", hasLoadedPlan: true))
        XCTAssertTrue(CalendarSmartPrep.isUnlocked(planId: "premium", hasLoadedPlan: true))
    }

    func testTheFreePlanKeepsTheListAndStartButNotSmartPrep() {
        XCTAssertFalse(CalendarSmartPrep.isUnlocked(planId: "free", hasLoadedPlan: true))
    }

    func testNothingIsUnlockedBeforeThePlanLoads() {
        XCTAssertFalse(CalendarSmartPrep.isUnlocked(planId: "pro", hasLoadedPlan: false))
        XCTAssertFalse(CalendarSmartPrep.isUnlocked(planId: "free", hasLoadedPlan: false))
    }
}
