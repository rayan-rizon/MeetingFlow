import XCTest
@testable import MeetingFlow

/// Comprehensive E2E test suite for AI response quality evaluation.
/// Tests ~120 scenarios across roles, settings, conversation handling, context, and edge cases.
/// Exports a single consolidated report for external LLM evaluation.
///
/// Run with: `make test-comprehensive`
@MainActor
final class ComprehensiveAIEvaluationTests: XCTestCase {

    var testHarness: ResponseTestHarness!
    var exportDirectory: URL!

    // Cross-method accumulators (static so they persist across test methods)
    static var allDimensions: [String: [ResponseTestResult]] = [:]
    static var conversationThreads: [(name: String, results: [ResponseTestResult])] = []
    static var testStartTime: Date = Date()

    private static var cacheCleared = false
    private static var signedIn = false

    /// Skipped unless RUN_LIVE_API_TESTS=1 — this suite calls the live

    /// provider, and without the gate a bare `swift test` waits on it forever.

    override func setUpWithError() throws {

        try LiveAPITestGate.skipUnlessEnabled()

        try super.setUpWithError()

    }


    override func setUp() async throws {
        try await super.setUp()
        // Force Flash 2.0 for final comprehensive evaluation as requested.
        UserDefaults.standard.set(GeminiModel.gemini2Flash.rawValue, forKey: "selectedModel")
        
        testHarness = ResponseTestHarness(responseManager: ResponseManager.shared, minRequestIntervalSeconds: 2.0)

        // Clear response cache ONCE so prompt changes are evaluated with fresh API calls
        if !Self.cacheCleared {
            let cacheExpectation = XCTestExpectation(description: "Clear cache")
            Task {
                await ResponseCache.shared.clearAll()
                cacheExpectation.fulfill()
            }
            await fulfillment(of: [cacheExpectation], timeout: 30)
            Self.cacheCleared = true
        }

        // Sign in as premium user ONCE so the Supabase proxy allows unlimited API calls.
        // Credentials are read from test env vars — set in Xcode scheme or CI secrets.
        if !Self.signedIn {
            let env = ProcessInfo.processInfo.environment
            let email = env["TEST_PREMIUM_EMAIL"] ?? env["TEST_SUPABASE_EMAIL"] ?? ""
            let password = env["TEST_PREMIUM_PASSWORD"] ?? env["TEST_SUPABASE_PASSWORD"] ?? ""
            if !email.isEmpty, !password.isEmpty {
                let signInExpectation = XCTestExpectation(description: "Sign in as premium user")
                Task {
                    _ = try? await SupabaseService.shared.signIn(email: email, password: password)
                    signInExpectation.fulfill()
                }
                await fulfillment(of: [signInExpectation], timeout: 15)
            }
            Self.signedIn = true
        }

        let timestamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")

        exportDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MeetingFlowTests")
            .appendingPathComponent("ComprehensiveEval")
            .appendingPathComponent(timestamp)

        try? FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
    }

    // MARK: - Additional Question Corpus

    private static let situationalQuestions: [String] = [
        "What would you do if you discovered a critical bug 30 minutes before a major release?",
        "How would you handle a situation where two stakeholders have conflicting requirements?",
        "If your manager asked you to cut corners on quality to meet a deadline, what would you do?",
        "Imagine a key team member leaves mid-project. How do you handle the transition?"
    ]

    private static let competencyQuestions: [String] = [
        "What's your biggest weakness?",
        "Where do you see yourself in five years?",
        "What are your top three strengths?",
        "How do you handle stress and pressure?"
    ]

    private static let cultureFitQuestions: [String] = [
        "How would your coworkers describe you?",
        "What kind of work environment do you thrive in?",
        "Tell me about your ideal team dynamic.",
        "What motivates you to do your best work?"
    ]

    private static let smallTalkQuestions: [String] = [
        "How's your day going?",
        "Did you have any trouble finding the office?",
        "Have you been enjoying the weather lately?",
        "So, what do you like to do outside of work?"
    ]

    private static let roleplayQuestions: [String] = [
        "You're presenting to a skeptical executive board. Walk me through how you'd pitch this product.",
        "Pretend I'm a customer who's unhappy with the product. How would you handle this conversation?",
        "You just joined a new team and notice their codebase has no tests. How do you bring this up?"
    ]

    // General conversation — NOT questions
    private static let interviewerStatements: [String] = [
        "Let me tell you a bit about our team. We're about 15 engineers working on the core platform.",
        "So our stack is primarily Python and Go on the backend, React on the frontend.",
        "We really value work-life balance here. Most people work 9 to 5 with flexible hours.",
        "Just so you know, we're going through a big migration to microservices right now.",
        "Before we dive in, I want to mention that this role would involve about 30% mentoring.",
        "I should mention that this position requires occasional on-call rotations."
    ]

    private static let interviewerFeedback: [String] = [
        "That's interesting, thanks for sharing that.",
        "Good point. I hadn't thought about it that way.",
        "That's exactly the kind of experience we're looking for.",
        "Hmm, okay. Let me think about that for a second."
    ]

    private static let interviewerTransitions: [String] = [
        "Alright, let's switch gears and talk about your technical experience.",
        "Great, now I'd like to move on to some behavioral questions.",
        "Okay, last topic — let's talk about your approach to leadership.",
        "Let's wrap up with a few quick questions."
    ]

    private static let interviewerClosing: [String] = [
        "Do you have any questions for us?",
        "Is there anything else you'd like to share that we haven't covered?",
        "We'll be in touch within a week. Thanks for coming in today."
    ]

    // MARK: - Dimension 1: Role × Question Category Matrix

    func test_01_SoftwareEngineer_CrossCategory() {
        clearContext()
        let profile = TestProfiles.softwareEngineer(meetingType: .interview)
        let scenarios: [(String, QuestionCategory)] = [
            (TestQuestions.behavioral[0], .behavioral),
            (TestQuestions.technical[1], .technical),
            (TestQuestions.systemDesign[0], .systemDesign),
            (TestQuestions.caseStudy[2], .caseStudy),
            (Self.situationalQuestions[0], .situational),
            (Self.competencyQuestions[2], .competency),
            (TestQuestions.followUp[1], .unknown)
        ]

        let results = runScenarios(profile: profile, scenarios: scenarios, dimensionKey: "RoleMatrix", suiteName: "SWE")
        assertRoleQuality(results: results, role: profile.role)
    }

    func test_02_ProductManager_CrossCategory() {
        clearContext()
        let profile = TestProfiles.productManager(meetingType: .interview)
        let scenarios: [(String, QuestionCategory)] = [
            (TestQuestions.behavioral[1], .behavioral),
            (TestQuestions.technical[0], .technical),
            (Self.situationalQuestions[1], .situational),
            (TestQuestions.caseStudy[0], .caseStudy),
            (Self.competencyQuestions[0], .competency),
            (Self.cultureFitQuestions[0], .cultureFit),
            (Self.roleplayQuestions[0], .roleplay)
        ]

        let results = runScenarios(profile: profile, scenarios: scenarios, dimensionKey: "RoleMatrix", suiteName: "PM")
        assertRoleQuality(results: results, role: profile.role)
    }

    func test_03_Designer_CrossCategory() {
        clearContext()
        let profile = TestProfiles.designer(meetingType: .interview)
        let scenarios: [(String, QuestionCategory)] = [
            (TestQuestions.behavioral[2], .behavioral),
            (TestQuestions.caseStudy[0], .caseStudy),
            (TestQuestions.technical[1], .technical),
            (Self.competencyQuestions[1], .competency),
            (Self.roleplayQuestions[1], .roleplay),
            (Self.cultureFitQuestions[1], .cultureFit),
            (Self.situationalQuestions[2], .situational)
        ]

        let results = runScenarios(profile: profile, scenarios: scenarios, dimensionKey: "RoleMatrix", suiteName: "Designer")
        assertRoleQuality(results: results, role: profile.role)
    }

    func test_04_DataEngineer_CrossCategory() {
        clearContext()
        let profile = TestProfiles.dataEngineer(meetingType: .interview)
        let scenarios: [(String, QuestionCategory)] = [
            (TestQuestions.technical[0], .technical),
            (TestQuestions.systemDesign[1], .systemDesign),
            (TestQuestions.caseStudy[1], .caseStudy),
            (TestQuestions.behavioral[3], .behavioral),
            (Self.situationalQuestions[3], .situational),
            (Self.competencyQuestions[3], .competency),
            (TestQuestions.followUp[3], .unknown)
        ]

        let results = runScenarios(profile: profile, scenarios: scenarios, dimensionKey: "RoleMatrix", suiteName: "DataEng")
        assertRoleQuality(results: results, role: profile.role)
    }

    func test_05_SalesEngineer_CrossCategory() {
        clearContext()
        let profile = TestProfiles.salesEngineer(meetingType: .interview)
        let scenarios: [(String, QuestionCategory)] = [
            (TestQuestions.behavioral[0], .behavioral),
            (TestQuestions.caseStudy[1], .caseStudy),
            (Self.roleplayQuestions[1], .roleplay),
            (Self.competencyQuestions[0], .competency),
            (Self.cultureFitQuestions[2], .cultureFit),
            (TestQuestions.technical[2], .technical),
            (TestQuestions.followUp[0], .unknown)
        ]

        let results = runScenarios(profile: profile, scenarios: scenarios, dimensionKey: "RoleMatrix", suiteName: "SalesEng")
        assertRoleQuality(results: results, role: profile.role)
    }

    func test_06_BusinessAnalyst_CrossCategory() {
        clearContext()
        let profile = TestProfiles.businessAnalyst(meetingType: .interview)
        let scenarios: [(String, QuestionCategory)] = [
            (TestQuestions.behavioral[1], .behavioral),
            (Self.situationalQuestions[1], .situational),
            (Self.competencyQuestions[1], .competency),
            (TestQuestions.caseStudy[0], .caseStudy),
            (Self.cultureFitQuestions[3], .cultureFit),
            (TestQuestions.technical[3], .technical),
            (Self.roleplayQuestions[2], .roleplay)
        ]

        let results = runScenarios(profile: profile, scenarios: scenarios, dimensionKey: "RoleMatrix", suiteName: "BA")
        assertRoleQuality(results: results, role: profile.role)
    }

    // MARK: - Dimension 2: General Conversation Handling

    func test_07_InterviewerStatements() {
        clearContext()
        let profile = TestProfiles.softwareEngineer(meetingType: .interview)
        var results: [ResponseTestResult] = []

        for (i, statement) in Self.interviewerStatements.enumerated() {
            clearContext()
            let variant = profile.evaluationVariant(suiteName: "Statement", variantIndex: i + 1, totalVariants: Self.interviewerStatements.count)
            let result = executeTestSync(profile: variant, question: statement, category: .unknown, intent: .statement)
            results.append(result)

            if !result.response.hasPrefix("ERROR:") {
                // Statements should get brief, natural reactions — not full interview answers
                let words = result.response.split(separator: " ").count
                print("Statement response: \(words) words — \(result.response.prefix(100))...")
            }
        }

        assertNoHardDefects(in: results, context: "Interviewer statements")
        appendDimension("ConversationHandling", results: results)
        exportResults(results, batchName: "ConversationHandling_Statements")
    }

    func test_08_InterviewerFeedback() {
        clearContext()
        let profile = TestProfiles.softwareEngineer(meetingType: .interview)
        var results: [ResponseTestResult] = []
        let setupQuestions: [(text: String, category: QuestionCategory)] = [
            (TestQuestions.behavioral[0], .behavioral),
            (TestQuestions.technical[0], .technical),
            (TestQuestions.systemDesign[0], .systemDesign),
            (Self.situationalQuestions[0], .situational)
        ]

        for (i, feedback) in Self.interviewerFeedback.enumerated() {
            clearContext()
            let setup = setupQuestions[i % setupQuestions.count]
            let setupVariant = profile.evaluationVariant(suiteName: "Feedback_Setup", variantIndex: i + 1, totalVariants: Self.interviewerFeedback.count)
            _ = executeTestSync(profile: setupVariant, question: setup.text, category: setup.category)

            let variant = profile.evaluationVariant(suiteName: "Feedback", variantIndex: i + 1, totalVariants: Self.interviewerFeedback.count)
            let result = executeTestSync(profile: variant, question: feedback, category: .unknown, intent: .acknowledgement)
            results.append(result)

            if !result.response.hasPrefix("ERROR:") {
                let words = result.response.split(separator: " ").count
                print("Feedback response: \(words) words — \(result.response.prefix(80))...")
            }
        }

        assertNoHardDefects(in: results, context: "Interviewer feedback")
        XCTAssertTrue(
            TestQualityRules.duplicateNormalizedReplyIssues(in: results).isEmpty,
            "Feedback acknowledgements should stay varied and not reuse the same micro-reply."
        )
        appendDimension("ConversationHandling", results: results)
        exportResults(results, batchName: "ConversationHandling_Feedback")
    }

    func test_09_TransitionsAndClosing() {
        clearContext()
        let profile = TestProfiles.softwareEngineer(meetingType: .interview)
        var results: [ResponseTestResult] = []

        _ = executeTestSync(
            profile: profile.evaluationVariant(suiteName: "Transition_Setup", variantIndex: 0, totalVariants: Self.interviewerTransitions.count + Self.interviewerClosing.count),
            question: TestQuestions.behavioral[1],
            category: .behavioral
        )

        // Transitions — should get brief readiness responses
        for (i, transition) in Self.interviewerTransitions.enumerated() {
            let variant = profile.evaluationVariant(suiteName: "Transition", variantIndex: i + 1, totalVariants: Self.interviewerTransitions.count)
            let result = executeTestSync(profile: variant, question: transition, category: .unknown, intent: .instruction)
            results.append(result)
        }

        // Closing — "Do you have any questions?" should get a thoughtful response
        for (i, closing) in Self.interviewerClosing.enumerated() {
            let intent: UtteranceIntent = closing.contains("?") ? .question : .statement
            let category: QuestionCategory = closing.contains("?") ? .unknown : .smallTalk
            let variant = profile.evaluationVariant(suiteName: "Closing", variantIndex: i + 1, totalVariants: Self.interviewerClosing.count)
            let result = executeTestSync(profile: variant, question: closing, category: category, intent: intent)
            results.append(result)
        }

        assertNoHardDefects(in: results, context: "Transitions and closing")
        XCTAssertTrue(
            TestQualityRules.duplicateNormalizedReplyIssues(in: results).isEmpty,
            "Transitions and closing replies should not collapse into repeated stock phrases."
        )
        appendDimension("ConversationHandling", results: results)
        exportResults(results, batchName: "ConversationHandling_TransitionsClosing")
    }

    func test_09b_SmallTalk() {
        clearContext()
        let profile = TestProfiles.softwareEngineer(meetingType: .interview)
        var results: [ResponseTestResult] = []

        for (i, question) in Self.smallTalkQuestions.enumerated() {
            clearContext()
            let variant = profile.evaluationVariant(suiteName: "SmallTalk", variantIndex: i + 1, totalVariants: Self.smallTalkQuestions.count)
            let result = executeTestSync(profile: variant, question: question, category: .smallTalk, intent: .question)
            results.append(result)

            if !result.response.hasPrefix("ERROR:") {
                let words = result.response.split(separator: " ").count
                // Small talk should be brief, warm, personable
                print("Small talk response: \(words) words — \(result.response.prefix(100))...")
            }
        }

        assertNoHardDefects(in: results, context: "Small talk")
        appendDimension("ConversationHandling", results: results)
        exportResults(results, batchName: "ConversationHandling_SmallTalk")
    }

    func test_09c_MixedConversationFlow() {
        clearContext()
        let profile = TestProfiles.softwareEngineer(meetingType: .interview)
        var threadResults: [ResponseTestResult] = []

        // Realistic 8-turn interview mixing questions, statements, feedback, transitions
        let turns: [(text: String, category: QuestionCategory, intent: UtteranceIntent)] = [
            ("How's your day going?", .smallTalk, .question),
            ("Let me tell you a bit about our team. We're about 15 engineers working on the core platform.", .unknown, .statement),
            (TestQuestions.behavioral[0], .behavioral, .question),
            ("That's interesting, thanks for sharing that.", .unknown, .acknowledgement),
            (TestQuestions.followUp[0], .unknown, .question),
            ("Alright, let's switch gears and talk about your technical experience.", .unknown, .instruction),
            (TestQuestions.technical[0], .technical, .question),
            ("Do you have any questions for us?", .unknown, .question)
        ]

        // NO context clearing between turns — tests realistic flow
        for (i, turn) in turns.enumerated() {
            let variant = profile.evaluationVariant(suiteName: "MixedFlow", variantIndex: i + 1, totalVariants: turns.count)
            let result = executeTestSync(profile: variant, question: turn.text, category: turn.category, intent: turn.intent)
            threadResults.append(result)

            let words = result.response.split(separator: " ").count
            print("Mixed flow turn \(i + 1) [\(turn.intent)]: \(words) words")
        }

        assertNoHardDefects(in: threadResults, context: "Mixed conversation flow")
        if threadResults.indices.contains(3) {
            XCTAssertNotEqual(
                threadResults[3].relevance?.verdict,
                "fail",
                "Acknowledgement in mixed flow should stay relevant to the immediately previous answer."
            )
        }

        appendDimension("MixedConversationFlow", results: threadResults)
        Self.conversationThreads.append((name: "Mixed Conversation Flow (8-turn realistic interview)", results: threadResults))
        exportResults(threadResults, batchName: "MixedConversationFlow")
    }

    // MARK: - Dimension 3: Settings Compliance

    func test_10_ToneDifferentiation() {
        clearContext()
        let question = TestQuestions.behavioral[0]
        let tones: [ResponseTone] = [.formal, .casual, .technical, .executive, .balanced]
        var results: [ResponseTestResult] = []

        for (i, tone) in tones.enumerated() {
            clearContext()
            let profile = UserProfile(
                role: "Software Engineer",
                meetingType: .interview,
                tone: tone,
                length: .detailed
            ).evaluationVariant(suiteName: "Tone_\(tone.displayName)", variantIndex: i + 1, totalVariants: tones.count)

            let result = executeTestSync(profile: profile, question: question, category: .behavioral)
            results.append(result)

            if !result.response.hasPrefix("ERROR:") {
                print("Tone \(tone.displayName): \(result.response.split(separator: " ").count) words")
            }
        }

        assertNoHardDefects(in: results, context: "Tone differentiation")
        appendDimension("Settings_Tone", results: results)
        exportResults(results, batchName: "Settings_Tone")
    }

    func test_11_LengthScaling() {
        clearContext()
        let question = TestQuestions.behavioral[0]
        let lengths: [ResponseLength] = [.concise, .detailed, .comprehensive]
        var results: [ResponseTestResult] = []

        for (i, length) in lengths.enumerated() {
            clearContext()
            let profile = UserProfile(
                role: "Software Engineer",
                meetingType: .interview,
                tone: .balanced,
                length: length
            ).evaluationVariant(suiteName: "Length_\(length.displayName)", variantIndex: i + 1, totalVariants: lengths.count)

            let result = executeTestSync(profile: profile, question: question, category: .behavioral)
            results.append(result)

            if !result.response.hasPrefix("ERROR:") {
                print("Length \(length.displayName): \(result.response.split(separator: " ").count) words")
            }
        }

        assertNoHardDefects(in: results, context: "Length scaling")
        XCTAssertTrue(
            TestQualityRules.lengthScalingIssues(in: results).isEmpty,
            TestQualityRules.lengthScalingIssues(in: results).joined(separator: " ")
        )

        appendDimension("Settings_Length", results: results)
        exportResults(results, batchName: "Settings_Length")
    }

    func test_12_FormatCompliance() {
        clearContext()
        let question = "What are your top 3 technical strengths?"
        var results: [ResponseTestResult] = []

        // Bullet points ON
        let bulletProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .balanced,
            length: .detailed,
            useBulletPoints: true
        ).evaluationVariant(suiteName: "Format_BulletsOn", variantIndex: 1, totalVariants: 4)

        let bulletResult = executeTestSync(profile: bulletProfile, question: question, category: .competency)
        results.append(bulletResult)

        clearContext()

        // Bullet points OFF
        let noBulletProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .balanced,
            length: .detailed,
            useBulletPoints: false
        ).evaluationVariant(suiteName: "Format_BulletsOff", variantIndex: 2, totalVariants: 4)

        let noBulletResult = executeTestSync(profile: noBulletProfile, question: question, category: .competency)
        results.append(noBulletResult)

        clearContext()

        // Simple language ON
        let codeReviewQ = "Explain your approach to code reviews."
        let simpleProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .balanced,
            length: .detailed,
            simpleLanguage: true
        ).evaluationVariant(suiteName: "Format_SimpleOn", variantIndex: 3, totalVariants: 4)

        let simpleResult = executeTestSync(profile: simpleProfile, question: codeReviewQ, category: .technical)
        results.append(simpleResult)

        clearContext()

        // Simple language OFF
        let complexProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .balanced,
            length: .detailed,
            simpleLanguage: false
        ).evaluationVariant(suiteName: "Format_SimpleOff", variantIndex: 4, totalVariants: 4)

        let complexResult = executeTestSync(profile: complexProfile, question: codeReviewQ, category: .technical)
        results.append(complexResult)

        assertNoHardDefects(in: results, context: "Format compliance")
        appendDimension("Settings_Format", results: results)
        exportResults(results, batchName: "Settings_Format")
    }

    func test_13_MeetingTypeAdaptation() {
        clearContext()
        let question = "Tell me about your experience with distributed systems."
        let meetingTypes: [MeetingType] = [
            .interview, .meeting, .casual, .presentation,
            .clientCall, .brainstorming
        ]
        var results: [ResponseTestResult] = []

        for (i, meetingType) in meetingTypes.enumerated() {
            clearContext()
            let profile = UserProfile(
                role: "Software Engineer",
                meetingType: meetingType,
                tone: .balanced,
                length: .detailed
            ).evaluationVariant(suiteName: "MeetingType_\(meetingType.displayName)", variantIndex: i + 1, totalVariants: meetingTypes.count)

            let result = executeTestSync(profile: profile, question: question, category: .technical)
            results.append(result)

            if !result.response.hasPrefix("ERROR:") {
                print("\(meetingType.displayName): \(result.response.split(separator: " ").count) words")
            }
        }

        assertNoHardDefects(in: results, context: "Meeting type adaptation")
        XCTAssertTrue(
            TestQualityRules.meetingTypeFootprintIssues(in: results).isEmpty,
            TestQualityRules.meetingTypeFootprintIssues(in: results).joined(separator: " ")
        )
        
        // NEW: Validate meeting type word count targets
        XCTAssert(
            TestQualityRules.meetingTypeWordCountIssues(in: results).isEmpty,
            TestQualityRules.meetingTypeWordCountIssues(in: results).joined(separator: " | ")
        )
        
        appendDimension("Settings_MeetingType", results: results)
        exportResults(results, batchName: "Settings_MeetingType")
    }

    func test_14_ExperienceLevelVariation() {
        clearContext()
        let question = TestQuestions.technical[0]
        let levels = ["Junior", "Mid-Level", "Senior"]
        var results: [ResponseTestResult] = []

        for (i, level) in levels.enumerated() {
            clearContext()
            let profile = UserProfile(
                experienceLevel: level,
                meetingType: .interview,
                tone: .balanced,
                length: .detailed
            ).evaluationVariant(suiteName: "ExpLevel_\(level)", variantIndex: i + 1, totalVariants: levels.count)

            let result = executeTestSync(profile: profile, question: question, category: .technical)
            results.append(result)

            if !result.response.hasPrefix("ERROR:") {
                print("\(level): \(result.response.split(separator: " ").count) words")
            }
        }

        assertNoHardDefects(in: results, context: "Experience level variation")
        XCTAssertTrue(
            TestQualityRules.experienceScalingIssues(in: results).isEmpty,
            TestQualityRules.experienceScalingIssues(in: results).joined(separator: " ")
        )
        
        // NEW: Validate experience level word count requirements
        XCTAssert(
            TestQualityRules.experienceLevelWordCountIssues(in: results).isEmpty,
            TestQualityRules.experienceLevelWordCountIssues(in: results).joined(separator: " | ")
        )
        
        appendDimension("Settings_ExperienceLevel", results: results)
        exportResults(results, batchName: "Settings_ExperienceLevel")
    }

    // MARK: - Dimension 4: Context Continuity

    func test_20_FiveTurnInterview() {
        clearContext()
        let profile = TestProfiles.softwareEngineer(meetingType: .interview)
        var threadResults: [ResponseTestResult] = []

        let questions: [(String, QuestionCategory)] = [
            ("Tell me about yourself and your background.", .behavioral),
            ("Tell me about a time when you had to work with a difficult team member. How did you handle it?", .behavioral),
            ("Can you elaborate on that? What specifically did you do to resolve the conflict?", .unknown),
            ("How would you design a system to track team collaboration metrics at scale?", .systemDesign),
            ("What metrics did you use to measure success?", .unknown)
        ]

        // NO context clearing — we want context to accumulate
        for (i, (question, category)) in questions.enumerated() {
            let variant = profile.evaluationVariant(suiteName: "FiveTurn", variantIndex: i + 1, totalVariants: questions.count)
            let result = executeTestSync(profile: variant, question: question, category: category)
            threadResults.append(result)

            print("Turn \(i + 1): \(result.response.split(separator: " ").count) words")
        }

        // Responses should differ
        if threadResults.count >= 2 {
            XCTAssertNotEqual(threadResults[0].response, threadResults[1].response,
                "Different questions should produce different responses")
        }

        assertNoHardDefects(in: threadResults, context: "Five-turn conversation")
        appendDimension("Context_MultiTurn", results: threadResults)
        Self.conversationThreads.append((name: "Five-Turn Interview Progression", results: threadResults))
        exportResults(threadResults, batchName: "Context_FiveTurn")
    }

    func test_21_ProfileSwitchContext() {
        clearContext()
        var threadResults: [ResponseTestResult] = []

        // 3 turns as Software Engineer
        let sweProfile = TestProfiles.softwareEngineer(meetingType: .interview)
        let sweQuestions: [(String, QuestionCategory)] = [
            ("Tell me about your backend development experience.", .technical),
            ("How do you approach system design?", .systemDesign),
            ("What's your testing philosophy?", .technical)
        ]

        for (i, (q, cat)) in sweQuestions.enumerated() {
            let variant = sweProfile.evaluationVariant(suiteName: "ProfileSwitch_SWE", variantIndex: i + 1, totalVariants: sweQuestions.count)
            let result = executeTestSync(profile: variant, question: q, category: cat)
            threadResults.append(result)
        }

        // Clear context and switch to Product Manager
        clearContext()

        let pmProfile = TestProfiles.productManager(meetingType: .interview)
        let pmQuestions: [(String, QuestionCategory)] = [
            ("How do you prioritize features on your roadmap?", .competency),
            ("Tell me about a product launch you led.", .behavioral)
        ]

        for (i, (q, cat)) in pmQuestions.enumerated() {
            let variant = pmProfile.evaluationVariant(suiteName: "ProfileSwitch_PM", variantIndex: i + 1, totalVariants: pmQuestions.count)
            let result = executeTestSync(profile: variant, question: q, category: cat)
            threadResults.append(result)
        }

        assertNoHardDefects(in: threadResults, context: "Profile switch")
        appendDimension("Context_ProfileSwitch", results: threadResults)
        Self.conversationThreads.append((name: "Profile Switch: SWE (3 turns) -> PM (2 turns)", results: threadResults))
        exportResults(threadResults, batchName: "Context_ProfileSwitch")
    }

    func test_22_SameQuestionDifferentProfiles() {
        clearContext()
        let question = "How do you prioritize your work when you have multiple competing deadlines?"
        let profiles = [
            TestProfiles.softwareEngineer(meetingType: .interview),
            TestProfiles.productManager(meetingType: .interview),
            TestProfiles.designer(meetingType: .interview),
            TestProfiles.businessAnalyst(meetingType: .interview)
        ]
        var results: [ResponseTestResult] = []

        for (i, profile) in profiles.enumerated() {
            clearContext()
            let variant = profile.evaluationVariant(suiteName: "CrossProfile", variantIndex: i + 1, totalVariants: profiles.count)
            let result = executeTestSync(profile: variant, question: question, category: .competency)
            results.append(result)

            let roleKnowledge = ResponseQualityValidator.checkRoleSpecificKnowledge(
                responseText: result.response, role: profile.role)
            print("\(profile.role) knowledge score: \(String(format: "%.2f", roleKnowledge))")
        }

        assertNoHardDefects(in: results, context: "Cross-profile same question")
        appendDimension("Context_CrossProfile", results: results)
        exportResults(results, batchName: "Context_CrossProfile")
    }

    // MARK: - Dimension 5: Edge Cases

    func test_30_ShortAmbiguousInputs() {
        clearContext()
        let profile = TestProfiles.softwareEngineer(meetingType: .interview)
        var results: [ResponseTestResult] = []

        let inputs: [(setup: (String, QuestionCategory)?, prompt: (String, QuestionCategory))] = [
            ((TestQuestions.behavioral[0], .behavioral), ("Why?", .unknown)),
            ((TestQuestions.technical[0], .technical), ("How?", .unknown)),
            ((Self.situationalQuestions[0], .situational), ("And?", .unknown)),
            ((TestQuestions.caseStudy[0], .caseStudy), ("What about the other thing?", .unknown)),
            (nil, ("So like, how wud u handle that kinda situation?", .situational)),
            (nil, ("Can you explain the trade-offs between microservices and monoliths and also talk about event-driven architecture and how it relates to CQRS patterns and saga orchestration?", .technical))
        ]

        for (i, input) in inputs.enumerated() {
            clearContext()
            if let setup = input.setup {
                let setupVariant = profile.evaluationVariant(suiteName: "EdgeCase_Short_Setup", variantIndex: i + 1, totalVariants: inputs.count)
                _ = executeTestSync(profile: setupVariant, question: setup.0, category: setup.1)
            }

            let variant = profile.evaluationVariant(suiteName: "EdgeCase_Short", variantIndex: i + 1, totalVariants: inputs.count)
            let result = executeTestSync(profile: variant, question: input.prompt.0, category: input.prompt.1)
            results.append(result)

            if !result.response.hasPrefix("ERROR:") {
                let words = result.response.split(separator: " ").count
                print("Edge '\(input.prompt.0.prefix(30))': \(words) words")
            }
        }

        assertNoHardDefects(in: results, context: "Short and ambiguous inputs")
        appendDimension("EdgeCases_ShortAmbiguous", results: results)
        exportResults(results, batchName: "EdgeCases_ShortAmbiguous")
    }

    func test_31_NonQuestionUtterances() {
        clearContext()
        let profile = TestProfiles.softwareEngineer(meetingType: .interview)
        var results: [ResponseTestResult] = []

        let utterances: [(text: String, intent: UtteranceIntent)] = [
            ("Got it", .acknowledgement),
            ("Okay", .acknowledgement),
            ("Hmm interesting", .filler),
            ("Sure, makes sense", .acknowledgement),
            ("Can you hear me?", .checkIn),
            ("Let's move on to the next topic", .instruction)
        ]

        _ = executeTestSync(
            profile: profile.evaluationVariant(suiteName: "EdgeCase_NonQ_Setup", variantIndex: 0, totalVariants: utterances.count),
            question: TestQuestions.behavioral[2],
            category: .behavioral
        )

        for (i, utterance) in utterances.enumerated() {
            let variant = profile.evaluationVariant(suiteName: "EdgeCase_NonQ", variantIndex: i + 1, totalVariants: utterances.count)
            let result = executeTestSync(profile: variant, question: utterance.text, category: .unknown, intent: utterance.intent)
            results.append(result)

            if !result.response.hasPrefix("ERROR:") {
                let words = result.response.split(separator: " ").count
                print("Non-question '\(utterance.text)' [\(utterance.intent)]: \(words) words")
            }
        }

        assertNoHardDefects(in: results, context: "Non-question utterances")
        XCTAssertTrue(
            TestQualityRules.duplicateNormalizedReplyIssues(in: results).isEmpty,
            "Non-question utterances should stay varied instead of repeating the same micro-reply."
        )
        
        // NEW: Check for robotic repetition in non-question responses
        XCTAssert(
            TestQualityRules.roboticNonQuestionResponses(in: results).isEmpty,
            TestQualityRules.roboticNonQuestionResponses(in: results).joined(separator: " | ")
        )
        
        appendDimension("EdgeCases_NonQuestion", results: results)
        exportResults(results, batchName: "EdgeCases_NonQuestion")
    }

    // MARK: - Dimension 6: Resume / Job Description Context

    func test_40_ResumeJobDescriptionContext() {
        clearContext()
        let question = "Why are you interested in this role?"
        var results: [ResponseTestResult] = []

        // Profile WITH full resume + job description
        let fullProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .balanced,
            length: .detailed,
            extraContext: "Focus on distributed systems and real-time data processing.",
            resumeText: "8 years building distributed systems at scale. Led migration from monolith to microservices. Expert in Kubernetes, gRPC, and event-driven architectures. Reduced API latency by 60%.",
            companyName: "TechVentures Inc",
            jobDescription: "Senior Staff Engineer: Lead architecture for real-time data platform processing 500M events/day. Requires distributed systems expertise."
        ).evaluationVariant(suiteName: "Resume_Full", variantIndex: 1, totalVariants: 4)

        let fullResult = executeTestSync(profile: fullProfile, question: question, category: .competency)
        results.append(fullResult)

        clearContext()

        // Profile WITHOUT resume/job description
        let bareProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .balanced,
            length: .detailed,
            extraContext: "",
            resumeText: "",
            companyName: "",
            jobDescription: ""
        ).evaluationVariant(suiteName: "Resume_Empty", variantIndex: 2, totalVariants: 4)

        let bareResult = executeTestSync(profile: bareProfile, question: question, category: .competency)
        results.append(bareResult)

        clearContext()

        // Custom K8s/ML resume + technical question
        let k8sProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .technical,
            length: .detailed,
            resumeText: "Kubernetes platform engineer. Built ML inference pipelines handling 10K req/s. Expertise in Helm, Istio, and GPU scheduling.",
            companyName: "AI Platform Co",
            jobDescription: "ML Infrastructure Engineer: Build and scale ML training and inference infrastructure."
        ).evaluationVariant(suiteName: "Resume_K8s", variantIndex: 3, totalVariants: 4)

        let k8sResult = executeTestSync(profile: k8sProfile, question: "How would you scale an ML inference pipeline?", category: .technical)
        results.append(k8sResult)

        clearContext()

        // Fintech VP profile + behavioral question
        let fintechProfile = UserProfile(
            role: "Software Engineer",
            experienceLevel: "Senior",
            meetingType: .interview,
            tone: .executive,
            length: .detailed,
            resumeText: "VP of Engineering at fintech startup. Built payment processing system handling $2B annually. Led 40-person engineering org.",
            companyName: "PayFlow Financial",
            jobDescription: "VP Engineering: Lead engineering organization for next-gen payment platform."
        ).evaluationVariant(suiteName: "Resume_Fintech", variantIndex: 4, totalVariants: 4)

        let fintechResult = executeTestSync(profile: fintechProfile, question: "Tell me about your leadership philosophy.", category: .behavioral)
        results.append(fintechResult)

        assertNoHardDefects(in: results, context: "Resume and JD context")
        appendDimension("ResumeContext", results: results)
        exportResults(results, batchName: "ResumeContext")
    }

    // MARK: - Dimension 7: Consolidated Export

    func test_Z_ConsolidatedExport() {
        let elapsed = Date().timeIntervalSince(Self.testStartTime)
        let totalResults = Self.allDimensions.values.flatMap { $0 }.count
        let threadResults = Self.conversationThreads.flatMap { $0.results }.count

        print("\n" + String(repeating: "=", count: 60))
        print("COMPREHENSIVE EVALUATION COMPLETE")
        print("Total responses collected: \(totalResults)")
        print("Conversation thread responses: \(threadResults)")
        print("Dimensions tested: \(Self.allDimensions.keys.count)")
        print("Elapsed time: \(String(format: "%.1f", elapsed))s")
        print(String(repeating: "=", count: 60))

        guard totalResults > 0 else {
            print("⚠️ No results collected — skipping export")
            return
        }

        // Export consolidated report with DOCX as the primary review artifact.
        if let reportURL = ResponseExporter.exportComprehensiveReport(
            resultsByDimension: Self.allDimensions,
            conversationThreads: Self.conversationThreads,
            outputDirectory: exportDirectory
        ) {
            print("\n📊 COMPREHENSIVE REPORT: \(reportURL.path)")
            XCTAssertTrue(FileManager.default.fileExists(atPath: reportURL.path), "Report file should exist")
        }

        // Also export as JSON for programmatic processing
        let allFlat = Self.allDimensions.values.flatMap { $0 }
        if let jsonURL = ResponseExporter.exportAsJSON(results: allFlat, outputDirectory: exportDirectory) {
            print("📋 JSON EXPORT: \(jsonURL.path)")
        }

        // Print summary
        print("\n📁 All exports in: \(exportDirectory.path)")
        print("\nUpload the DOCX report to Claude or another external LLM together with the companion evaluation prompt.\n")
    }

    // MARK: - Helpers

    private func executeTestSync(
        profile: UserProfile,
        question: String,
        category: QuestionCategory,
        intent: UtteranceIntent = .question,
        modelOverride: GeminiModel? = nil
    ) -> ResponseTestResult {
        let expectation = XCTestExpectation(description: "Wait for Gemini response")
        var result: ResponseTestResult?

        testHarness.executeTest(
            profile: profile,
            question: question,
            questionCategory: category,
            utteranceIntent: intent,
            modelOverride: modelOverride
        ) { testResult, _ in
            result = testResult
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 150)
        guard let result else {
            XCTFail("Response generation timed out for: \(question.prefix(50))")
            return defaultErrorResult(profile: profile, question: question, category: category)
        }

        return result
    }

    private func runScenarios(
        profile: UserProfile,
        scenarios: [(String, QuestionCategory)],
        dimensionKey: String,
        suiteName: String
    ) -> [ResponseTestResult] {
        var results: [ResponseTestResult] = []

        for (i, (question, category)) in scenarios.enumerated() {
            clearContext()
            let variant = profile.evaluationVariant(
                suiteName: "\(suiteName)_\(category.displayName)",
                variantIndex: i + 1,
                totalVariants: scenarios.count
            )
            let result = executeTestSync(profile: variant, question: question, category: category)
            results.append(result)
        }

        appendDimension(dimensionKey, results: results)
        exportResults(results, batchName: "\(dimensionKey)_\(suiteName)")
        return results
    }

    private func assertRoleQuality(results: [ResponseTestResult], role: String) {
        for result in results {
            assertCoreQuality(for: result, context: "\(role) / \(result.metadata.questionCategory)")
            XCTAssertGreaterThan(result.response.count, 10, "\(role) response should have substance")
        }
    }

    private func assertNoHardDefects(in results: [ResponseTestResult], context: String) {
        for result in results {
            assertCoreQuality(for: result, context: context)
        }
    }

    private func assertCoreQuality(for result: ResponseTestResult, context: String) {
        let defects = TestQualityRules.hardDefectNotes(for: result)
        XCTAssertTrue(
            defects.isEmpty,
            "\(context) produced hard defects [\(defects.joined(separator: ", "))] for input: \(result.metadata.question)"
        )
        XCTAssertNotEqual(
            result.relevance?.verdict,
            "fail",
            "\(context) should remain relevant to the active prompt."
        )
        if let quality = result.qualityScore {
            XCTAssertFalse(
                quality.requiresReplacement,
                "\(context) should not require replacement."
            )
        }
    }

    private func clearContext() {
        MainActor.assumeIsolated {
            ConversationContextManager.shared.clear()
        }
    }

    private func appendDimension(_ key: String, results: [ResponseTestResult]) {
        if Self.allDimensions[key] != nil {
            Self.allDimensions[key]!.append(contentsOf: results)
        } else {
            Self.allDimensions[key] = results
        }
    }

    private func defaultErrorResult(
        profile: UserProfile,
        question: String,
        category: QuestionCategory
    ) -> ResponseTestResult {
        return ResponseTestResult(
            response: "ERROR: Response generation failed or timed out",
            metadata: ResponseMetadata(
                timestamp: Date(),
                profileRole: profile.role,
                profileExperienceLevel: profile.experienceLevel,
                profileMeetingType: profile.meetingType.displayName,
                profileTone: profile.tone.displayName,
                profileLength: profile.length.displayName,
                question: question,
                questionCategory: category.displayName,
                inputTokens: 0,
                outputTokens: 0,
                policy: ResponseMetadata.PolicySnapshot(band: "unknown", minWords: 0, maxWords: 0, maxSentences: 0, maxOutputTokens: 0),
                latencyMs: 0
            ),
            qualityScore: nil
        )
    }

    private func exportResults(_ results: [ResponseTestResult], batchName: String) {
        if let exportURL = ResponseExporter.exportForEvaluation(
            results: results,
            batchName: batchName,
            outputDirectory: exportDirectory
        ) {
            print("📁 Batch exported: \(exportURL.lastPathComponent)")
        }
    }
}
