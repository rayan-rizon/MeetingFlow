import XCTest
@testable import MeetingFlow

final class SystemPromptCacheTests: XCTestCase {
    func testStoreAndInvalidateRoundTripsOnlyForMatchingPrompt() async {
        let cache = SystemPromptCache.shared
        await cache.invalidate()

        await cache.store(name: "cached-content-1", for: "system prompt", profileHash: 42)

        let hit = await cache.getIfValid(for: "system prompt", profileHash: 42)
        let staleProfile = await cache.getIfValid(for: "system prompt", profileHash: 43)
        let stalePrompt = await cache.getIfValid(for: "different prompt", profileHash: 42)
        XCTAssertEqual(hit, "cached-content-1")
        XCTAssertNil(staleProfile)
        XCTAssertNil(stalePrompt)

        await cache.invalidate()
        let afterInvalidation = await cache.getIfValid(for: "system prompt", profileHash: 42)
        XCTAssertNil(afterInvalidation)
    }
}

@MainActor
final class ConversationContextSummaryRegressionTests: XCTestCase {

    override func tearDown() {
        ConversationContextManager.shared.clear()
        super.tearDown()
    }

    func testBuildPromptUsesEarlierConversationSummaryWhenHistoryOverflows() {
        let manager = ConversationContextManager.shared
        manager.clear()

        for index in 0..<(AppConfig.maxHistoryTurns + 4) {
            let speaker: SpeakerLabel = index.isMultiple(of: 2) ? .interviewer : .candidate
            manager.addTurn(
                ConversationTurn(
                    speaker: speaker,
                    text: "Turn \(index) covered a distinct architecture scenario with trade-off set \(index)",
                    timestamp: Date(timeIntervalSince1970: Double(index * 10)),
                    confidence: 0.95,
                    questionCategory: .technical
                )
            )
        }

        let prompt = manager.buildPrompt(for: "What trade-offs mattered most?")

        XCTAssertTrue(prompt.contains("=== Earlier Conversation Summary ==="))
        XCTAssertTrue(prompt.contains("Earlier topics: technical."))
        XCTAssertTrue(prompt.contains("Turn 0 covered a distinct architecture scenario"))
        XCTAssertTrue(prompt.contains("What trade-offs mattered most?"))
    }
}
