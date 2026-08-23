import XCTest
@testable import MeetingFlow

final class LiveAnswerControlTests: XCTestCase {
    func testLiveAnswerControlsExposeTheFiveFocusedActions() {
        XCTAssertEqual(
            InteractionIntent.allCases.map(\.rawValue),
            ["shorter", "giveExample", "moreTechnical", "strongerResult", "clarify"]
        )
        XCTAssertEqual(
            InteractionIntent.allCases.map(\.label),
            ["Shorter", "Add example", "More technical", "Stronger result", "Clarify"]
        )
    }

    func testEveryControlInstructionPreservesGrounding() {
        for control in InteractionIntent.allCases {
            XCTAssertTrue(
                control.promptInstruction.localizedCaseInsensitiveContains("do not invent"),
                "\(control.rawValue) must explicitly prohibit invented evidence"
            )
        }
    }

    func testCompactControlsUseReducedOutputBudgets() {
        XCTAssertEqual(InteractionIntent.shorter.outputTokenLimit, 220)
        XCTAssertEqual(InteractionIntent.clarify.outputTokenLimit, 96)
        XCTAssertNil(InteractionIntent.moreTechnical.outputTokenLimit)
    }
}

final class LiveInterviewGuidanceEngineTests: XCTestCase {
    func testCandidateSpeechUpdatesTheActiveMultiPartChecklist() {
        let history = [
            turn(
                .interviewer,
                "How would you design the API, scale it globally, and explain the trade-offs?"
            ),
            turn(
                .candidate,
                "I would design a versioned REST API and explain the latency and consistency trade-offs."
            )
        ]

        let snapshot = LiveInterviewGuidanceEngine.snapshot(for: history)

        XCTAssertEqual(snapshot.checklistItems.map(\.text), [
            "Design the API",
            "Scale it globally",
            "Explain the trade-offs"
        ])
        XCTAssertEqual(snapshot.checklistItems.map(\.isCovered), [true, false, true])
    }

    func testInterruptionUsesThePriorCandidateExchange() {
        let snapshot = LiveInterviewGuidanceEngine.snapshot(for: [
            turn(.interviewer, "Tell me about the payment migration."),
            turn(.candidate, "I led a progressive migration away from the legacy gateway."),
            turn(.interviewer, "Let me stop you there—what was the measurable result?")
        ])

        XCTAssertEqual(snapshot.recovery?.mode, .interruptedFollowUp)
        XCTAssertEqual(snapshot.recovery?.label, "Bridge to follow-up")
        XCTAssertTrue(snapshot.recovery?.promptInstruction.contains("answer only the follow-up") == true)
    }

    func testLiveCandidateDraftUpdatesChecklistBeforeTurnCommit() {
        let history = [
            turn(.interviewer, "How would you design the API and explain the trade-offs?")
        ]

        let snapshot = LiveInterviewGuidanceEngine.snapshot(
            for: history,
            candidateDraft: "I would design a versioned REST API."
        )

        XCTAssertEqual(snapshot.checklistItems.map(\.isCovered), [true, false])
    }

    private func turn(_ speaker: SpeakerLabel, _ text: String) -> ConversationTurn {
        ConversationTurn(
            speaker: speaker,
            text: text,
            confidence: 0.95,
            utteranceIntent: speaker == .interviewer ? .question : .statement,
            transcriptSource: speaker == .interviewer ? .systemAudio : .microphone
        )
    }
}

@MainActor
final class FollowUpRecoveryPromptTests: XCTestCase {
    override func tearDown() {
        ConversationContextManager.shared.clear()
        super.tearDown()
    }

    func testPrimaryPromptReceivesInterruptionRecoveryInstruction() {
        let manager = ConversationContextManager.shared
        manager.clear()
        manager.addTurn(turn(.interviewer, "Tell me about the payment migration."))
        manager.addTurn(turn(.candidate, "I led a progressive rollout away from the legacy gateway."))
        let interruption = turn(.interviewer, "Let me stop you there—what was the measurable result?")
        manager.addTurn(interruption)
        let policy = AdaptiveResponsePolicy.resolve(
            for: interruption,
            profile: ProfileManager.shared.activeProfile
        )

        let prompt = manager.buildPrompt(for: interruption, policy: policy)

        XCTAssertTrue(prompt.contains("FOLLOW-UP RECOVERY:"))
        XCTAssertTrue(prompt.contains("answer only the follow-up"))
        XCTAssertTrue(prompt.contains("Do not restart the earlier story"))
    }

    private func turn(_ speaker: SpeakerLabel, _ text: String) -> ConversationTurn {
        ConversationTurn(
            speaker: speaker,
            text: text,
            confidence: 0.95,
            utteranceIntent: speaker == .interviewer ? .question : .statement,
            transcriptSource: speaker == .interviewer ? .systemAudio : .microphone
        )
    }
}
