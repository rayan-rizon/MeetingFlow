import XCTest
import MeetingFlowCore
@testable import MeetingFlow

@MainActor
final class AnswerLifecycleParityTests: XCTestCase {
    private struct Scenario: Decodable {
        let name: String
        let text: String
        let penalty: Float
        let spent: Bool
        let retry: String?
        let expected: String?
        let flags: [Bool]
    }

    func testMacOSRefinementContractSharedWithWindows() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let scenarios = try JSONDecoder().decode([Scenario].self,
            from: Data(contentsOf: root.appendingPathComponent("shared/test-fixtures/answer-lifecycle.json")))
        let turn = RefinementTurn(question: "When should we ship the migration?", expectedLanguage: "en",
            meetingType: .businessMeeting, utteranceIntent: .question, questionCategory: .technical, band: .short, minWords: 10)
        for scenario in scenarios {
            let lifecycle = AnswerLifecycle(), id = UUID()
            lifecycle.begin(id)
            if scenario.spent { _ = await lifecycle.retry(id) { "already spent" } }
            var flags: [Bool] = []
            let result = await lifecycle.refine(id, answer: assess(scenario.text, penalty: scenario.penalty), turn: turn,
                assess: { self.assess($0) }, requestRetry: {
                    flags = [$0.forceRelevance, $0.forcePlainLanguage, $0.forceTextCleanup, $0.forceContinuation, $0.forceFactAccuracy]
                    return scenario.retry
                })
            XCTAssertEqual(result?.text, scenario.expected, scenario.name)
            XCTAssertEqual(flags, scenario.flags, scenario.name)
        }
    }

    private func assess(_ text: String, penalty: Float = 0) -> RefinementAnswer {
        RefinementAnswer(text: text,
            quality: MeetingFlowCore.ResponseQualityScore(baseConfidence: 0.85, lengthAdherencePenalty: 0,
                fillerPenalty: 0, placeholderPenalty: 0, questionEchoPenalty: 0, substancePenalty: penalty,
                languageMismatchPenalty: 0, coherencePenalty: 0, truncationPenalty: 0),
            needsMoreDepth: false, hasProfileFactConflict: text.contains("59%"))
    }
}
