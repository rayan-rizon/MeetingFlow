import XCTest
@testable import MeetingFlow

/// A provider that goes silent before answering must be abandoned at the
/// model's first-token budget, not at the 6s URLSession request timeout, so the
/// fallback model starts early enough for a live meeting.
final class FirstResponseDeadlineTests: XCTestCase {

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() { lock.lock(); value = true; lock.unlock() }
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    }

    func testASilentProviderIsAbandonedAtTheDeadlineAsATimeout() async {
        let started = Date()
        do {
            _ = try await AIProxyClient.withFirstResponseDeadline(seconds: 0.2) {
                try await Task.sleep(for: .seconds(5))
                return "late"
            }
            XCTFail("a response after the deadline must not be returned")
        } catch {
            let ns = error as NSError
            // The existing fallback route keys on exactly this error.
            XCTAssertEqual(ns.domain, NSURLErrorDomain)
            XCTAssertEqual(ns.code, NSURLErrorTimedOut)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.5)
    }

    func testAResponseInsideTheDeadlineIsReturnedUntouched() async throws {
        let value = try await AIProxyClient.withFirstResponseDeadline(seconds: 2) { "on time" }
        XCTAssertEqual(value, "on time")
    }

    func testTheProvidersOwnErrorIsNotMaskedAsATimeout() async {
        struct Boom: Error {}
        do {
            _ = try await AIProxyClient.withFirstResponseDeadline(seconds: 2) { () async throws -> Int in throw Boom() }
            XCTFail("expected the operation's error")
        } catch {
            XCTAssertTrue(error is Boom)
        }
    }

    func testTheAbandonedRequestIsCancelledSoItStopsBilling() async {
        let cancelled = Flag()
        _ = try? await AIProxyClient.withFirstResponseDeadline(seconds: 0.1) {
            do { try await Task.sleep(for: .seconds(5)) } catch { cancelled.set(); throw error }
            return 0
        }
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(cancelled.isSet)
    }

    func testTheDeadlineIsTighterThanTheRequestTimeoutFloor() {
        // Request timeout is max(firstToken + 2, 6): the deadline must beat it.
        for model in [AIModel.gpt6Luna, .deepSeekV4Flash] {
            XCTAssertLessThan(AIProxyClient.firstTokenTimeoutSeconds(for: model), 6.0)
        }
    }
}
