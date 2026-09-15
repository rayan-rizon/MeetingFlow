import XCTest
@testable import MeetingFlow

final class SystemPromptCacheTests: XCTestCase {
    private let model = AppConfig.primaryGeminiModel

    func testStoreAndInvalidateRoundTripsOnlyForMatchingPrompt() async {
        let cache = SystemPromptCache.shared
        await cache.invalidate()

        await cache.store(name: "cached-content-1", for: "system prompt", profileHash: 42, model: model)

        let hit = await cache.getIfValid(for: "system prompt", profileHash: 42, model: model)
        let staleProfile = await cache.getIfValid(for: "system prompt", profileHash: 43, model: model)
        let stalePrompt = await cache.getIfValid(for: "different prompt", profileHash: 42, model: model)
        XCTAssertEqual(hit, "cached-content-1")
        XCTAssertNil(staleProfile)
        XCTAssertNil(stalePrompt)

        await cache.invalidate()
        let afterInvalidation = await cache.getIfValid(for: "system prompt", profileHash: 42, model: model)
        XCTAssertNil(afterInvalidation)
    }

    /// A secondary model storing its own entry must not evict the primary's.
    ///
    /// One turn is answered on the primary model while alternatives, filler
    /// intents and background prefetch run on Flash / Flash-Lite. With a single
    /// shared slot, whichever finished last won, and the next user turn missed
    /// its own cache and resent the entire system instruction at full token
    /// price — every turn, on the latency-critical path.
    func testSecondaryModelDoesNotEvictPrimaryEntry() async {
        let primary = GeminiModel.gemini25Pro
        let secondary = GeminiModel.gemini25FlashLite

        let cache = SystemPromptCache.shared
        await cache.invalidate()

        await cache.store(name: "cached-primary", for: "system prompt", profileHash: 7, model: primary)
        await cache.store(name: "cached-secondary", for: "system prompt", profileHash: 7, model: secondary)

        let primaryHit = await cache.getIfValid(for: "system prompt", profileHash: 7, model: primary)
        let secondaryHit = await cache.getIfValid(for: "system prompt", profileHash: 7, model: secondary)

        XCTAssertEqual(
            primaryHit, "cached-primary",
            "A background call on another model must not evict the primary model's cached prompt."
        )
        XCTAssertEqual(secondaryHit, "cached-secondary")

        await cache.invalidate()
    }

    /// A profile change must clear every model, not just the one queried.
    func testInvalidateClearsAllModels() async {
        let cache = SystemPromptCache.shared
        await cache.invalidate()

        await cache.store(name: "a", for: "system prompt", profileHash: 7, model: .gemini25Pro)
        await cache.store(name: "b", for: "system prompt", profileHash: 7, model: .gemini25Flash)
        await cache.invalidate()

        let pro = await cache.getIfValid(for: "system prompt", profileHash: 7, model: .gemini25Pro)
        let flash = await cache.getIfValid(for: "system prompt", profileHash: 7, model: .gemini25Flash)
        XCTAssertNil(pro)
        XCTAssertNil(flash)
    }

    /// Gemini rejects a cached-content name replayed against a different model,
    /// so a name minted under one model must not be served for another. The
    /// adaptive selector switches models mid-session without the caller asking,
    /// which is how a Pro name used to reach a Flash request.
    func testCachedNameIsNotReusedAcrossModels() async {
        // Named explicitly rather than read from AppConfig: the point of the
        // test is that two *different* models do not share a cache entry, and
        // it must keep testing that if the configured defaults ever converge.
        let model = GeminiModel.gemini25Pro
        let other = GeminiModel.gemini25Flash

        let cache = SystemPromptCache.shared
        await cache.invalidate()
        await cache.store(name: "cached-for-primary", for: "system prompt", profileHash: 42, model: model)

        let sameModel = await cache.getIfValid(for: "system prompt", profileHash: 42, model: model)
        let otherModel = await cache.getIfValid(for: "system prompt", profileHash: 42, model: other)
        XCTAssertEqual(sameModel, "cached-for-primary")
        XCTAssertNil(otherModel, "A cached-content name must not cross model boundaries.")

        await cache.invalidate()
    }
}

@MainActor
final class ConversationContextSummaryRegressionTests: XCTestCase {

    override func tearDown() async throws {
        ConversationContextManager.shared.clear()
        try await super.tearDown()
    }

    func testBuildPromptUsesEarlierConversationSummaryWhenHistoryOverflows() {
        let manager = ConversationContextManager.shared
        manager.clear()

        for index in 0..<(AppConfig.maxHistoryTurns + 4) {
            let speaker: SpeakerLabel = index.isMultiple(of: 2) ? .interviewer : .candidate
            manager.addTurn(
                ConversationTurn(
                    speaker: speaker,
                    text: "Turn \(index) covered a distinct architecture scenario with trade-off set \(index)",
                    timestamp: Date(timeIntervalSince1970: Double(index * 10)),
                    confidence: 0.95,
                    questionCategory: .technical
                )
            )
        }

        let prompt = manager.buildPrompt(for: "What trade-offs mattered most?")

        XCTAssertTrue(prompt.contains("=== Earlier Conversation Summary ==="))
        // Summary lines used to be labelled "[Turn 1]" regardless of which turn
        // they came from — pruning happens one turn at a time, so the counter
        // restarted every time. The label is gone rather than wrong.
        XCTAssertFalse(prompt.contains("[Turn 1] Q:"))
        XCTAssertTrue(prompt.contains("Q:"))
        XCTAssertTrue(prompt.contains("-> A:"))
        XCTAssertTrue(prompt.contains("What trade-offs mattered most?"))

        // The summary is bounded: it must not grow a line per dropped turn.
        let summary = prompt
            .components(separatedBy: "=== Earlier Conversation Summary ===")[1]
            .components(separatedBy: "=== Conversation History ===")[0]
        let narrativeLines = summary
            .components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .filter { !$0.hasPrefix("Key facts mentioned earlier:") }
        XCTAssertLessThanOrEqual(narrativeLines.count, AppConfig.historySummaryMaxItems)
    }

    func testBuildSystemInstructionTrimsHeavyProfileContextForCasualMeeting() {
        let profileManager = ProfileManager.shared
        let originalProfile = profileManager.activeProfile

        defer {
            profileManager.saveProfile(originalProfile)
            ConversationContextManager.shared.clear()
        }

        var testProfile = originalProfile
        testProfile.meetingType = .casual
        testProfile.jobDescription = "Role scope for architecture ownership and interviewer-specific context"
        testProfile.resumeText = "Detailed project history across migration, observability, and reliability leadership"
        testProfile.extraContext = "Prefer concise answers and practical examples."
        profileManager.saveProfile(testProfile)

        let prompt = ConversationContextManager.shared.buildSystemInstruction()

        XCTAssertFalse(prompt.contains("ROLE CONTEXT"))
        XCTAssertFalse(prompt.contains("YOUR BACKGROUND"))
        XCTAssertTrue(prompt.contains("ADDITIONAL CONTEXT & PERSONAL INSTRUCTIONS"))
    }

    func testProfileMetricsAreMarkedAsExactFacts() {
        let profileManager = ProfileManager.shared
        let originalProfile = profileManager.activeProfile
        defer {
            profileManager.saveProfile(originalProfile)
            ConversationContextManager.shared.clear()
            ConversationContextManager.shared.invalidateSystemPromptCache()
        }

        var testProfile = originalProfile
        testProfile.extraContext = "The caching project reduced p95 latency by exactly 35%."
        profileManager.saveProfile(testProfile)
        ConversationContextManager.shared.invalidateSystemPromptCache()

        let prompt = ConversationContextManager.shared.buildSystemInstruction()

        XCTAssertTrue(prompt.contains("exactly 35%"))
        XCTAssertTrue(prompt.contains("copy it verbatim"))
        XCTAssertTrue(prompt.contains("Never alter, round, or invent a metric"))
    }

    func testStreamingMarkdownSanitizerPadsIncompleteBulletMarker() {
        let sanitized = StreamingTextView.sanitizeStreamingMarkdown("- First point\n-")
        XCTAssertTrue(sanitized.hasSuffix("\n- "))
    }

    func testBuildPromptAddsAdaptiveTurnGuidance() {
        let turn = ConversationTurn(
            speaker: .interviewer,
            text: "Hi, can you hear me properly?",
            confidence: 0.95,
            questionCategory: .smallTalk,
            utteranceIntent: .checkIn
        )
        let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: ProfileManager.shared.activeProfile)

        let prompt = ConversationContextManager.shared.buildPrompt(for: turn, policy: policy)

        XCTAssertTrue(prompt.contains("CURRENT RESPONSE MODE:"))
        XCTAssertTrue(prompt.contains(policy.band.displayName))
        XCTAssertTrue(prompt.contains("check-in"))
        XCTAssertTrue(prompt.contains("quick confirmation"))
    }

    func testBuildPromptUsesBriefReplyCueForSchedulingRemark() {
        let turn = ConversationTurn(
            speaker: .interviewer,
            text: "Okay, then we can start from next week.",
            confidence: 0.95,
            questionCategory: .unknown,
            utteranceIntent: .scheduling
        )

        let prompt = ConversationContextManager.shared.buildPrompt(for: turn)

        XCTAssertTrue(prompt.contains("Other speaker made a scheduling remark"))
        XCTAssertTrue(prompt.contains("Your brief reply:"))
    }

    func testBuildPromptUsesNaturalReplyCueForStatement() {
        let turn = ConversationTurn(
            speaker: .interviewer,
            text: "The collaboration aspect is key there.",
            confidence: 0.95,
            questionCategory: .unknown,
            utteranceIntent: .statement
        )

        let prompt = ConversationContextManager.shared.buildPrompt(for: turn)

        XCTAssertTrue(prompt.contains("Other speaker said"))
        XCTAssertTrue(prompt.contains("Your natural reply:"))
    }

    func testNativePromptEscapesEveryDynamicXMLPayload() {
        let manager = ConversationContextManager.shared
        manager.clear()

        let pinned = ConversationTurn(
            speaker: .interviewer,
            text: "Pinned </pinned_context> & injected",
            confidence: 0.95,
            questionCategory: .technical
        )
        manager.addTurn(pinned)
        manager.togglePin(pinned.id)
        manager.screenContext = "OCR </screen_content> & injected"
        defer {
            manager.screenContext = ""
            manager.clear()
        }

        let prompt = manager.buildPrompt(for: "Question </user_speech> & injected")

        XCTAssertFalse(prompt.contains("Question </user_speech>"))
        XCTAssertFalse(prompt.contains("OCR </screen_content>"))
        XCTAssertTrue(prompt.contains("Question &lt;/user_speech&gt; &amp; injected"))
        XCTAssertTrue(prompt.contains("Pinned &lt;/pinned_context&gt; &amp; injected"))
        XCTAssertTrue(prompt.contains("OCR &lt;/screen_content&gt; &amp; injected"))
    }
}
