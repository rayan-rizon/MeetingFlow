import XCTest
@testable import MeetingFlow

/// The answer pipeline reaches the model only through `AnswerTransport`, so a scripted
/// transport can stand in for the network and the whole flow (route, prompt, stream,
/// recover, validate, deliver) runs without a live request.
///
/// Before the seam the only proof that a cut-off stream was recovered, or that a failed
/// one showed the right message, was a live debug route against the real proxy.
final class ScriptedAnswerTransport: AnswerTransport, @unchecked Sendable {
    struct Request {
        enum Kind { case stream, generate, image }
        let kind: Kind
        let prompt: String
        let systemInstruction: String?
        let model: AIModel
        var priority: AIProxyClient.RequestPriority? = nil
        var maxOutputTokens: Int? = nil
        var useAdaptiveModel: Bool? = nil
        var imageBase64: String? = nil
    }

    private let lock = NSLock()
    private var recorded: [Request] = []
    private var streamScripts: [[AIStreamEvent]]
    private var generateScripts: [String]
    private let imageReply: String
    /// When given, each image request plays the next reply (the last one repeats).
    private var imageReplies: [String]
    private let streamError: Error?
    private let generateError: Error?
    private let beforeStream: (@Sendable () async -> Void)?
    private let beforeGenerate: (@Sendable () async -> Void)?

    /// Each `stream` call plays the next script (the last one repeats); likewise `generate`.
    /// A `streamError` makes every stream fail and a `generateError` every completion; an
    /// `imageReply` is what an image request answers.
    init(
        streams: [[AIStreamEvent]] = [],
        generated: [String] = [],
        imageReply: String = "A diagram of two services behind a queue.",
        imageReplies: [String] = [],
        streamError: Error? = nil,
        generateError: Error? = nil,
        beforeStream: (@Sendable () async -> Void)? = nil,
        beforeGenerate: (@Sendable () async -> Void)? = nil
    ) {
        streamScripts = streams
        generateScripts = generated
        self.imageReply = imageReply
        self.imageReplies = imageReplies
        self.streamError = streamError
        self.generateError = generateError
        self.beforeStream = beforeStream
        self.beforeGenerate = beforeGenerate
    }

    var requests: [Request] { lock.withLock { recorded } }
    func count(_ kind: Request.Kind) -> Int { requests.filter { $0.kind == kind }.count }
    /// Ordinary requests someone is waiting on; background ones (alternatives) are not part of the answer.
    var interactiveGenerations: Int { requests.filter { $0.kind == .generate && $0.priority == .interactive }.count }

    /// One line per request, for assertion messages.
    var summary: String {
        requests.map { request in
            let priority = request.priority.map { "\($0)" } ?? "-"
            // Retries append their reason at the end, so show the tail of an ordinary request.
            let shown = request.kind == .generate ? request.prompt.suffix(300) : request.prompt.prefix(80)
            return "\(request.kind)/\(priority): \(shown.replacingOccurrences(of: "\n", with: " "))"
        }.joined(separator: " | ")
    }

    func stream(
        prompt: String, systemInstruction: String?, model: AIModel, temperature: Double,
        maxOutputTokens: Int?, topP: Double?, topK: Int?, useAdaptiveModel: Bool?
    ) async -> AsyncThrowingStream<AIStreamEvent, Error> {
        let events: [AIStreamEvent] = lock.withLock {
            recorded.append(Request(
                kind: .stream, prompt: prompt, systemInstruction: systemInstruction, model: model,
                maxOutputTokens: maxOutputTokens, useAdaptiveModel: useAdaptiveModel))
            return streamScripts.count > 1 ? streamScripts.removeFirst() : (streamScripts.first ?? [])
        }
        let failure = streamError
        await beforeStream?()
        return AsyncThrowingStream { continuation in
            for event in events { continuation.yield(event) }
            continuation.finish(throwing: failure)
        }
    }

    func generate(
        prompt: String, systemInstruction: String?, model: AIModel, temperature: Double,
        maxOutputTokens: Int?, priority: AIProxyClient.RequestPriority
    ) async throws -> AIGenerationResult {
        let text: String = lock.withLock {
            recorded.append(Request(
                kind: .generate, prompt: prompt, systemInstruction: systemInstruction, model: model,
                priority: priority, maxOutputTokens: maxOutputTokens))
            return generateScripts.count > 1 ? generateScripts.removeFirst() : (generateScripts.first ?? "")
        }
        await beforeGenerate?()
        if let generateError { throw generateError }
        return AIGenerationResult(text: text, usage: nil, ttftMs: nil)
    }

    func generateWithImage(
        prompt: String, imageBase64: String, systemInstruction: String?,
        temperature: Double, maxOutputTokens: Int?
    ) async throws -> String {
        lock.withLock {
            recorded.append(Request(
                kind: .image, prompt: prompt, systemInstruction: systemInstruction, model: AppConfig.primaryAIModel,
                maxOutputTokens: maxOutputTokens, imageBase64: imageBase64))
        }
        return lock.withLock {
            imageReplies.count > 1 ? imageReplies.removeFirst() : (imageReplies.first ?? imageReply)
        }
    }
}

@MainActor
final class ResponseTransportSeamTests: XCTestCase {
    private var savedPlan: PlanRow?
    private var savedUsage: UsageSummaryRow?
    private var savedSubscription: UserSubscriptionResponse?
    private var savedPendingCredits = 0.0

    // The default reply length is the expanded band (300-520 words). A shorter scripted answer
    // would be sent back for a second try, which is real behaviour but not what these tests
    // are about, so the scripted answers are as long as a real one. They repeat the question's
    // own words, as the relevance check expects, and quote no figures.
    private static let cacheAnswer: [String] = [
        "To invalidate a distributed cache across regions, I would start by making invalidation a property of the key instead of a delete operation, so every cache key carries a version number and a write simply moves readers onto the next version without chasing down old copies. "
            + "Each region keeps its own cache close to its own users, because a cross-region round trip on every read would throw away the latency we added the cache to save in the first place, and it would couple regions that should fail independently. "
            + "When data changes, the owning service publishes an invalidation event to a durable stream that every region subscribes to, and each region applies the event to its own cache at its own pace, which keeps a slow or partitioned region from blocking everyone else. ",
        "Because events can be duplicated, delayed or reordered, applying them has to be idempotent, so each event carries the new version and a region only moves forward, never backward, and a late duplicate becomes a harmless no-op instead of resurrecting stale data. "
            + "On top of the events I would give every entry a time to live, chosen from how costly staleness is for that data, so that a lost event or a bug in the pipeline can only leave stale data around for a bounded and known amount of time. "
            + "For data where stale reads are not acceptable, such as permissions or anything that touches money, I would skip the cache for the critical read or confirm the version against the source of truth before acting on what the cache returned. ",
        "To avoid a stampede when a hot key is invalidated, I would let one request per region rebuild the value while the others briefly keep serving the previous version, and I would add a little random jitter to expiry times so entries do not all expire together. "
            + "I would also measure the whole thing, tracking hit rate, the lag between a write and its invalidation reaching each region, and the number of stale reads we catch, because a cache that nobody monitors drifts quietly until a customer notices. "
            + "Finally, I would test the failure modes on purpose, by dropping events, partitioning a region and replaying old messages in staging, so that we know how the system behaves when the network misbehaves before production teaches us the same lesson.",
    ]

    static let rollbackAnswer = [
        "When a deploy starts failing health checks halfway through, my first move is to stop the rollout immediately so that no more machines receive the bad version, and to make sure the traffic is still flowing to the instances that are healthy. ",
        "I would then roll back the batch that failed to the last known good version, because restoring service for customers matters more than working out the cause while errors are still being served. ",
        "Once things are stable, I would compare a failing host with a healthy one, looking at the configuration, the environment variables, the dependencies it can reach, and what changed in the release, since most failed health checks come from a bad config or a missing dependency. ",
        "I would read the health check logs and the application logs side by side, because the health check often only tells you that something is wrong while the application log tells you what. ",
        "If the cause is a defect in the code, I prefer to revert the change and ship the fix separately, rather than patching forward under pressure, unless the fix is tiny and well understood and I can test it quickly. ",
        "When we resume, I would roll out in much smaller steps, for example a single machine first and then a small percentage of the fleet, and I would watch the health checks and error rates after each step before continuing. ",
        "I would also tell the team and any affected stakeholders early, with a short and plain description of what is known, what is being done and when the next update will come, so that nobody has to ask. ",
        "Afterwards I would write a short blameless review, covering what failed, how we noticed, and which check or automated test would have caught the problem before the deploy started. ",
        "The lasting improvement is usually to make the pipeline stop itself, by adding automatic rollback on failed health checks and a canary stage, so a bad release never gets halfway through again without a human having to notice. ",
        "That way the same failure costs minutes instead of an incident, and the people involved spend their time improving the system rather than firefighting.",
    ].joined()

    override func setUp() async throws {
        let service = SubscriptionService.shared
        savedPlan = service.currentPlan
        savedUsage = service.usageSummary
        savedSubscription = service.subscription
        savedPendingCredits = service.pendingLocalCredits
        makeBillable(service)
        // The scripted answers are Expanded-band length: pin the profile they
        // assume, in memory only, instead of reading whatever is saved on disk.
        ProfileManager.shared.debugOverrideActiveProfile(UserProfile(meetingType: .interview, length: .comprehensive))
        await ResponseCache.shared.clearAll()
        ConversationContextManager.shared.clear()
    }

    override func tearDown() async throws {
        let service = SubscriptionService.shared
        service.currentPlan = savedPlan
        service.usageSummary = savedUsage
        service.subscription = savedSubscription
        service.pendingLocalCredits = savedPendingCredits
        ProfileManager.shared.debugOverrideActiveProfile(nil)
        ConversationContextManager.shared.clear()
        await ResponseCache.shared.clearAll()
    }

    /// The billing gate is the one singleton the flow insists on; an unlimited plan opens it.
    private func makeBillable(_ service: SubscriptionService) {
        service.currentPlan = PlanRow(
            id: "premium", name: "Premium", price_usd_cents: 0, price_bdt_cents: 0,
            credit_limit: -1, usage_limit_minutes: -1, max_rpm: 240,
            allowed_models: AIModel.allCases.map(\.rawValue), max_languages: 999,
            max_history_sessions: 999, features: ["premium": true],
            stripe_price_id_usd: nil, stripe_price_id_bdt: nil,
            stripe_price_id_usd_annual: nil, stripe_price_id_bdt_annual: nil, sort_order: 3
        )
        service.subscription = UserSubscriptionResponse(
            plan_id: "premium", status: "active", current_period_end: nil,
            current_period_start: nil, cancel_at_period_end: false
        )
        let usage = #"{"total_minutes":0,"total_credits":0,"total_requests":0,"period_start":"2026-03-01T00:00:00Z"}"#
        service.usageSummary = try? JSONDecoder().decode(UsageSummaryRow.self, from: Data(usage.utf8))
        service.pendingLocalCredits = 0
    }

    private func ask(_ manager: ResponseManager, _ question: String) async {
        let turn = ConversationTurn(speaker: .interviewer, text: question, confidence: 1)
        ConversationContextManager.shared.addTurn(turn)
        await manager.generateResponse(for: turn, explicitlyRequested: true)
    }

    private func settle(_ manager: ResponseManager, timeout: TimeInterval = 10) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !manager.isGenerating, manager.currentResponse != nil || manager.lastErrorMessage != nil { return }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    func testACleanStreamIsDeliveredWithoutAnyOrdinaryRequest() async throws {
        let question = "How would you invalidate a distributed cache across regions?"
        let transport = ScriptedAnswerTransport(streams: [
            Self.cacheAnswer.map { .token($0) } + [.completed(cleanly: true, usage: nil, ttftMs: 120)],
        ])
        let manager = ResponseManager(transport: transport)

        await ask(manager, question)
        await settle(manager)

        let delivered = try XCTUnwrap(manager.currentResponse, "error: \(manager.lastErrorMessage ?? "none")")
        XCTAssertTrue(delivered.text.contains("publishes an invalidation event"), delivered.text)
        // The scripted answer (~420 words) is longer than Long's 220-word budget, so it is
        // delivered up to a sentence boundary inside the budget, never mid-sentence.
        XCTAssertLessThanOrEqual(delivered.text.split(whereSeparator: \.isWhitespace).count, 225, delivered.text)
        XCTAssertTrue(delivered.text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("."), delivered.text)
        XCTAssertEqual(delivered.questionText, question)
        XCTAssertEqual(transport.count(.stream), 1)
        XCTAssertEqual(transport.interactiveGenerations, 0, "a complete stream needs no second request: \(transport.summary)")
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertTrue(request.prompt.contains(question), "the model must be asked the question that was heard")
        XCTAssertFalse((request.systemInstruction ?? "").isEmpty, "the system instruction comes from the shared core")
    }

    func testNewSpeakerConstraintWhileStreamingWithholdsTheOldAnswerWithoutPaidRecovery() async {
        let transport = ScriptedAnswerTransport(streams: [
            [.token(Self.cacheAnswer.joined()), .completed(cleanly: true, usage: nil, ttftMs: 120)],
        ], beforeStream: {
            await MainActor.run {
                _ = ConversationContextManager.shared.addTurn(ConversationTurn(speaker: .interviewer,
                    text: "The deployment must work without any external connection.",
                    timestamp: Date().addingTimeInterval(1), confidence: 1))
            }
        })
        let manager = ResponseManager(transport: transport)
        await ask(manager, "How would you invalidate a distributed cache across regions?")
        let deadline = Date().addingTimeInterval(3)
        while transport.count(.stream) == 0, Date() < deadline { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(manager.currentResponse)
        XCTAssertFalse(manager.isGenerating)
        XCTAssertTrue(manager.streamingText.isEmpty)
        XCTAssertEqual(transport.count(.stream), 1)
        XCTAssertEqual(transport.interactiveGenerations, 0)
    }

    func testCandidateSpeakingWhileStreamingKeepsTheAnswer() async throws {
        let transport = ScriptedAnswerTransport(streams: [
            [.token(Self.cacheAnswer.joined()), .completed(cleanly: true, usage: nil, ttftMs: 120)],
        ], beforeStream: {
            await MainActor.run {
                _ = ConversationContextManager.shared.addTurn(ConversationTurn(speaker: .candidate,
                    text: "I would begin by considering invalidation events.",
                    timestamp: Date().addingTimeInterval(1), confidence: 1))
            }
        })
        let manager = ResponseManager(transport: transport)
        await ask(manager, "How would you invalidate a distributed cache across regions?")
        await settle(manager)
        XCTAssertNotNil(manager.currentResponse)
        XCTAssertEqual(transport.count(.stream), 1)
    }

    func testACutOffStreamIsRecoveredWithOneOrdinaryRequest() async throws {
        let question = "What do you do when a deploy starts failing health checks halfway through?"
        let transport = ScriptedAnswerTransport(
            streams: [[
                .token("When a deploy starts failing health checks halfway through, my first move is to stop the rollout and then "),
                .completed(cleanly: false, usage: nil, ttftMs: 90),
            ]],
            generated: [Self.rollbackAnswer]
        )
        let manager = ResponseManager(transport: transport)

        await ask(manager, question)
        await settle(manager)

        let delivered = try XCTUnwrap(manager.currentResponse, "error: \(manager.lastErrorMessage ?? "none")")
        XCTAssertTrue(delivered.text.contains("roll back the batch that failed"), "the recovered answer is the one shown: \(delivered.text)")
        XCTAssertFalse(delivered.text.hasSuffix("and then"), "the cut-off fragment must not be what the user reads")
        XCTAssertEqual(transport.count(.stream), 1)
        XCTAssertEqual(transport.interactiveGenerations, 1, "one recovery request, not a retry loop: \(transport.summary)")
        // Recovery re-asks the original prompt. A quality retry wraps it in extra instructions, so a
        // different prompt here would mean the cut-off path was skipped and something else answered.
        let streamed = try XCTUnwrap(transport.requests.first { $0.kind == .stream })
        let recovery = try XCTUnwrap(transport.requests.first { $0.kind == .generate })
        XCTAssertEqual(recovery.prompt, streamed.prompt, "cut-off recovery asks the question again as it was first asked")
    }

    func testAStreamThatCannotBeRecoveredShowsTheFailureNotAFragment() async throws {
        let question = "How do you decide between a queue and a database table for background jobs?"
        let transport = ScriptedAnswerTransport(
            streams: [[
                .token("It depends on whether "),
                .completed(cleanly: false, usage: nil, ttftMs: 90),
            ]],
            generated: ["It depends on"]
        )
        let manager = ResponseManager(transport: transport)

        await ask(manager, question)
        await settle(manager)

        XCTAssertNil(manager.currentResponse, "a fragment is not an answer")
        XCTAssertTrue(
            manager.lastErrorMessage?.contains("The AI response ended before a reliable answer was available.") == true,
            "the banner says why there is no answer: \(manager.lastErrorMessage ?? "none")"
        )
        XCTAssertGreaterThanOrEqual(transport.count(.generate), 1, "recovery was attempted before giving up")
    }

    // MARK: Shown text is committed

    /// A shown answer that only fails a style gate (here: too shallow for the band) is
    /// the answer. Before, it earned a second billed request and was replaced a few
    /// seconds after the user started reading it.
    func testAShownAnswerFailingOnlyAStyleGateMakesExactlyOneModelRequest() async throws {
        let reply = "I would version every cache key and apply invalidation events region by region."
        let transport = ScriptedAnswerTransport(
            streams: [[.token(reply), .completed(cleanly: true, usage: nil, ttftMs: 80)]],
            generated: [Self.cacheAnswer.joined()])
        let manager = ResponseManager(transport: transport)

        await ask(manager, "How would you invalidate a distributed cache across regions?")
        await settle(manager)

        let delivered = try XCTUnwrap(manager.currentResponse, "error: \(manager.lastErrorMessage ?? "none")")
        XCTAssertTrue(delivered.text.contains(reply), "the words the user was reading are the answer: \(delivered.text)")
        XCTAssertEqual(transport.requests.count, 1, "the stream is the only request: \(transport.summary)")
    }

    /// A stream that stalls after whole sentences keeps them. Before, it was thrown away
    /// for a second, non-streamed answer.
    func testAShownStreamCutOffAfterWholeSentencesIsTrimmedNotRegenerated() async throws {
        let whole = Self.cacheAnswer[0]
        let transport = ScriptedAnswerTransport(
            streams: [[.token(whole + "Because events can be duplicated and then"), .completed(cleanly: false, usage: nil, ttftMs: 80)]],
            generated: [Self.cacheAnswer.joined()])
        let manager = ResponseManager(transport: transport)

        await ask(manager, "How would you invalidate a distributed cache across regions?")
        await settle(manager)

        let delivered = try XCTUnwrap(manager.currentResponse, "error: \(manager.lastErrorMessage ?? "none")")
        XCTAssertTrue(delivered.text.hasSuffix("."), delivered.text)
        XCTAssertFalse(delivered.text.contains("duplicated and then"), delivered.text)
        XCTAssertTrue(delivered.text.contains("publishes an invalidation event"), delivered.text)
        XCTAssertEqual(transport.requests.count, 1, "no recovery request: \(transport.summary)")
    }

    /// C: a correct short reply to small talk used to fail the depth check and be retried.
    func testAShownSmallTalkReplyIsNotRetriedForBeingShort() async throws {
        let transport = ScriptedAnswerTransport(
            streams: [[.token("Nothing big, just resting. You?"), .completed(cleanly: true, usage: nil, ttftMs: 80)]],
            generated: [Self.cacheAnswer.joined()])
        let manager = ResponseManager(transport: transport)

        await ask(manager, "So what are you planning to do this coming weekend, anything fun?")
        await settle(manager)

        let delivered = try XCTUnwrap(manager.currentResponse, "error: \(manager.lastErrorMessage ?? "none")")
        XCTAssertTrue(delivered.text.contains("Nothing big, just resting. You?"), delivered.text)
        XCTAssertEqual(transport.requests.count, 1, "\(transport.summary)")
    }

    /// A spoken answer about an API failure says "failed" and "API" in one sentence. The
    /// output sanitizer used to cut such a line from "failed" onward, so the answer the
    /// user was about to say ended after "When a request".
    func testASpokenSentenceAboutAFailedAPICallIsDeliveredWhole() async throws {
        let sentence = "When a request failed on the payment API, I added idempotent retries with backoff so a duplicate charge could never happen."
        let reply = sentence + " I also put a circuit breaker in front of the provider and alerted on the error rate, so the team heard about trouble before customers did."
        let transport = ScriptedAnswerTransport(
            streams: [[.token(reply), .completed(cleanly: true, usage: nil, ttftMs: 90)]],
            generated: [reply])
        let manager = ResponseManager(transport: transport)

        await ask(manager, "Tell me about a time a request failed on your payment API and how you handled it.")
        await settle(manager)

        let delivered = try XCTUnwrap(manager.currentResponse, "error: \(manager.lastErrorMessage ?? "none")")
        XCTAssertTrue(delivered.text.contains(sentence), delivered.text)
        XCTAssertEqual(transport.requests.count, 1, "\(transport.summary)")
    }

    /// "Actually," opens real spoken answers; as the whole reply it is not a leaked
    /// self-correction and must not be erased.
    func testAnAnswerThatOpensWithActuallyIsNotErased() async throws {
        let reply = "Actually, we moved that service to a queue last quarter, which took the slow database write off the request path and made the p99 far more predictable."
        let transport = ScriptedAnswerTransport(
            streams: [[.token(reply), .completed(cleanly: true, usage: nil, ttftMs: 90)]],
            generated: [reply])
        let manager = ResponseManager(transport: transport)

        await ask(manager, "How did you reduce latency on the checkout service?")
        await settle(manager)

        let delivered = try XCTUnwrap(manager.currentResponse, "error: \(manager.lastErrorMessage ?? "none")")
        XCTAssertTrue(delivered.text.contains("we moved that service to a queue"), delivered.text)
    }

    func testTheManagerReachesTheModelOnlyThroughTheSeam() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for file in ["ResponseManager.swift", "ResponseQualityRetryCoordinator.swift"] {
            let source = try String(contentsOf: root.appendingPathComponent("Sources/MeetingFlow/Services/Response/\(file)"), encoding: .utf8)
            let code = source.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            let leaks = code.filter { $0.contains("AIProxyClient") }
            XCTAssertTrue(leaks.isEmpty, "\(file) names the concrete client, which a scripted transport cannot replace: \(leaks)")
        }
    }
}
