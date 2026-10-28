import XCTest
@testable import MeetingFlow

/// How a live meeting rides out a slow or failing provider: when an answer
/// stream may still switch model, how long a turn waits for Jev, and when a
/// spent reconnect burst tries again.
@MainActor
final class LiveFailureTimingTests: XCTestCase {

    // MARK: - Answer stream fallback

    func testFailureBeforeAnyTextSwitchesModelOnlyWhenRetriable() {
        XCTAssertEqual(GeminiAPIClient.streamFailureRoute(yieldedText: false, retriable: true), .retryOnFallback)
        XCTAssertEqual(GeminiAPIClient.streamFailureRoute(yieldedText: false, retriable: false), .fail)
    }

    func testFailureAfterTextIsShownNeverStartsASecondAnswer() {
        // The second model's answer would be appended to the first one's words.
        XCTAssertEqual(GeminiAPIClient.streamFailureRoute(yieldedText: true, retriable: true), .endUnclean)
        XCTAssertEqual(GeminiAPIClient.streamFailureRoute(yieldedText: true, retriable: false), .endUnclean)
    }

    func testDeliveryKeepsTheFirstTokenTime() {
        let delivery = GeminiStreamDelivery()
        XCTAssertFalse(delivery.yieldedText)
        delivery.recordToken(ttftMs: 1_200)
        delivery.recordToken(ttftMs: 1_900)
        XCTAssertTrue(delivery.yieldedText)
        XCTAssertEqual(delivery.ttftMs, 1_200)
    }

    func testUncleanShortPartialIsRecoveredRatherThanShown() {
        // What the consumer does with `.endUnclean`: a few words are not an
        // answer, so they go through cut-off recovery instead of being kept.
        XCTAssertFalse(ResponseStreamingPreviewPolicy.shouldAcceptCompletedStream(
            ResponseCompletedStream(fullText: "Sure, so the main", finishedCleanly: false)
        ))
    }

    // MARK: - Jev verdict budget

    func testColdFinalTurnKeepsTheColdStartBudget() {
        XCTAssertEqual(LiveTurnDecisionClient.requestTimeout(phase: .final, lastVerdictAt: nil), 6.5)
    }

    func testWarmFinalTurnUsesTheShorterBudget() {
        let now = Date()
        XCTAssertEqual(
            LiveTurnDecisionClient.requestTimeout(phase: .final, lastVerdictAt: now.addingTimeInterval(-30), now: now),
            4.5
        )
    }

    func testVerdictOlderThanTheWarmWindowCountsAsCold() {
        let now = Date()
        let stale = now.addingTimeInterval(-LiveTurnDecisionClient.warmWindow)
        XCTAssertEqual(LiveTurnDecisionClient.requestTimeout(phase: .final, lastVerdictAt: stale, now: now), 6.5)
    }

    func testWarmBudgetCoversTheWorstMeasuredAdmissionStall() {
        // 3.3s admission stall measured on the proxy, plus Jev itself.
        let now = Date()
        let warm = LiveTurnDecisionClient.requestTimeout(phase: .final, lastVerdictAt: now, now: now)
        XCTAssertGreaterThanOrEqual(warm, 4.3)
    }

    func testPartialTurnBudgetIsUnchanged() {
        XCTAssertEqual(LiveTurnDecisionClient.requestTimeout(phase: .partial, lastVerdictAt: nil), 2.5)
        XCTAssertEqual(LiveTurnDecisionClient.requestTimeout(phase: .partial, lastVerdictAt: Date()), 2.5)
    }

    // MARK: - Live lane give-up

    func testProviderOutageKeepsRetryingSlowly() {
        let giveUp = STTService.streamingGiveUp(isOnline: true, outOfCredits: false)
        XCTAssertEqual(giveUp.warning, STTService.streamingUnavailableWarning)
        XCTAssertEqual(giveUp.slowRetryDelay, STTService.streamingSlowReconnectDelay)
    }

    func testOfflineAndOutOfCreditsWaitForTheirOwnSignal() {
        // Network-back and top-up restart the lanes; a timer would only fail.
        let offline = STTService.streamingGiveUp(isOnline: false, outOfCredits: false)
        XCTAssertEqual(offline.warning, STTService.offlineWarning)
        XCTAssertNil(offline.slowRetryDelay)

        let credits = STTService.streamingGiveUp(isOnline: true, outOfCredits: true)
        XCTAssertEqual(credits.warning, STTService.creditsStoppedWarning)
        XCTAssertNil(credits.slowRetryDelay)

        XCTAssertEqual(STTService.streamingGiveUp(isOnline: false, outOfCredits: true).warning, STTService.offlineWarning)
    }

    func testSlowRetryIsSlowerThanTheBurst() {
        // One attempt a minute: a failed lane bills its one-second minimum at most.
        XCTAssertGreaterThanOrEqual(STTService.streamingSlowReconnectDelay, 30)
    }
}
