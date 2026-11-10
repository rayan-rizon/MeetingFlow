import XCTest
@testable import MeetingFlow

@MainActor
final class AnswerStreamRecoveryParityTests: XCTestCase {
    private struct Scenario: Decodable {
        let name: String
        let text: String
        let clean: Bool
        let timeout: Bool
        let degenerate: Bool
        let ordinary: String?
        let retry: String?
        let expected: String?
        let ordinaryCalls: Int
        let retryCalls: Int
        /// Words of the text reached the screen (text the user is reading is committed).
        let shown: Bool?
        /// The band minimum the scenario assumes; Windows is handed the same number.
        let minWords: Int?
    }

    func testRecoveryContractSharedWithWindows() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let scenarios = try JSONDecoder().decode([Scenario].self,
            from: Data(contentsOf: root.appendingPathComponent("shared/test-fixtures/answer-stream-recovery.json")))
        let policy = AdaptiveResponsePolicy.resolve(
            for: ConversationTurn(speaker: .interviewer, text: "Tell me about the migration.", confidence: 1),
            profile: UserProfile(length: .concise))
        for scenario in scenarios {
            let lifecycle = AnswerLifecycle(), id = UUID()
            lifecycle.begin(id)
            var ordinaryCalls = 0, retryCalls = 0
            if let minWords = scenario.minWords {
                XCTAssertEqual(policy.minWords, minWords, "\(scenario.name): the fixture assumes this band")
            }
            let result = try await lifecycle.recover(id,
                state: .init(fullText: scenario.text, finishedCleanly: scenario.clean,
                    streamTimedOut: scenario.timeout, streamDegenerate: scenario.degenerate, usage: nil, ttftMs: nil,
                    previewShown: scenario.shown ?? false),
                policy: policy,
                regenerate: { ordinaryCalls += 1; return scenario.ordinary },
                requestRetry: { retryCalls += 1; return scenario.retry })
            XCTAssertEqual(result?.fullText, scenario.expected, scenario.name)
            XCTAssertEqual(ordinaryCalls, scenario.ordinaryCalls, scenario.name)
            XCTAssertEqual(retryCalls, scenario.retryCalls, scenario.name)
            if scenario.retryCalls > 0 {
                let duplicate = await lifecycle.retry(id) { XCTFail("recovery must spend the shared retry"); return "duplicate" }
                XCTAssertNil(duplicate, scenario.name)
            }
        }
    }
}
