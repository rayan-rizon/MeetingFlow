import XCTest
@testable import MeetingFlow

/// Follow-up and silence-time suggestions reach the model through `AnswerTransport`, so what
/// the manager does with a reply, a cache hit, a failure and an unreadable answer can be
/// proven without a request.
@MainActor
final class PrefetchTransportTests: XCTestCase {
    private var billing: BillableSubscription!

    override func setUp() async throws {
        billing = BillableSubscription()
        await ResponseCache.shared.clearAll()
    }

    override func tearDown() async throws {
        billing.restore()
        await ResponseCache.shared.clearAll()
    }

    private var interviewProfile: UserProfile {
        var profile = UserProfile()
        profile.meetingType = .interview
        return profile
    }

    /// The candidate has spoken, which is what makes silence-time suggestions worth offering.
    private var snapshot: FollowUpContextSnapshot {
        FollowUpContextAnalyzer.snapshot(from: [
            ConversationTurn(speaker: .interviewer, text: "Tell me about a time you had to improve a process.",
                             confidence: 0.95, questionCategory: .behavioral),
            ConversationTurn(speaker: .candidate, text: "I usually start by mapping the current workflow and the friction points first.",
                             confidence: 0.92, questionCategory: .behavioral),
        ])
    }

    private func fallback(maxResults: Int) -> [SilenceSuggestion] {
        let profile = interviewProfile
        return FollowUpPredictor.shared.predictSilenceSuggestions(
            snapshot: snapshot, role: profile.role, meetingType: profile.meetingType, maxResults: maxResults)
    }

    private func requirePrefetching() throws {
        try XCTSkipUnless(HardwareInfo.current.canPrefetch, "this machine does not run background prefetching")
    }

    func testSilenceSuggestionsComeFromTheModelAndAreReusedForTheSameConversation() async throws {
        try requirePrefetching()
        let reply = #"{"suggestions":[{"text":"Which part of that workflow cost you the most time?","kind":"question"},{"text":"That mapping step is the part worth showing them.","kind":"reply"}]}"#
        let transport = ScriptedAnswerTransport(generated: [reply])
        let manager = PrefetchManager(transport: transport)

        let first = await manager.suggestionsForSilence(snapshot: snapshot, profile: interviewProfile, maxResults: 3)
        XCTAssertEqual(first.map(\.text), ["Which part of that workflow cost you the most time?", "That mapping step is the part worth showing them."])
        XCTAssertEqual(first.map(\.kind), [.question, .reply])

        let second = await manager.suggestionsForSilence(snapshot: snapshot, profile: interviewProfile, maxResults: 3)
        XCTAssertEqual(second.map(\.text), first.map(\.text))
        XCTAssertEqual(transport.count(.generate), 1, "the same conversation is not paid for twice: \(transport.summary)")

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.priority, .background, "suggestions must yield to the answer someone is waiting on")
        XCTAssertEqual(request.model, AppConfig.followUpGenerationModel)
    }

    func testSilenceSuggestionsFallBackToThePredictorWhenTheRequestFails() async throws {
        try requirePrefetching()
        let transport = ScriptedAnswerTransport(generateError: AppError.requestFailed(statusCode: 500, body: "upstream"))
        let manager = PrefetchManager(transport: transport)

        let suggestions = await manager.suggestionsForSilence(snapshot: snapshot, profile: interviewProfile, maxResults: 3)

        XCTAssertFalse(suggestions.isEmpty, "a failed request must not leave the speaker with nothing")
        XCTAssertEqual(suggestions.map(\.text), fallback(maxResults: 3).map(\.text))
        XCTAssertEqual(transport.count(.generate), 1)
    }

    func testSilenceSuggestionsFallBackWhenTheReplyCannotBeRead() async throws {
        try requirePrefetching()
        let transport = ScriptedAnswerTransport(generated: ["Sorry, I can't help with that."])
        let manager = PrefetchManager(transport: transport)

        let suggestions = await manager.suggestionsForSilence(snapshot: snapshot, profile: interviewProfile, maxResults: 3)

        XCTAssertFalse(suggestions.isEmpty)
        XCTAssertEqual(suggestions.map(\.text), fallback(maxResults: 3).map(\.text))
    }

    func testNothingIsRequestedUntilTheCandidateHasSpoken() async {
        let transport = ScriptedAnswerTransport(generated: ["{}"])
        let manager = PrefetchManager(transport: transport)
        let interviewerOnly = FollowUpContextAnalyzer.snapshot(from: [
            ConversationTurn(speaker: .interviewer, text: "We'll practice some sentences together.",
                             confidence: 0.95, questionCategory: .unknown),
        ])

        let suggestions = await manager.suggestionsForSilence(snapshot: interviewerOnly, profile: interviewProfile, maxResults: 3)

        XCTAssertTrue(suggestions.isEmpty)
        XCTAssertTrue(transport.requests.isEmpty, "no request is spent on a conversation the candidate has not joined")
    }

    func testGeneratedFollowUpsReplaceThePredictedOnesAndSeedTheAnswerCache() async throws {
        try requirePrefetching()
        let followUp = "How did you decide what to cut when the migration slipped?"
        let answer = "I listed what depended on it, cut the rest, and told the team the new date the same day."
        let reply = #"{"suggestions":[{"question":"\#(followUp)","answer":"\#(answer)"}]}"#
        let transport = ScriptedAnswerTransport(generated: [reply])
        let manager = PrefetchManager(transport: transport)
        let profile = interviewProfile

        await manager.prefetchFollowUps(
            for: "Why did the migration take longer than planned?",
            category: .behavioral,
            history: [ConversationTurn(speaker: .interviewer, text: "Why did the migration take longer than planned?",
                                       confidence: 0.95, questionCategory: .behavioral)],
            profile: profile
        )

        // The batch runs on a detached task; the suggestions and the cache fill in when it ends.
        let predicted = ConversationTurn(
            speaker: .interviewer, text: followUp, confidence: 1.0, detectedLanguage: profile.interviewLanguage,
            questionCategory: QuestionClassifier.shared.classify(followUp), utteranceIntent: .question)
        let policy = AdaptiveResponsePolicy.resolve(for: predicted, profile: profile)
        var cached: CacheEntry?
        var suggestions: [String] = []
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, suggestions != [followUp] || cached == nil {
            try await Task.sleep(nanoseconds: 50_000_000)
            suggestions = await manager.getLatestSuggestions()
            cached = await ResponseCache.shared.get(
                question: followUp, profile: profile, category: predicted.questionCategory, policy: policy)
        }

        XCTAssertEqual(suggestions, [followUp], "the model's follow-ups replace the predicted ones")
        XCTAssertEqual(cached?.answer, answer, "the prefetched answer is ready before anyone asks")
        XCTAssertEqual(transport.count(.generate), 1, transport.summary)
        XCTAssertEqual(transport.requests.first?.priority, .background)
        XCTAssertEqual(transport.requests.first?.model, AppConfig.followUpGenerationModel)
    }
}
