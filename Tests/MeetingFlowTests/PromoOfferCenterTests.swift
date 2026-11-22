import XCTest
@testable import MeetingFlow

/// Test-only mutable cell the fetch closure can read and the test can change.
private final class Box<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); defer { lock.unlock() }; stored = newValue }
    }
}

@MainActor
final class PromoOfferCenterTests: XCTestCase {
    private nonisolated static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private struct Boom: Error {}

    private nonisolated static func offer(
        _ id: String, style: PromoOffer.Style = .strip, ends: TimeInterval = 86_400, dismissible: Bool = true,
        url: String? = nil
    ) -> PromoOffer {
        PromoOffer(id: id, style: style, title: "Offer \(id)", body: nil, ctaLabel: url == nil ? nil : "Go",
                   ctaURL: url, startsAt: now.addingTimeInterval(-60), endsAt: now.addingTimeInterval(ends),
                   priority: 0, dismissible: dismissible, minAppVersion: nil)
    }

    private func freshDefaults() -> UserDefaults { UserDefaults(suiteName: "PromoOfferCenterTests-\(UUID())")! }

    private func center(
        clock: Box<Date> = Box(PromoOfferCenterTests.now), signedIn: Bool = true, meeting: Bool = false,
        defaults: UserDefaults? = nil, fetch: @escaping @Sendable () async throws -> [PromoOffer]
    ) -> PromoOfferCenter {
        PromoOfferCenter(fetch: fetch, isSignedIn: { signedIn }, isMeetingActive: { meeting },
                         appVersion: "1.0.0", clock: { clock.value }, defaults: defaults ?? freshDefaults())
    }

    func testRefreshPublishesLiveOffers() async {
        let c = center { [Self.offer("a")] }
        await c.refresh()
        XCTAssertEqual(c.offer(for: .strip)?.id, "a")
        XCTAssertNil(c.offer(for: .toast))
    }

    func testOfferDisappearsWhenItsTimeRunsOutWithoutAnotherFetch() async {
        let clock = Box(Self.now)
        let c = center(clock: clock) { [Self.offer("a", ends: 600)] }
        await c.refresh()
        XCTAssertNotNil(c.offer(for: .strip))
        clock.value = Self.now.addingTimeInterval(601)
        XCTAssertNil(c.offer(for: .strip), "an ended offer must vanish on a device that stayed open")
    }

    func testFailedRefreshKeepsWhatWasShown() async {
        let fail = Box(false)
        let c = center { if fail.value { throw Boom() }; return [Self.offer("a")] }
        await c.refresh()
        fail.value = true
        await c.refresh()
        XCTAssertEqual(c.offer(for: .strip)?.id, "a")
    }

    func testSignedOutShowsNothingAndSkipsTheNetwork() async {
        let calls = Box(0)
        let c = center(signedIn: false) { calls.value += 1; return [Self.offer("a")] }
        await c.refresh()
        XCTAssertEqual(calls.value, 0)
        XCTAssertNil(c.offer(for: .strip))
    }

    func testAnOfferSwitchedOffInAdminStopsShowingOnTheNextRefresh() async {
        let list = Box([Self.offer("a")])
        let c = center { list.value }
        await c.refresh()
        XCTAssertNotNil(c.offer(for: .strip))
        list.value = []
        await c.refresh()
        XCTAssertNil(c.offer(for: .strip), "switching an offer off in admin must reach the app")
    }

    func testDismissHidesAndSurvivesARestart() async {
        let defaults = freshDefaults()
        let first = center(defaults: defaults) { [Self.offer("a")] }
        await first.refresh()
        first.dismiss(first.offer(for: .strip)!)
        XCTAssertNil(first.offer(for: .strip))

        let relaunched = center(defaults: defaults) { [Self.offer("a")] }
        await relaunched.refresh()
        XCTAssertNil(relaunched.offer(for: .strip))
    }

    func testNonDismissibleOfferCannotBeDismissed() async {
        let sticky = Self.offer("s", dismissible: false)
        let c = center { [sticky] }
        await c.refresh()
        c.dismiss(sticky)
        XCTAssertEqual(c.offer(for: .strip)?.id, "s")
    }

    func testNothingShowsWhileAMeetingIsRunning() async {
        let c = center(meeting: true) { [Self.offer("a")] }
        await c.refresh()
        XCTAssertNil(c.offer(for: .strip))
    }

    func testOpeningAnOfferLinkOnlyAcceptsOurOwnSite() {
        XCTAssertNil(PromoOfferCenter.linkToOpen(for: Self.offer("a")), "no link, nothing to open")
        XCTAssertNil(PromoOfferCenter.linkToOpen(for: Self.offer("b", url: "https://evil.com/")))
        XCTAssertEqual(PromoOfferCenter.linkToOpen(for: Self.offer("c", url: "https://meetingflowapp.com/pricing"))?.host,
                       "meetingflowapp.com")
    }
}
