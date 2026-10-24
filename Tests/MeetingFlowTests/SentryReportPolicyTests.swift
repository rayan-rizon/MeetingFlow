import XCTest
@testable import MeetingFlow

/// Sentry is for defects. These pin the line between "the app is broken" and
/// "the app is working on a bad day", using the exact errors the open issues
/// were made of (a cancelled stream, request timeouts, an expired session, a
/// missing offline model that reported 140 times in three minutes).
final class SentryReportPolicyTests: XCTestCase {

    private func urlError(_ code: Int) -> NSError {
        NSError(domain: NSURLErrorDomain, code: code, userInfo: [NSLocalizedDescriptionKey: "x"])
    }

    // MARK: - Expected conditions are not reported

    func testCancellationIsNotReported() {
        XCTAssertFalse(SentryReportPolicy.shouldReport(CancellationError()))
        XCTAssertFalse(SentryReportPolicy.shouldReport(urlError(NSURLErrorCancelled)))
    }

    func testConnectivityFailuresAreNotReported() {
        for code in [NSURLErrorTimedOut, NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost,
                     NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed] {
            XCTAssertFalse(SentryReportPolicy.shouldReport(urlError(code)), "NSURLError \(code)")
        }
        XCTAssertFalse(SentryReportPolicy.shouldReport(AppError.networkUnavailable))
        XCTAssertFalse(SentryReportPolicy.shouldReport(AppError.timeout(after: 10.28)))
        XCTAssertFalse(SentryReportPolicy.shouldReport(AppError.requestFailed(statusCode: 0, body: "The request timed out.")))
    }

    func testAccountAndDeviceStatesAreNotReported() {
        XCTAssertFalse(SentryReportPolicy.shouldReport(AppError.invalidAPIKey))
        XCTAssertFalse(SentryReportPolicy.shouldReport(AppError.audioInputUnavailable))
        XCTAssertFalse(SentryReportPolicy.shouldReport(AppError.audioPermissionDenied))
        XCTAssertFalse(SentryReportPolicy.shouldReport(AppError.planUpgradeRequired(message: nil)))
        XCTAssertFalse(SentryReportPolicy.shouldReport(AppError.emailVerificationRequired(message: nil)))
        XCTAssertFalse(SentryReportPolicy.shouldReport(AppError.rateLimitExceeded(retryAfter: 5)))
        XCTAssertFalse(SentryReportPolicy.shouldReport(SupabaseError.notAuthenticated))
        XCTAssertFalse(SentryReportPolicy.shouldReport(SupabaseError.noRefreshToken))
    }

    func testRecoverableOfflineModelStatesAreNotReported() {
        XCTAssertFalse(SentryReportPolicy.shouldReport(RecoveryError.modelUnavailable))
        XCTAssertFalse(SentryReportPolicy.shouldReport(RecoveryError.memory))
        XCTAssertFalse(SentryReportPolicy.shouldReport(RecoveryError.storage(requiredBytes: 1)))
        XCTAssertFalse(SentryReportPolicy.shouldReport(AppError.modelNotFound(name: "base.en")))
    }

    // MARK: - Defects still are

    func testRealDefectsAreStillReported() {
        XCTAssertTrue(SentryReportPolicy.shouldReport(AppError.apiResponseMalformed))
        XCTAssertTrue(SentryReportPolicy.shouldReport(AppError.requestFailed(statusCode: 500, body: "")))
        XCTAssertTrue(SentryReportPolicy.shouldReport(AppError.keychainAccessFailed(status: -25293)))
        XCTAssertTrue(SentryReportPolicy.shouldReport(AppError.cacheCorrupted))
        XCTAssertTrue(SentryReportPolicy.shouldReport(AppError.transcriptionFailed(reason: "decoder crashed")))
        XCTAssertTrue(SentryReportPolicy.shouldReport(urlError(NSURLErrorBadServerResponse)))
        XCTAssertTrue(SentryReportPolicy.shouldReport(NSError(domain: "MeetingFlowTests", code: 1)))
    }

    // MARK: - Throttle

    func testIdenticalFailuresInsideTheWindowCollapseToOneReport() throws {
        let throttle = SentryReportThrottle(window: 60)
        let start = Date(timeIntervalSince1970: 1_000)
        let error = AppError.cacheCorrupted

        XCTAssertEqual(throttle.admit(error, now: start), 0, "first report goes out with nothing suppressed")
        for second in 1...139 {
            XCTAssertNil(throttle.admit(error, now: start.addingTimeInterval(Double(second) * 0.3)))
        }
        let next = try XCTUnwrap(throttle.admit(error, now: start.addingTimeInterval(61)))
        XCTAssertEqual(next, 139, "the report after the window says how many copies it stands for")
    }

    func testDifferentFailuresAreNotCollapsed() {
        let throttle = SentryReportThrottle(window: 60)
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertNotNil(throttle.admit(AppError.cacheCorrupted, now: now))
        XCTAssertNotNil(throttle.admit(AppError.apiResponseMalformed, now: now))
        XCTAssertNotNil(throttle.admit(AppError.requestFailed(statusCode: 500, body: ""), now: now))
        XCTAssertNotNil(throttle.admit(AppError.requestFailed(statusCode: 502, body: ""), now: now),
                        "same case, different payload, is a different failure")
    }

    func testThrottleMemoryStaysBounded() {
        let throttle = SentryReportThrottle(window: 60, maxKeys: 8)
        let now = Date(timeIntervalSince1970: 1_000)
        for index in 0..<500 {
            _ = throttle.admit(AppError.requestFailed(statusCode: 500 + index, body: ""), now: now.addingTimeInterval(Double(index) * 0.01))
        }
        // The oldest keys were evicted, so the earliest failure is admitted again.
        XCTAssertNotNil(throttle.admit(AppError.requestFailed(statusCode: 500, body: ""), now: now.addingTimeInterval(6)))
    }
}
