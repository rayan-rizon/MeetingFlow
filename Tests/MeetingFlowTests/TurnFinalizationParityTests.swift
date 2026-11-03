import Foundation
import XCTest
@testable import MeetingFlow

@MainActor
final class TurnFinalizationParityTests: XCTestCase {
    private struct Scenario: Decodable {
        let name: String, text: String
        let steps: [Step]
    }
    private struct Step: Decodable {
        let at: Double, pending: Int
        let speech: Bool, detectorOnly: Bool, attribution: Bool
        let expected: String, text: String
    }

    func testSameFinalizationTimelinesAsWindows() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let cases = try JSONDecoder().decode([Scenario].self, from: Data(contentsOf: root.appendingPathComponent("shared/test-fixtures/turn-finalization.json")))
        for scenario in cases {
            let turn = TurnFinalization()
            turn.appendConfirmedText(scenario.text)
            for step in scenario.steps {
                let (state, text) = apply(step, to: turn)
                XCTAssertEqual(state, step.expected, scenario.name)
                XCTAssertEqual(text, step.text, scenario.name)
            }
        }
    }
    private func apply(_ step: Step, to turn: TurnFinalization) -> (String, String) {
        let blocks = step.speech && !(step.detectorOnly && turn.hasConfirmedText)
        let decision = turn.requestCommit(.init(isSpeechActive: blocks, pendingFinalCount: step.pending,
            hasConfirmedText: turn.hasConfirmedText), now: Date(timeIntervalSince1970: step.at), attribution: { elapsed in
            guard step.attribution else { return nil }
            return .init(systemAudioEnabled: true, hasSpeakerOverride: false, micClearlyDominant: false,
                systemSpeechActive: false, systemFinalPending: true, systemTranscribing: true,
                recentSystemActivity: true, elapsed: elapsed)
        })
        let state: String
        let text: String
        switch decision {
        case .waitForSpeechToSettle: state = "wait"; text = turn.confirmedText
        case .holdForSpeakerWords: state = "hold"; text = turn.confirmedText
        case .discardEmptySegment: state = "empty"; text = turn.confirmedText
        case .commit: state = "commit"; text = turn.drainConfirmedText()
        }
        return (state, text)
    }

}
