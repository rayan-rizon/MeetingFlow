import XCTest
@testable import MeetingFlow

final class PromoOfferPolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func offer(
        id: String = "a", style: PromoOffer.Style = .strip, priority: Int = 0,
        starts: TimeInterval = -3600, ends: TimeInterval = 86_400 * 3,
        url: String? = "https://meetingflowapp.com/pricing", title: String = "30% off Pro",
        minVersion: String? = nil
    ) -> PromoOffer {
        PromoOffer(id: id, style: style, title: title, body: nil, ctaLabel: url == nil ? nil : "Claim offer",
                   ctaURL: url, startsAt: now.addingTimeInterval(starts), endsAt: now.addingTimeInterval(ends),
                   priority: priority, dismissible: true, minAppVersion: minVersion)
    }

    private func pick(_ offers: [PromoOffer], style: PromoOffer.Style = .strip, dismissed: Set<String> = [],
                      meeting: Bool = false, version: String = "1.0.0") -> PromoOffer? {
        PromoOfferPolicy.select(from: offers, style: style, now: now, dismissed: dismissed,
                                meetingActive: meeting, appVersion: version)
    }

    // MARK: expiry window

    func testExpiredOfferIsNeverShown() {
        XCTAssertNil(pick([offer(ends: -1)]))
    }

    func testOfferEndingExactlyNowIsExpired() {
        XCTAssertNil(pick([offer(ends: 0)]))
    }

    func testOfferNotYetStartedIsHidden() {
        XCTAssertNil(pick([offer(starts: 60)]))
    }

    func testOfferInsideWindowIsShown() {
        XCTAssertEqual(pick([offer()])?.id, "a")
    }

    // MARK: selection

    func testOnlyTheRequestedStyleIsReturned() {
        XCTAssertNil(pick([offer(style: .toast)], style: .strip))
        XCTAssertEqual(pick([offer(style: .toast)], style: .toast)?.id, "a")
    }

    func testHigherPriorityWinsThenSoonestEnding() {
        let low = offer(id: "low", priority: 1)
        let high = offer(id: "high", priority: 5, ends: 86_400 * 9)
        let soon = offer(id: "soon", priority: 5, ends: 86_400)
        XCTAssertEqual(pick([low, high, soon])?.id, "soon")
    }

    func testDismissedOfferStaysHiddenButAnotherCanShow() {
        XCTAssertEqual(pick([offer(id: "a"), offer(id: "b")], dismissed: ["a"])?.id, "b")
        XCTAssertNil(pick([offer(id: "a")], dismissed: ["a"]))
    }

    func testNothingShowsDuringAMeeting() {
        XCTAssertNil(pick([offer()], meeting: true))
    }

    func testAppVersionFloorIsRespected() {
        XCTAssertNil(pick([offer(minVersion: "1.2.0")], version: "1.0.0"))
        XCTAssertNil(pick([offer(minVersion: "1.10.0")], version: "1.9.0"))
        XCTAssertEqual(pick([offer(minVersion: "1.2.0")], version: "1.10.0")?.id, "a")
    }

    // MARK: link safety (the offer text and URL come from the server)

    func testOnlyHttpsLinksOnOurOwnSiteAreAllowed() {
        XCTAssertNotNil(PromoOfferPolicy.safeURL("https://meetingflowapp.com/pricing"))
        XCTAssertNotNil(PromoOfferPolicy.safeURL("https://www.meetingflowapp.com/pricing?promo=BF"))
        XCTAssertNil(PromoOfferPolicy.safeURL("http://meetingflowapp.com/pricing"))
        XCTAssertNil(PromoOfferPolicy.safeURL("https://evil.com/pricing"))
        XCTAssertNil(PromoOfferPolicy.safeURL("https://meetingflowapp.com.evil.com/"))
        XCTAssertNil(PromoOfferPolicy.safeURL("https://evilmeetingflowapp.com/"))
        XCTAssertNil(PromoOfferPolicy.safeURL("https://user:pw@meetingflowapp.com/"))
        XCTAssertNil(PromoOfferPolicy.safeURL("https://meetingflowapp.com@evil.com/"))
        XCTAssertNil(PromoOfferPolicy.safeURL("file:///etc/passwd"))
        XCTAssertNil(PromoOfferPolicy.safeURL("javascript:alert(1)"))
        XCTAssertNil(PromoOfferPolicy.safeURL("meetingflow://debug/seed-history"))
        XCTAssertNil(PromoOfferPolicy.safeURL(""))
    }

    func testOfferWithABadLinkIsRejectedNotShownWithoutIt() {
        XCTAssertNil(pick([offer(url: "https://evil.com/")]))
    }

    func testOfferWithoutALinkIsAllowed() {
        XCTAssertEqual(pick([offer(url: nil)])?.id, "a")
    }

    func testBlankTitleIsRejected() {
        XCTAssertNil(pick([offer(title: "   ")]))
    }

    func testLongTextIsClamped() {
        let long = String(repeating: "x", count: 500)
        let shown = pick([offer(title: long)])
        XCTAssertEqual(shown?.title.count, PromoOfferPolicy.maxTitleLength)
    }

    // MARK: countdown text

    func testCountdownText() {
        func text(_ seconds: TimeInterval) -> String {
            PromoOfferPolicy.remainingText(endsAt: now.addingTimeInterval(seconds), now: now)
        }
        XCTAssertEqual(text(86_400 * 8 + 100), "8 days left")
        XCTAssertEqual(text(86_400 + 100), "1 day left")
        XCTAssertEqual(text(3600 * 5 + 10), "5 hours left")
        XCTAssertEqual(text(3600 + 10), "1 hour left")
        XCTAssertEqual(text(60 * 20), "Ends soon")
        XCTAssertEqual(text(-5), "Ended")
    }

    // MARK: wire format and dismissal

    func testServerJSONDecodes() throws {
        let json = """
        [{"id":"7d1c0f3e-0000-4000-8000-000000000001","style":"toast","title":"Black Friday","body":"40% off",
          "cta_label":"Get the deal","cta_url":"https://meetingflowapp.com/pricing",
          "starts_at":"2027-01-01T00:00:00Z","ends_at":"2027-01-03T12:30:00.123Z",
          "priority":3,"dismissible":true,"min_app_version":null}]
        """.data(using: .utf8)!
        let decoded = try PromoOffer.decodeList(json)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].style, .toast)
        XCTAssertEqual(decoded[0].ctaLabel, "Get the deal")
    }

    func testUnknownStyleAndGarbageRowsAreSkippedNotFatal() throws {
        let json = """
        [{"id":"1","style":"fullscreen","title":"x","starts_at":"2027-01-01T00:00:00Z","ends_at":"2027-01-03T00:00:00Z"},
         {"id":"2","style":"strip","title":"ok","starts_at":"2027-01-01T00:00:00Z","ends_at":"2027-01-03T00:00:00Z",
          "priority":0,"dismissible":true},
         {"nonsense":true}]
        """.data(using: .utf8)!
        XCTAssertEqual(try PromoOffer.decodeList(json).map(\.id), ["2"])
    }

    func testDismissalsPersistAndStayBounded() {
        let defaults = UserDefaults(suiteName: "PromoOfferPolicyTests-\(UUID())")!
        var store = PromoDismissals(defaults: defaults)
        XCTAssertFalse(store.contains("a"))
        store.dismiss("a")
        XCTAssertTrue(PromoDismissals(defaults: defaults).contains("a"))
        for i in 0..<(PromoDismissals.limit + 20) { store.dismiss("id-\(i)") }
        XCTAssertLessThanOrEqual(PromoDismissals(defaults: defaults).all.count, PromoDismissals.limit)
        XCTAssertTrue(PromoDismissals(defaults: defaults).contains("id-\(PromoDismissals.limit + 19)"))
    }
}
