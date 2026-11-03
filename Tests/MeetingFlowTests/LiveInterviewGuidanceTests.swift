import XCTest
@testable import MeetingFlow

final class LiveAnswerControlTests: XCTestCase {
    func testLiveAnswerControlsExposeTheFiveFocusedActions() {
        XCTAssertEqual(
            InteractionIntent.available(for: .interview).map(\.rawValue),
            ["clarify", "shorter", "giveExample", "moreTechnical", "strongerResult"]
        )
        XCTAssertEqual(
            InteractionIntent.available(for: .interview).map(\.label),
            ["Ask back", "Shorter", "Add example", "More technical", "Stronger result"]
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

    func testAskBackQuestionsTheSpeakerOrAdmitsNothingIsMissing() {
        XCTAssertEqual(InteractionIntent.clarify.label, "Ask back")
        let instruction = InteractionIntent.clarify.promptInstruction
        XCTAssertTrue(instruction.contains("No question needed"))
        XCTAssertTrue(instruction.contains("the speaker"))
        XCTAssertTrue(InteractionIntent.clarify.systemInstructionOverride.contains("No question needed"))
    }

    func testCompactControlsUseReducedOutputBudgets() {
        XCTAssertEqual(InteractionIntent.shorter.outputTokenLimit, 220)
        XCTAssertEqual(InteractionIntent.clarify.outputTokenLimit, 128)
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

    func testBehavioralAnswerCoverageUsesACompactFrameworkWithoutProviderWork() {
        let snapshot = LiveInterviewGuidanceEngine.snapshot(
            for: [turn(.interviewer, "Tell me about a time you resolved a team conflict.")],
            candidateDraft: "On my team, I coordinated a discussion and reduced the support backlog by 30%."
        )

        XCTAssertEqual(snapshot.answerCoverage?.label, "ANSWER")
        XCTAssertEqual(snapshot.answerCoverage?.items.map(\.text), ["Context", "Action", "Result"])
        XCTAssertEqual(snapshot.answerCoverage?.items.map(\.isCovered), [true, true, true])
        XCTAssertNil(snapshot.clarification)
    }

    func testAmbiguousSystemDesignQuestionSuggestsAnAssumptionBeforeSpeech() {
        let snapshot = LiveInterviewGuidanceEngine.snapshot(for: [
            turn(.interviewer, "Design a notification system.")
        ])

        XCTAssertEqual(snapshot.clarification?.kind, .stateAssumption)
        XCTAssertEqual(snapshot.clarification?.prompt, "State scale before the design")
    }

    func testDeliveryCoachOnlyAppearsAfterEnoughSpeechAndPointsToMissingCoverage() {
        let draft = """
        I would begin with a versioned API so clients can evolve safely. For example, a mobile client can keep using v1 while the service introduces a small v2 endpoint. I would document the contract, validate requests at the boundary, keep response shapes predictable, and publish a migration window so teams can adopt the change without an outage.
        """
        let snapshot = LiveInterviewGuidanceEngine.snapshot(
            for: [turn(.interviewer, "How would you explain an API design trade-off?")],
            candidateDraft: draft
        )

        XCTAssertEqual(snapshot.delivery?.prompt, "Get to trade-off")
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
    override func tearDown() async throws {
        ConversationContextManager.shared.clear()
        try await super.tearDown()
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

        let prompt = manager.buildPrompt(for: interruption)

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
