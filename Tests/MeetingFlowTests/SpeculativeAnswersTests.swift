import XCTest
@testable import MeetingFlow

/// The early answer: while the other person is still finishing a question, the manager may start
/// answering on a cheaper model and keep the result in case the finished question means the same
/// thing. These drive it with a scripted model, so the bets it places and what it does with them
/// are plain assertions.
@MainActor
final class SpeculativeAnswersTests: XCTestCase {
    @MainActor
    private final class ScenarioState {
        var context = LiveTurnDecisionContext.empty
        var decisions = 0
    }
    private let question = "Can you walk me through how you would design a rate limiter for a public API that serves millions of users?"

    private var billing: BillableSubscription!
    private var savedReplyMode: Any?

    override func setUp() async throws {
        billing = BillableSubscription()
        savedReplyMode = UserDefaults.standard.object(forKey: ReplyMode.defaultsKey)
        // These scenarios exercise automatic speculation, regardless of the
        // real user's saved "Only when I ask" preference.
        UserDefaults.standard.set(ReplyMode.questions.rawValue, forKey: ReplyMode.defaultsKey)
    }

    override func tearDown() async throws {
        billing.restore()
        UserDefaults.standard.set(savedReplyMode, forKey: ReplyMode.defaultsKey)
    }

    private func make(reply: String = ResponseTransportSeamTests.rollbackAnswer) -> (SpeculativeAnswers, ScriptedAnswerTransport) {
        let transport = ScriptedAnswerTransport(generated: [reply])
        let speculation = SpeculativeAnswers(
            transport: transport,
            environment: .init(
                decisionContext: { .empty },
                systemInstruction: { "SYSTEM" },
                prompt: { turn in "PROMPT: \(turn.text)" },
                allowsSpeculation: { true }
            )
        )
        return (speculation, transport)
    }

    private func finalPolicy(for text: String) -> AdaptiveResponsePolicy {
        let profile = ProfileManager.shared.activeProfile
        let turn = ConversationTurn(
            speaker: .interviewer, text: text, confidence: 0.6,
            detectedLanguage: SpokenLanguageDetector.detect(text, fallback: profile.interviewLanguage),
            questionCategory: QuestionClassifier.shared.analyze(text).category, utteranceIntent: .question)
        return AdaptiveResponsePolicy.resolve(for: turn, profile: profile)
    }

    private func waitForAnswer(_ speculation: SpeculativeAnswers) async {
        let deadline = Date().addingTimeInterval(5)
        while !speculation.hasReadyAnswer, Date() < deadline { try? await Task.sleep(nanoseconds: 20_000_000) }
    }

    // MARK: - Placing the bet

    func testUnfinishedQuestionSpendsOnlyOneSemanticEligibilityCheck() async {
        let state = ScenarioState()
        let transport = ScriptedAnswerTransport()
        let speculation = SpeculativeAnswers(transport: transport, environment: .init(
            decisionContext: { .empty }, systemInstruction: { "SYSTEM" }, prompt: { $0.text },
            decidePartial: { _, _, _ in
                state.decisions += 1
                return LiveTurnDecision(route: .wait, confidence: 1, category: nil, categoryConfidence: nil, model: "scripted")
            }, allowsSpeculation: { true }))
        let fragment = "Can you explain how you would approach the design of a new system with"
        speculation.consider(partial: fragment, isGenerating: false, isOnline: true)
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(state.decisions, 1)
        speculation.consider(partial: fragment + " additional constraints for every user", isGenerating: false, isOnline: true)
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(state.decisions, 1, "Growing partials must not repeatedly pay for semantic routing")
        XCTAssertTrue(transport.requests.isEmpty)
        speculation.stopEligibilityCheck()
        speculation.consider(partial: fragment, isGenerating: false, isOnline: true)
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(state.decisions, 2, "A subsequent provider turn gets its own bounded allowance")
    }

    func testAQuestionInProgressIsAnsweredEarlyOnTheCheaperModelWithoutBlockingTheLiveAnswer() async throws {
        let (speculation, transport) = make()

        speculation.consider(partial: question, isGenerating: false, isOnline: true)
        await waitForAnswer(speculation)

        XCTAssertEqual(transport.count(.generate), 1)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.model, AppConfig.fallbackAIModel, "a bet is never placed on the expensive model")
        XCTAssertEqual(request.priority, .background, "it must yield to the answer someone is waiting on")
    }

    func testOnlyOneBetIsPlacedPerUnfinishedQuestion() async {
        let (speculation, transport) = make()

        speculation.consider(partial: question, isGenerating: false, isOnline: true)
        await waitForAnswer(speculation)
        // The next recognition revision of the same question arrives while the bet stands.
        speculation.consider(partial: question, isGenerating: false, isOnline: true)
        try? await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(transport.count(.generate), 1)
    }

    func testNothingIsStartedWhenAnAnswerIsAlreadyBeingWrittenOrTheDeviceIsOffline() async {
        let (speculation, transport) = make()

        speculation.consider(partial: question, isGenerating: true, isOnline: true)
        speculation.consider(partial: question, isGenerating: false, isOnline: false)
        try? await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertTrue(transport.requests.isEmpty)
        XCTAssertFalse(speculation.hasReadyAnswer)
    }

    func testAShortPartialIsTooLittleToBetOn() async {
        let (speculation, transport) = make()

        speculation.consider(partial: "How would you design a rate limiter?", isGenerating: false, isOnline: true)
        try? await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testAStatementInProgressIsNotAnswered() async {
        let (speculation, transport) = make()

        speculation.consider(
            partial: "We moved the whole billing system over to the new platform last quarter and it went quite smoothly for everyone.",
            isGenerating: false, isOnline: true)
        try? await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertTrue(transport.requests.isEmpty, "a statement is not a question, so there is nothing to answer early")
    }

    // MARK: - Cashing it in

    func testChangedScenarioDoesNotReuseAnAnswerToTheSameQuestion() async {
        let state = ScenarioState()
        let transport = ScriptedAnswerTransport(generated: [ResponseTransportSeamTests.rollbackAnswer])
        let speculation = SpeculativeAnswers(transport: transport, environment: .init(
            decisionContext: { state.context }, systemInstruction: { "SYSTEM" }, prompt: { $0.text }))
        speculation.consider(partial: question, isGenerating: false, isOnline: true)
        await waitForAnswer(speculation)
        XCTAssertTrue(speculation.hasReadyAnswer)
        state.context = LiveTurnDecisionContext(recentTurns: [.init(speaker: "other", text: "The design must operate offline.")], meetingType: "general")
        XCTAssertNil(speculation.consume(for: question, policy: finalPolicy(for: question)))
        XCTAssertEqual(transport.count(.generate), 1, "Invalidating evidence must not launch another background request")
    }

    func testTheFinishedQuestionReusesTheEarlyAnswerAndTheBetIsSpent() async {
        let (speculation, _) = make()
        speculation.consider(partial: question, isGenerating: false, isOnline: true)
        await waitForAnswer(speculation)

        let reused = speculation.consume(for: question, policy: finalPolicy(for: question))

        XCTAssertEqual(reused, ResponseTransportSeamTests.rollbackAnswer)
        XCTAssertFalse(speculation.hasReadyAnswer, "an answer is reused at most once")
        XCTAssertNil(speculation.consume(for: question, policy: finalPolicy(for: question)))
    }

    func testAFinishedQuestionThatMeansSomethingElseDoesNotReuseIt() async {
        let (speculation, _) = make()
        speculation.consider(partial: question, isGenerating: false, isOnline: true)
        await waitForAnswer(speculation)

        let other = "Tell me about the last time a production incident taught you something about your own team."
        XCTAssertNil(speculation.consume(for: other, policy: finalPolicy(for: other)))
        XCTAssertFalse(speculation.hasReadyAnswer, "a miss is spent too")
    }

    func testAnAnswerThatIsStillBeingWrittenWhenTheQuestionEndsIsAbandoned() async {
        let (speculation, transport) = make()
        speculation.consider(partial: question, isGenerating: false, isOnline: true)

        XCTAssertNil(speculation.consume(for: question, policy: finalPolicy(for: question)))
        try? await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertFalse(speculation.hasReadyAnswer, "a late arrival must not be kept for the next question")
        _ = transport
    }

    func testDiscardingForgetsTheAnswerAndAllowsANewBet() async {
        let (speculation, transport) = make()
        speculation.consider(partial: question, isGenerating: false, isOnline: true)
        await waitForAnswer(speculation)

        speculation.discard()
        XCTAssertFalse(speculation.hasReadyAnswer)

        speculation.consider(partial: question, isGenerating: false, isOnline: true)
        await waitForAnswer(speculation)
        XCTAssertEqual(transport.count(.generate), 2)
    }

    func testAFailedBetCostsNothingAndLeavesNoAnswer() async {
        let transport = ScriptedAnswerTransport(generateError: AppError.requestFailed(statusCode: 500, body: "upstream"))
        let speculation = SpeculativeAnswers(
            transport: transport,
            environment: .init(decisionContext: { .empty }, systemInstruction: { "S" }, prompt: { _ in "P" }))

        speculation.consider(partial: question, isGenerating: false, isOnline: true)
        try? await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertFalse(speculation.hasReadyAnswer)
        XCTAssertNil(speculation.consume(for: question, policy: finalPolicy(for: question)))
    }
}
