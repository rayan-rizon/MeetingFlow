import XCTest
@testable import MeetingFlow

@MainActor
final class SharedAnswerControlDeliveryTests: XCTestCase {
    func testScreenshotRefinementKeepsTheOriginalImage() async throws {
        let billing = BillableSubscription()
        defer { billing.restore() }
        let context = ConversationContextManager.shared
        let saved = context.history
        defer { context.restoreHistory(saved) }
        context.clear()
        let transport = ScriptedAnswerTransport(generated: ["The chart points to the request bottleneck."],
            imageReply: "The chart points to the request bottleneck.")
        let manager = ResponseManager(transport: transport)
        manager.setupOnce()
        XCTAssertTrue(manager.askAboutImage("Explain this chart.", imageBase64: "AAAA"))
        await settle(manager)
        XCTAssertEqual(transport.count(.image), 1)
        let cooldown = SubscriptionService.shared.intentBubbleCooldownRemaining
        if cooldown > 0 { try await Task.sleep(for: .seconds(cooldown + 0.02)) }
        manager.generateIntentResponse(intent: .shorter)
        await settle(manager)
        XCTAssertEqual(transport.count(.image), 2, "a rewrite of a screenshot answer must see the same pixels")
        XCTAssertEqual(transport.requests.last?.imageBase64, "AAAA")
    }

    private func settle(_ manager: ResponseManager) async {
        let deadline = Date().addingTimeInterval(3)
        while manager.isGenerating || manager.isGeneratingIntent {
            guard Date() < deadline else { XCTFail("Answer task did not settle"); return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
