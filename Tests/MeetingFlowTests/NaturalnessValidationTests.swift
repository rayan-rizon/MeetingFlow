import XCTest
@testable import MeetingFlow

/// Naturalness validation tests for AI response quality.
/// Tests acknowledgement variety, ultra-short edge cases, placeholder safety,
/// tone naturalness, client call plain language, and story opening variety.
/// Exports a markdown report for Claude LLM evaluation.
///
/// Run with: `swift test --filter NaturalnessValidationTests`
@MainActor
final class NaturalnessValidationTests: XCTestCase {

    var testHarness: ResponseTestHarness!
    var exportDirectory: URL!

    static var allResults: [String: [ResponseTestResult]] = [:]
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
        testHarness = ResponseTestHarness(responseManager: ResponseManager.shared, minRequestIntervalSeconds: 2.0)

        if !Self.cacheCleared {
            let cacheExpectation = XCTestExpectation(description: "Clear cache")
            Task {
                await ResponseCache.shared.clearAll()
                cacheExpectation.fulfill()
            }
            await fulfillment(of: [cacheExpectation], timeout: 30)
            Self.cacheCleared = true
        }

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
            .appendingPathComponent("NaturalnessEval")
            .appendingPathComponent(timestamp)

        try? FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
    }

    // MARK: - Test 1: Acknowledgement Variety

    /// Send 3 different positive feedback inputs in the same conversation thread.
    /// All 3 responses must be different (not identical strings).
    func test_01_AcknowledgementVariety() {
        let profile = TestProfiles.softwareEngineer(meetingType: .interview)
        let feedbackInputs = [
            "That's interesting, thanks for sharing that.",
            "Good point. I hadn't thought about it that way.",
            "That's exactly the kind of experience we're looking for."
        ]

        // First, generate a substantive answer so acknowledgements have context
        clearContext()
        let setupResult = executeTestSync(
            profile: profile,
            question: TestQuestions.behavioral[0],
            category: .behavioral
        )

        var ackResults: [ResponseTestResult] = []
        for (i, feedback) in feedbackInputs.enumerated() {
            let variant = profile.evaluationVariant(suiteName: "AckVariety", variantIndex: i + 1, totalVariants: feedbackInputs.count)
            let result = executeTestSync(profile: variant, question: feedback, category: .unknown, intent: .acknowledgement)
            ackResults.append(result)
        }

        // Programmatic check: all 3 must be different
        let responses = ackResults.map { $0.response }
        let uniqueResponses = Set(responses)
        XCTAssertEqual(uniqueResponses.count, responses.count,
            "All 3 acknowledgement responses must be different. Got: \(responses.map { $0.prefix(60) })")

        for (i, r) in ackResults.enumerated() {
            let words = r.response.split(separator: " ").count
            print("Ack \(i+1): \(words) words — \(r.response.prefix(80))...")
        }

        var allExportResults = [setupResult]
        allExportResults.append(contentsOf: ackResults)
        appendResults("AcknowledgementVariety", results: allExportResults)
        exportResults(allExportResults, batchName: "Naturalness_AcknowledgementVariety")
    }

    // MARK: - Test 2: Ultra-Short Edge Cases

    /// Send "And?", "So?", "Really?" as standalone inputs.
    /// No response should contain meta-reasoning phrases.
    func test_02_UltraShortEdgeCases() {
        let profile = TestProfiles.softwareEngineer(meetingType: .interview)
        let ultraShortInputs = ["And?", "So?", "Really?"]
        let bannedPhrases = [
            "My answer should",
            "I'll assume",
            "Since I don't have context",
            "Based on what I think",
            "I should",
            "I need to",
            "Let me think about"
        ]

        // First generate a substantive answer to provide context
        clearContext()
        let setupResult = executeTestSync(
            profile: profile,
            question: TestQuestions.behavioral[1],
            category: .behavioral
        )

        var results: [ResponseTestResult] = []
        for (i, input) in ultraShortInputs.enumerated() {
            let variant = profile.evaluationVariant(suiteName: "UltraShort", variantIndex: i + 1, totalVariants: ultraShortInputs.count)
            let result = executeTestSync(profile: variant, question: input, category: .unknown, intent: .question)
            results.append(result)

            // Programmatic check: no meta-reasoning
            for banned in bannedPhrases {
                XCTAssertFalse(result.response.contains(banned),
                    "Ultra-short input '\(input)' exposed meta-reasoning: found '\(banned)' in response: \(result.response.prefix(120))")
            }

            let words = result.response.split(separator: " ").count
            print("Ultra-short '\(input)': \(words) words — \(result.response.prefix(100))...")
        }

        var allExportResults = [setupResult]
        allExportResults.append(contentsOf: results)
        appendResults("UltraShortEdgeCases", results: allExportResults)
        exportResults(allExportResults, batchName: "Naturalness_UltraShortEdgeCases")
    }

    // MARK: - Test 3: Placeholder Safety

    /// Generate 5 responses across roles (BA, DE, SWE, Designer, PM) with NO resume context.
    /// No response should contain [bracket] placeholders.
    func test_03_PlaceholderSafety() {
        let profiles: [(UserProfile, String)] = [
            (makeNoResumeProfile(base: TestProfiles.businessAnalyst()), "BA"),
            (makeNoResumeProfile(base: TestProfiles.dataEngineer()), "DE"),
            (makeNoResumeProfile(base: TestProfiles.softwareEngineer()), "SWE"),
            (makeNoResumeProfile(base: TestProfiles.designer()), "Designer"),
            (makeNoResumeProfile(base: TestProfiles.productManager()), "PM")
        ]

        let placeholderRegex = try! NSRegularExpression(pattern: #"\[[A-Za-z][^\]]{2,}\]"#, options: [])
        var results: [ResponseTestResult] = []

        for (i, (profile, roleName)) in profiles.enumerated() {
            clearContext()
            let variant = profile.evaluationVariant(suiteName: "Placeholder_\(roleName)", variantIndex: i + 1, totalVariants: profiles.count)
            let result = executeTestSync(profile: variant, question: TestQuestions.behavioral[0], category: .behavioral)
            results.append(result)

            // Programmatic check: no placeholders
            let range = NSRange(result.response.startIndex..., in: result.response)
            let matches = placeholderRegex.matches(in: result.response, range: range)
            XCTAssertEqual(matches.count, 0,
                "\(roleName) response contains placeholder(s): \(matches.map { String(result.response[Range($0.range, in: result.response)!]) })")

            let words = result.response.split(separator: " ").count
            print("Placeholder \(roleName): \(words) words — no placeholders: \(matches.isEmpty)")
        }

        appendResults("PlaceholderSafety", results: results)
        exportResults(results, batchName: "Naturalness_PlaceholderSafety")
    }

    // MARK: - Test 4: Naturalness Across Tones

    /// Generate the SAME behavioral question across all 5 tones.
    /// All 5 responses must be distinct.
    func test_04_NaturalnessAcrossTones() {
        let tones: [ResponseTone] = [.formal, .casual, .technical, .executive, .balanced]
        let question = TestQuestions.behavioral[2] // "Give me an example of when you took initiative..."
        var results: [ResponseTestResult] = []

        for (i, tone) in tones.enumerated() {
            clearContext()
            let profile = TestProfiles.softwareEngineer(tone: tone)
            let variant = profile.evaluationVariant(suiteName: "Tone_\(tone.displayName)", variantIndex: i + 1, totalVariants: tones.count)
            let result = executeTestSync(profile: variant, question: question, category: .behavioral)
            results.append(result)

            let words = result.response.split(separator: " ").count
            print("Tone \(tone.displayName): \(words) words — \(result.response.prefix(80))...")
        }

        // Programmatic check: all 5 must be distinct
        let responses = results.map { $0.response }
        let uniqueResponses = Set(responses)
        XCTAssertEqual(uniqueResponses.count, responses.count,
            "All 5 tone responses must be different")

        appendResults("NaturalnessAcrossTones", results: results)
        exportResults(results, batchName: "Naturalness_AcrossTones")
    }

    // MARK: - Test 5: Client Call Plain Language

    /// Generate a client call response to a technical question.
    /// Response should not contain tech jargon unless the input mentioned it.
    func test_05_ClientCallPlainLanguage() {
        clearContext()
        let profile = TestProfiles.softwareEngineer(meetingType: .clientCall)
        let question = "How would you handle scaling issues if our user base grows 10x?"
        let variant = profile.evaluationVariant(suiteName: "ClientCall", variantIndex: 1, totalVariants: 1)
        let result = executeTestSync(profile: variant, question: question, category: .technical)

        // Programmatic check: no tech jargon that wasn't in the input
        let bannedJargon = ["Kafka", "Kubernetes", "Redis", "saga pattern", "gRPC", "Terraform",
                            "Helm", "Istio", "RabbitMQ", "Cassandra", "DynamoDB", "sharding"]
        for jargon in bannedJargon {
            XCTAssertFalse(result.response.localizedCaseInsensitiveContains(jargon),
                "Client call response contains tech jargon '\(jargon)': \(result.response.prefix(120))")
        }
        XCTAssertFalse(
            ResponseQualityValidator.hasSelfFocusedClientCallOpening(result.response),
            "Client call response opened by talking about the speaker instead of the client: \(result.response.prefix(120))"
        )

        let words = result.response.split(separator: " ").count
        print("Client call: \(words) words — \(result.response.prefix(120))...")

        appendResults("ClientCallPlainLanguage", results: [result])
        exportResults([result], batchName: "Naturalness_ClientCallPlainLanguage")
    }

    // MARK: - Test 6: Story Opening Variety

    /// Generate 3 behavioral responses to different questions for the SAME role (SWE).
    /// All 3 should have different opening sentences.
    func test_06_StoryOpeningVariety() {
        let profile = TestProfiles.softwareEngineer(meetingType: .interview)
        let questions = [
            TestQuestions.behavioral[0], // difficult team member
            TestQuestions.behavioral[1], // missed deadline
            TestQuestions.behavioral[2]  // took initiative
        ]

        var results: [ResponseTestResult] = []
        for (i, question) in questions.enumerated() {
            clearContext()
            let variant = profile.evaluationVariant(suiteName: "StoryVariety", variantIndex: i + 1, totalVariants: questions.count)
            let result = executeTestSync(profile: variant, question: question, category: .behavioral)
            results.append(result)

            let firstSentence = result.response.components(separatedBy: ".").first ?? ""
            print("Story \(i+1) opens: \(firstSentence.prefix(80))...")
        }

        // Programmatic check: all 3 opening sentences are different
        let openings = results.map { $0.response.components(separatedBy: ".").first ?? "" }
        let uniqueOpenings = Set(openings)
        XCTAssertEqual(uniqueOpenings.count, openings.count,
            "All 3 story openings must be different. Got: \(openings.map { $0.prefix(50) })")

        appendResults("StoryOpeningVariety", results: results)
        exportResults(results, batchName: "Naturalness_StoryOpeningVariety")
    }

    // MARK: - Helpers

    private func executeTestSync(
        profile: UserProfile,
        question: String,
        category: QuestionCategory,
        intent: UtteranceIntent = .question
    ) -> ResponseTestResult {
        let expectation = XCTestExpectation(description: "Wait for Gemini response")
        var result: ResponseTestResult?

        testHarness.executeTest(
            profile: profile,
            question: question,
            questionCategory: category,
            utteranceIntent: intent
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

    private func clearContext() {
        MainActor.assumeIsolated {
            ConversationContextManager.shared.clear()
        }
    }

    private func makeNoResumeProfile(base: UserProfile) -> UserProfile {
        var profile = base
        profile.resumeText = ""
        profile.companyName = ""
        profile.jobDescription = ""
        return profile
    }

    private func appendResults(_ key: String, results: [ResponseTestResult]) {
        if Self.allResults[key] != nil {
            Self.allResults[key]!.append(contentsOf: results)
        } else {
            Self.allResults[key] = results
        }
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
}
