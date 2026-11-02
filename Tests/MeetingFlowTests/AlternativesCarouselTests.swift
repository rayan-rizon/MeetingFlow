import XCTest
@testable import MeetingFlow

/// The answer carousel: alternative answers to the answer on screen, which one shows, and the
/// request that produces them. These drive it through `ResponseManager` with a scripted
/// transport, so they hold before and after the carousel moved out of the manager.
@MainActor
final class AlternativesCarouselTests: XCTestCase {
    private static let question = "What do you do when a deploy starts failing health checks halfway through?"

    // The default reply band is Expanded, which sends back anything under about 150 words, so
    // each scripted alternative is as long as a real one, with its own angle and vocabulary.
    private static let communicationFirst = "My instinct is to protect people before I protect the deployment, so I would start by telling the team and the on-call channel exactly what I am seeing, even if it is only that health checks are failing on part of the fleet. Saying it early stops three people from debugging the same symptom separately and lets someone who knows the service better step in. While that message goes out, I would freeze the rollout so the blast radius stops growing, and I would check whether customers are actually affected or whether only the checks are red. If customers are affected, I roll back without debate, because a calm explanation can wait but a broken checkout cannot. If they are not, I have a little more room to look at what the failing hosts share, such as the region, the instance type or the configuration they received. Either way I would keep a running note of times and decisions in the channel, which makes the review afterwards honest and much shorter."

    private static let automationFirst = "I try to make this situation boring before it ever happens, so my answer starts with what the pipeline should do on its own. A deploy that fails its health checks should pause itself, stop shifting traffic and return to the previous version without waiting for a person to notice. If that safety net exists, my role is mostly to confirm that it worked, look at which check tripped, and decide whether the failure points at the release or at the environment. If it does not exist, then the real answer to your question is that I would stop and fix the pipeline right after the incident, because relying on someone being awake and watching a dashboard is not a plan. In the moment I would still halt the rollout by hand, restore the last good version, and keep the failing instances around long enough to inspect them. Then I would add a canary stage and an automatic rollback rule so the next bad release is caught by a small slice of traffic instead of by half the fleet."

    private var billing: BillableSubscription!

    override func setUp() async throws {
        billing = BillableSubscription()
        // The scripted answers are Expanded-band length: pin the profile they
        // assume, in memory only, instead of reading whatever is saved on disk.
        ProfileManager.shared.debugOverrideActiveProfile(UserProfile(meetingType: .interview, length: .comprehensive))
        await ResponseCache.shared.clearAll()
        ConversationContextManager.shared.clear()
    }

    override func tearDown() async throws {
        billing.restore()
        ProfileManager.shared.debugOverrideActiveProfile(nil)
        ConversationContextManager.shared.clear()
        await ResponseCache.shared.clearAll()
    }

    /// A manager that has already answered, with its transport, ready to be asked for alternatives.
    private func answeredManager(
        alternativesReply: String, answers: Int = 1
    ) async throws -> (ResponseManager, ScriptedAnswerTransport) {
        let stream: [AIStreamEvent] = [.token(ResponseTransportSeamTests.rollbackAnswer), .completed(cleanly: true, usage: nil, ttftMs: 80)]
        let transport = ScriptedAnswerTransport(streams: Array(repeating: stream, count: answers), generated: [alternativesReply])
        let manager = ResponseManager(transport: transport)
        manager.debugSetOnline(true)
        try await answer(manager, Self.question)
        return (manager, transport)
    }

    private func answer(_ manager: ResponseManager, _ question: String) async throws {
        let turn = ConversationTurn(speaker: .interviewer, text: question, confidence: 1)
        ConversationContextManager.shared.addTurn(turn)
        await manager.generateResponse(for: turn, explicitlyRequested: true)
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, manager.isGenerating || manager.currentResponse?.questionText != question {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(manager.currentResponse?.questionText, question, "error: \(manager.lastErrorMessage ?? "none")")
    }

    private func loadAlternatives(_ manager: ResponseManager) async throws {
        manager.loadAlternativesForCurrentResponse()
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, manager.isGeneratingAlternatives || (manager.alternatives.isEmpty && manager.alternativeErrorMessage == nil) {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    func testTwoDistinctAlternativesAreLoadedInTheBackground() async throws {
        let (manager, transport) = try await answeredManager(alternativesReply: "\(Self.communicationFirst)\n---\n\(Self.automationFirst)")

        try await loadAlternatives(manager)

        XCTAssertEqual(manager.alternatives.count, 2, "error: \(manager.alternativeErrorMessage ?? "none")")
        XCTAssertEqual(manager.selectedAlternativeIndex, 0, "the primary answer stays on screen")
        XCTAssertFalse(manager.isGeneratingAlternatives)
        XCTAssertNil(manager.alternativeErrorMessage)
        XCTAssertEqual(manager.alternativeRequestsThisSession, 1)
        let request = try XCTUnwrap(transport.requests.last { $0.kind == .generate })
        XCTAssertEqual(request.priority, .background, "alternatives yield to the answer someone is waiting on")
        XCTAssertEqual(request.model, AppConfig.alternativesModel)
        XCTAssertTrue(request.prompt.contains("Separate them with exactly three dashes"), String(request.prompt.suffix(200)))
    }

    func testTheCarouselWrapsInBothDirectionsAndShowsTheChosenAnswer() async throws {
        let (manager, _) = try await answeredManager(alternativesReply: "\(Self.communicationFirst)\n---\n\(Self.automationFirst)")
        try await loadAlternatives(manager)
        let primary = try XCTUnwrap(manager.responseHistory.last)
        XCTAssertEqual(manager.alternatives.count, 2)

        manager.cycleToNextAlternative()
        XCTAssertEqual(manager.selectedAlternativeIndex, 1)
        XCTAssertEqual(manager.currentResponse?.id, manager.alternatives[0].id)
        manager.cycleToNextAlternative()
        XCTAssertEqual(manager.selectedAlternativeIndex, 2)
        XCTAssertEqual(manager.currentResponse?.id, manager.alternatives[1].id)
        manager.cycleToNextAlternative()
        XCTAssertEqual(manager.selectedAlternativeIndex, 0, "after the last alternative it wraps to the primary")
        XCTAssertEqual(manager.currentResponse?.id, primary.id)

        manager.cycleToPreviousAlternative()
        XCTAssertEqual(manager.selectedAlternativeIndex, 2, "going back from the primary wraps to the last alternative")
        XCTAssertEqual(manager.currentResponse?.id, manager.alternatives[1].id)
    }

    func testAnAlternativeThatOnlyRepeatsThePrimaryIsNotOffered() async throws {
        let primary = ResponseTransportSeamTests.rollbackAnswer
        let (manager, _) = try await answeredManager(alternativesReply: "\(primary)\n---\n\(primary)")

        try await loadAlternatives(manager)

        XCTAssertTrue(manager.alternatives.isEmpty, "the user must not spend a credit to be shown their own answer")
        XCTAssertEqual(manager.alternativeErrorMessage, "No distinct alternatives available.")
        XCTAssertFalse(manager.isGeneratingAlternatives)
    }

    func testAPrimaryWithAFewWordsChangedIsNotOfferedAsAnAlternative() async throws {
        // Exact repeats are easy to drop; a reworded copy only goes if the primary joins the
        // overlap check the core already applies between alternatives.
        let reworded = ResponseTransportSeamTests.rollbackAnswer
            .replacingOccurrences(of: "stop the rollout immediately", with: "pause the rollout straight away")
            .replacingOccurrences(of: "Afterwards I would write", with: "Later I would write")
        XCTAssertNotEqual(reworded, ResponseTransportSeamTests.rollbackAnswer)
        let (manager, _) = try await answeredManager(alternativesReply: "\(reworded)\n---\n\(Self.automationFirst)")

        try await loadAlternatives(manager)

        XCTAssertEqual(manager.alternatives.count, 1, "only the genuinely different answer is offered: \(manager.alternatives.map { String($0.text.prefix(40)) })")
        XCTAssertTrue(manager.alternatives.first?.text.contains("make this situation boring") == true)
    }

    func testNothingIsRequestedWhileTheBillingGateIsClosed() async throws {
        let (manager, transport) = try await answeredManager(alternativesReply: "\(Self.communicationFirst)\n---\n\(Self.automationFirst)")
        billing.close()

        try await loadAlternatives(manager)

        XCTAssertTrue(manager.alternatives.isEmpty)
        XCTAssertNotNil(manager.alternativeErrorMessage, "the user is told why no variants appeared")
        XCTAssertEqual(transport.requests.filter { $0.kind == .generate }.count, 0, "the gate comes before the network")
        XCTAssertEqual(manager.alternativeRequestsThisSession, 0)
    }

    func testAskingTheNextQuestionClearsTheCarousel() async throws {
        let (manager, _) = try await answeredManager(
            alternativesReply: "\(Self.communicationFirst)\n---\n\(Self.automationFirst)", answers: 2)
        try await loadAlternatives(manager)
        manager.cycleToNextAlternative()
        XCTAssertEqual(manager.alternatives.count, 2)

        let next = ConversationTurn(speaker: .interviewer, text: "How would you explain that rollback to a customer?", confidence: 1)
        ConversationContextManager.shared.addTurn(next)
        await manager.generateResponse(for: next, explicitlyRequested: true)

        XCTAssertTrue(manager.alternatives.isEmpty, "variants of the last answer do not belong to the next one")
        XCTAssertEqual(manager.selectedAlternativeIndex, 0)
        XCTAssertFalse(manager.isGeneratingAlternatives)
        XCTAssertNil(manager.alternativeErrorMessage)
    }
}
