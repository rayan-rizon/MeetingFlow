import XCTest
@testable import MeetingFlow

@MainActor
final class FocusedAnswerEvidenceTests: XCTestCase {
    private var billing: BillableSubscription!
    private var savedReplyMode: Any?

    override func setUp() async throws {
        billing = BillableSubscription()
        savedReplyMode = UserDefaults.standard.object(forKey: ReplyMode.defaultsKey)
        UserDefaults.standard.set(ReplyMode.onRequest.rawValue, forKey: ReplyMode.defaultsKey)
        ProfileManager.shared.debugOverrideActiveProfile(UserProfile(meetingType: .interview))
        ConversationContextManager.shared.clear()
        let cooldown = SubscriptionService.shared.intentBubbleCooldownRemaining
        if cooldown > 0 { try await Task.sleep(for: .seconds(cooldown + 0.02)) }
    }

    override func tearDown() async throws {
        billing.restore()
        UserDefaults.standard.set(savedReplyMode, forKey: ReplyMode.defaultsKey)
        ProfileManager.shared.debugOverrideActiveProfile(nil)
        ConversationContextManager.shared.clear()
    }

    func testInterviewerPartialRetiresFocusedRewriteBeforeItsLateResult() async throws {
        try await checkRewrite(after: .transcriptionPartial("Actually, let me add something", confidence: 1, speaker: .interviewer), delivers: false)
    }

    func testCommittedInterviewerEvidenceRetiresRewriteWhenRoutingDoesNotAnswer() async throws {
        let continuation = ConversationTurn(speaker: .interviewer, text: "The service runs in another region as well.", confidence: 1)
        try await checkRewrite(after: .transcriptionFinal(continuation), delivers: false)
    }

    func testCandidateSpeechKeepsTheFocusedRewriteDeliverable() async throws {
        try await checkRewrite(after: .transcriptionPartial("Let me think about that", confidence: 1, speaker: .candidate), delivers: true)
    }

    func testEmptyInterviewerPartialKeepsTheFocusedRewriteDeliverable() async throws {
        try await checkRewrite(after: .transcriptionPartial("  ", confidence: 1, speaker: .interviewer), delivers: true)
    }

    private func checkRewrite(after event: AppEvent, delivers: Bool) async throws {
        let started = expectation(description: "Focused transport started")
        let gate = CompletionGate()
        let replacement = "I would pause the rollout, restore the last healthy version, and investigate the failed health checks."
        let transport = ScriptedAnswerTransport(generated: [replacement], beforeGenerate: {
            started.fulfill()
            // Deliberately finish even after cancellation: ownership must reject late results.
            await gate.wait()
        })
        let manager = ResponseManager(transport: transport)
        manager.setupOnce()
        let turn = ConversationTurn(speaker: .interviewer, text: "How would you handle failed deployment health checks?", confidence: 1)
        ConversationContextManager.shared.addTurn(turn)
        let original = AIResponse(text: "I would stop the deployment and roll back before investigating.", questionText: turn.text,
                                  model: AppConfig.primaryAIModel, confidence: 0.9)
        manager.replaceStateForTesting(currentResponse: original, responseHistory: [original], latestInterviewerTurn: turn)
        let completed = expectation(description: "Focused result delivery")
        completed.isInverted = !delivers
        let subscription = EventBus.shared.subscribe(filter: {
            if case .responseComplete = $0 { return true }; return false
        }) { _ in completed.fulfill() }
        defer { subscription.cancel() }

        manager.generateIntentResponse(intent: .shorter)
        await fulfillment(of: [started], timeout: 2)
        XCTAssertTrue(manager.isGeneratingIntent)
        EventBus.shared.publish(event)
        // Drain the event-bus hop and the manager's main-actor hop before releasing transport.
        let observed = expectation(description: "Transcript event observed")
        DispatchQueue.main.async { Task { @MainActor in observed.fulfill() } }
        await fulfillment(of: [observed], timeout: 2)
        await gate.release()
        await fulfillment(of: [completed], timeout: delivers ? 2 : 0.2)
        XCTAssertEqual(manager.currentResponse?.text, delivers ? replacement : original.text)
        XCTAssertEqual(manager.responseHistory.count, delivers ? 2 : 1)
        XCTAssertEqual(transport.count(.generate), 1)
        XCTAssertFalse(manager.isGeneratingIntent)
    }
}

private actor CompletionGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false
    func wait() async {
        if released { return }
        await withCheckedContinuation { continuation = $0 }
    }
    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}
