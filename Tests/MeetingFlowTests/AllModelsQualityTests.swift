import XCTest
@testable import MeetingFlow

/// Release-gate quality checks for the primary non-pro Gemini models.
@MainActor
final class AllModelsQualityTests: XCTestCase {

    private struct GateStep {
        let name: String
        let profile: UserProfile
        let question: String
        let category: QuestionCategory
        let intent: UtteranceIntent
        let expectsContextCarryover: Bool
    }

    private struct GateThread {
        let name: String
        let steps: [GateStep]
    }

    var testHarness: ResponseTestHarness!
    var exportDirectory: URL!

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

        if !Self.signedIn {
            let env = ProcessInfo.processInfo.environment
            let email = env["TEST_PREMIUM_EMAIL"] ?? env["TEST_SUPABASE_EMAIL"] ?? ""
            let password = env["TEST_PREMIUM_PASSWORD"] ?? env["TEST_SUPABASE_PASSWORD"] ?? ""
            if !email.isEmpty, !password.isEmpty {
                let signInExpectation = XCTestExpectation(description: "Sign in")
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
            .appendingPathComponent("ModelGate")
            .appendingPathComponent(timestamp)

        try? FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
    }

    func testFlashTierModels_CoreQualityGate() {
        let gatedModels: [GeminiModel] = [
            .gemini25FlashLite,
            .gemini25Flash
        ]

        let threads = coreGateThreads()
        var allResults: [ResponseTestResult] = []
        var failures: [String] = []

        for model in gatedModels {
            clearContext()
            testHarness.clear()
            var modelResults: [ResponseTestResult] = []

            for thread in threads {
                clearContext()
                for (index, step) in thread.steps.enumerated() {
                    if index == 0 {
                        clearContext()
                    }

                    let variant = step.profile.evaluationVariant(
                        suiteName: "Gate_\(thread.name)_\(step.name)_\(model.rawValue)",
                        variantIndex: index + 1,
                        totalVariants: thread.steps.count
                    )

                    let result = executeTestSync(
                        profile: variant,
                        question: step.question,
                        category: step.category,
                        intent: step.intent,
                        modelOverride: model
                    )
                    modelResults.append(result)
                    allResults.append(result)

                    let defects = TestQualityRules.hardDefectNotes(for: result)
                    if !defects.isEmpty {
                        failures.append("\(model.rawValue) / \(thread.name) / \(step.name): \(defects.joined(separator: ", "))")
                    }

                    XCTAssertFalse(
                        result.response.hasPrefix("ERROR:"),
                        "\(model.rawValue) leaked raw error text for \(thread.name) / \(step.name)."
                    )
                    XCTAssertFalse(
                        ResponseQualityValidator.isLikelyCutOff(result.response, minimumWordsForSignal: 4),
                        "\(model.rawValue) returned a cut-off response for \(thread.name) / \(step.name)."
                    )
                    XCTAssertFalse(
                        result.qualityScore?.requiresReplacement == true,
                        "\(model.rawValue) required replacement for \(thread.name) / \(step.name)."
                    )
                    XCTAssertNotEqual(
                        result.relevance?.verdict,
                        "fail",
                        "\(model.rawValue) failed relevance for \(thread.name) / \(step.name)."
                    )
                    XCTAssertTrue(
                        defects.isEmpty,
                        "\(model.rawValue) failed the core gate for \(thread.name) / \(step.name): \(defects.joined(separator: ", "))"
                    )

                    if step.expectsContextCarryover {
                        XCTAssertNotEqual(
                            result.relevance?.verdict,
                            "fail",
                            "\(model.rawValue) should keep context across \(thread.name) / \(step.name)."
                        )
                    }
                }
            }

            if let batchURL = ResponseExporter.exportForEvaluation(
                results: modelResults,
                batchName: "FlashTierGate_\(model.rawValue)",
                outputDirectory: exportDirectory
            ) {
                print("📁 \(model.rawValue) gate export: \(batchURL.path)")
            }

            let duplicateIssues = TestQualityRules.duplicateNormalizedReplyIssues(
                in: modelResults.filter { $0.metadata.utteranceIntent != UtteranceIntent.question.displayName }
            )
            XCTAssertTrue(
                duplicateIssues.isEmpty,
                "\(model.rawValue) reused the same conversational micro-reply: \(duplicateIssues.joined(separator: " | "))"
            )

            let slowMicroReplies = modelResults.filter {
                ($0.metadata.policy.band.lowercased().contains("micro") || $0.metadata.questionCategory == QuestionCategory.smallTalk.displayName) &&
                $0.metadata.latencyMs > 10_000
            }
            for outlier in slowMicroReplies {
                print("⚠️ Reliability outlier [\(model.rawValue)] \(outlier.metadata.questionCategory) \(outlier.metadata.utteranceIntent): \(outlier.metadata.latencyMs)ms")
            }
        }

        if let reportURL = ResponseExporter.exportComprehensiveReport(
            resultsByDimension: ["FlashTierGate": allResults],
            conversationThreads: [],
            outputDirectory: exportDirectory
        ) {
            print("📊 Flash-tier DOCX report: \(reportURL.path)")
            XCTAssertTrue(FileManager.default.fileExists(atPath: reportURL.path), "DOCX report should exist")
        }

        if let jsonURL = ResponseExporter.exportAsJSON(results: allResults, outputDirectory: exportDirectory) {
            print("📋 Flash-tier JSON export: \(jsonURL.path)")
            XCTAssertTrue(FileManager.default.fileExists(atPath: jsonURL.path), "JSON export should exist")
        }

        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
    }

    private func coreGateThreads() -> [GateThread] {
        let interviewProfile = TestProfiles.softwareEngineer(
            tone: .balanced,
            length: .detailed,
            meetingType: .interview
        )
        let clientProfile = TestProfiles.softwareEngineer(
            tone: .balanced,
            length: .detailed,
            meetingType: .clientCall
        )
        let casualProfile = TestProfiles.softwareEngineer(
            tone: .casual,
            length: .concise,
            meetingType: .casual
        )

        return [
            GateThread(
                name: "TechnicalFollowUp",
                steps: [
                    GateStep(
                        name: "TechnicalQuestion",
                        profile: interviewProfile,
                        question: "How would you optimize a slow database query in production without causing more downtime?",
                        category: .technical,
                        intent: .question,
                        expectsContextCarryover: false
                    ),
                    GateStep(
                        name: "MetricsFollowUp",
                        profile: interviewProfile,
                        question: "What metrics did you use to measure success?",
                        category: .unknown,
                        intent: .question,
                        expectsContextCarryover: true
                    )
                ]
            ),
            GateThread(
                name: "BehavioralAcknowledgement",
                steps: [
                    GateStep(
                        name: "BehavioralQuestion",
                        profile: interviewProfile,
                        question: "Tell me about a time you had to resolve conflict on a cross-functional project.",
                        category: .behavioral,
                        intent: .question,
                        expectsContextCarryover: false
                    ),
                    GateStep(
                        name: "Acknowledgement",
                        profile: interviewProfile,
                        question: "That's interesting, thanks for sharing that.",
                        category: .unknown,
                        intent: .acknowledgement,
                        expectsContextCarryover: true
                    )
                ]
            ),
            GateThread(
                name: "ClientCall",
                steps: [
                    GateStep(
                        name: "ClientCallPlainLanguage",
                        profile: clientProfile,
                        question: "Explain your distributed systems experience to a client who mainly cares about reliability and business impact.",
                        category: .technical,
                        intent: .question,
                        expectsContextCarryover: false
                    )
                ]
            ),
            GateThread(
                name: "CasualSmallTalk",
                steps: [
                    GateStep(
                        name: "SmallTalk",
                        profile: casualProfile,
                        question: "How's your day going?",
                        category: .smallTalk,
                        intent: .question,
                        expectsContextCarryover: false
                    )
                ]
            ),
            GateThread(
                name: "TransitionReadiness",
                steps: [
                    GateStep(
                        name: "TransitionReadiness",
                        profile: interviewProfile,
                        question: "Alright, let's switch gears and talk about your technical experience.",
                        category: .unknown,
                        intent: .instruction,
                        expectsContextCarryover: false
                    )
                ]
            )
        ]
    }

    private func executeTestSync(
        profile: UserProfile,
        question: String,
        category: QuestionCategory,
        intent: UtteranceIntent,
        modelOverride: GeminiModel
    ) -> ResponseTestResult {
        let expectation = XCTestExpectation(description: "Wait for response from \(modelOverride.rawValue)")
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
            XCTFail("Response generation timed out for \(modelOverride.rawValue) / \(question.prefix(60))")
            return ResponseTestResult(
                response: "ERROR: Response generation failed or timed out",
                metadata: ResponseMetadata(
                    timestamp: Date(),
                    profileRole: profile.role,
                    profileExperienceLevel: profile.experienceLevel,
                    profileMeetingType: profile.meetingType.displayName,
                    profileTone: profile.tone.displayName,
                    profileLength: profile.length.displayName,
                    utteranceIntent: intent.displayName,
                    useBulletPoints: profile.useBulletPoints,
                    simpleLanguage: profile.simpleLanguage,
                    model: modelOverride.rawValue,
                    question: question,
                    questionCategory: category.displayName,
                    inputTokens: 0,
                    outputTokens: 0,
                    policy: ResponseMetadata.PolicySnapshot(
                        band: "unknown",
                        minWords: 0,
                        maxWords: 0,
                        maxSentences: 0,
                        maxOutputTokens: 0
                    ),
                    latencyMs: 0
                ),
                qualityScore: nil,
                relevance: .init(score: 0, verdict: "fail", notes: ["Response timed out."])
            )
        }

        return result
    }

    private func clearContext() {
        MainActor.assumeIsolated {
            ConversationContextManager.shared.clear()
        }
    }
}
