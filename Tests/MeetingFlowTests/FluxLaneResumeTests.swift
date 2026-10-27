import XCTest
@testable import MeetingFlow

/// A suspended lane wakes on speech and reopens through the relay, whose
/// admission was measured at up to 20s when the database stalled. The idle
/// audit used to count only from the last speech, so it closed such a lane
/// again before the provider answered and the sentence that woke it was lost.
final class FluxLaneResumeTests: XCTestCase {

    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000)

    func testLaneQuietPastThresholdIsIdle() {
        let now = t0.addingTimeInterval(AppConfig.fluxIdleSuspendSeconds + 1)
        XCTAssertTrue(STTService.fluxLaneIsIdle(now: now, lastSpeechAt: t0, liveSince: t0))
    }

    func testLaneThatJustWentLiveIsNotIdleEvenIfSpeechWasLongAgo() {
        // Spoke at t0, relay admitted the resume 18s later.
        let liveSince = t0.addingTimeInterval(18)
        XCTAssertFalse(STTService.fluxLaneIsIdle(now: liveSince.addingTimeInterval(2), lastSpeechAt: t0, liveSince: liveSince))
        XCTAssertTrue(STTService.fluxLaneIsIdle(
            now: liveSince.addingTimeInterval(AppConfig.fluxIdleSuspendSeconds),
            lastSpeechAt: t0,
            liveSince: liveSince
        ))
    }

    func testRecentSpeechKeepsLaneOpen() {
        let now = t0.addingTimeInterval(30)
        XCTAssertFalse(STTService.fluxLaneIsIdle(now: now, lastSpeechAt: now.addingTimeInterval(-3), liveSince: t0))
    }

    func testRetryBackoffCoversTheRelayOneStreamGuard() {
        // The relay refuses a second lease for ~10s while the previous one
        // finalizes; the linear backoff must outlast it before giving up.
        let waits = (1..<AppConfig.fluxResumeMaxAttempts).map { AppConfig.fluxResumeRetryDelaySeconds * Double($0) }
        XCTAssertGreaterThanOrEqual(waits.reduce(0, +), 10)
    }
}
