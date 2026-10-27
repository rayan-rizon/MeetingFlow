import XCTest
import NaturalLanguage
@testable import MeetingFlow

/// Small, opt-in production-backed matrix for the final macOS settings release gate.
/// Five English primary-model scenarios exercise settings and meeting modes.
/// One exact-fact fallback scenario keeps the deployed alternate path covered.
@MainActor
final class ReleaseSettingsAIEvaluationTests: XCTestCase {
    private struct Scenario {
        let name: String
        let profile: UserProfile
        let question: String
        let category: QuestionCategory
        let intent: UtteranceIntent
        let model: GeminiModel
        let requiredFragment: String?
        let forbiddenFragments: [String]
        let minimumWords: Int
        let maximumWords: Int?
    }

    func testBoundedSettingsAndModelMatrix() throws {
        guard ProcessInfo.processInfo.environment["RUN_RELEASE_AI_EVALUATION"] == "1" else {
            throw XCTSkip("Set RUN_RELEASE_AI_EVALUATION=1 to spend credits on the bounded English primary/fallback release matrix.")
        }

        waitForRestoredSession()
        guard SupabaseService.shared.isAuthenticated else {
            throw XCTSkip("No existing authenticated Meeting Flow session is available in Keychain.")
        }

        let manager = ProfileManager.shared
        let originalProfileID = manager.activeProfile.id
        let scenarios = makeScenarios()
        let generatedIDs = scenarios.map(\.profile.id)
        let harness = ResponseTestHarness(
            responseManager: .shared,
            requestTimeoutSeconds: 60,
            maxRetries: 1,
            minRequestIntervalSeconds: 1.5
        )

        defer {
            manager.setActiveProfile(id: originalProfileID)
            for id in generatedIDs { manager.deleteProfile(id: id) }
            ConversationContextManager.shared.clear()
        }

        var results: [ResponseTestResult] = []
        for scenario in scenarios {
            ConversationContextManager.shared.clear()
            let result = execute(scenario, using: harness)
            results.append(result)

            print("\n=== RELEASE_AI \(scenario.name) ===")
            print("model=\(result.metadata.model) latency_ms=\(result.metadata.latencyMs) relevance=\(result.relevance?.verdict ?? "unknown")")
            print(result.response)

            XCTAssertFalse(result.response.hasPrefix("ERROR:"), "\(scenario.name) returned an error")
            XCTAssertNotEqual(result.relevance?.verdict, "fail", "\(scenario.name) was not relevant")
            XCTAssertNotNil(result.relevance, "Missing relevance evaluation")
            XCTAssertNotNil(result.qualityScore, "Missing quality evaluation")
            XCTAssertEqual(NLLanguageRecognizer.dominantLanguage(for: result.response), .english, "\(scenario.name) must reply in English")
            XCTAssertFalse(result.qualityScore?.requiresReplacement == true, "\(scenario.name) failed the quality gate")
            if let fragment = scenario.requiredFragment {
                XCTAssertTrue(result.response.localizedCaseInsensitiveContains(fragment), "\(scenario.name) ignored required context: \(fragment)")
            }
            for fragment in scenario.forbiddenFragments {
                XCTAssertFalse(result.response.localizedCaseInsensitiveContains(fragment), "\(scenario.name) changed or contradicted exact context: \(fragment)")
            }
            let wordCount = result.response.split { $0.isWhitespace || $0.isNewline }.count
            XCTAssertGreaterThanOrEqual(wordCount, scenario.minimumWords, "\(scenario.name) was too short for its selected mode")
            if let maximumWords = scenario.maximumWords {
                XCTAssertLessThanOrEqual(wordCount, maximumWords, "\(scenario.name) exceeded its selected mode")
            }
        }

        let outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MeetingFlowTests/ReleaseSettingsAI", isDirectory: true)
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        if let exportURL = ResponseExporter.exportAsJSON(results: results, outputDirectory: outputDirectory) {
            print("RELEASE_AI_JSON=\(exportURL.path)")
        }

        XCTAssertEqual(results.count, 6, "The paid native release gate is capped at six first-attempt English scenarios")
        XCTAssertEqual(Set(results.map(\.metadata.model)), Set([AppConfig.primaryGeminiModel.rawValue, AppConfig.fallbackGeminiModel.rawValue]), "The live gate must exercise current primary and fallback models")
    }

    private func waitForRestoredSession() {
        let expectation = XCTestExpectation(description: "Restore authenticated session")
        Task { @MainActor in
            let deadline = Date().addingTimeInterval(12)
            while SupabaseService.shared.isLoading, Date() < deadline {
                try? await Task.sleep(for: .milliseconds(200))
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 13)
    }

    private func execute(_ scenario: Scenario, using harness: ResponseTestHarness) -> ResponseTestResult {
        let expectation = XCTestExpectation(description: scenario.name)
        var captured: ResponseTestResult?
        harness.executeTest(
            profile: scenario.profile,
            question: scenario.question,
            questionCategory: scenario.category,
            utteranceIntent: scenario.intent,
            modelOverride: scenario.model
        ) { result, _ in
            captured = result
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 75)
        guard let captured else {
            XCTFail("\(scenario.name) timed out")
            fatalError("Release AI evaluation timed out")
        }
        return captured
    }

    private func makeScenarios() -> [Scenario] {
        func profile(
            _ name: String,
            meetingType: MeetingType,
            tone: ResponseTone,
            length: ResponseLength,
            bullets: Bool,
            simple: Bool,
            language: String = "en",
            extraContext: String = ""
        ) -> UserProfile {
            UserProfile(
                profileName: "Release AI - \(name)", industry: "B2B software",
                role: "Product Engineering Lead", experienceLevel: "Senior",
                meetingType: meetingType, tone: tone, length: length,
                useBulletPoints: bullets, simpleLanguage: simple,
                extraContext: extraContext, companyName: "Synthetic Labs",
                jobDescription: "Lead reliable AI meeting products.", interviewLanguage: language
            )
        }

        return [
            Scenario(name: "primary-formal-concise-context", profile: profile("formal", meetingType: .interview, tone: .formal, length: .concise, bullets: true, simple: false, extraContext: "A recent caching project reduced p95 latency by exactly 35%. Use that fact when relevant."), question: "Tell me about a time you improved a slow production system.", category: .behavioral, intent: .question, model: AppConfig.primaryGeminiModel, requiredFragment: "35%", forbiddenFragments: ["37%"], minimumWords: 20, maximumWords: 130),
            Scenario(name: "primary-client-executive-detailed", profile: profile("client", meetingType: .clientCall, tone: .executive, length: .detailed, bullets: true, simple: false), question: "A customer says our last update broke their workflow. How should I respond on the call?", category: .roleplay, intent: .question, model: AppConfig.primaryGeminiModel, requiredFragment: nil, forbiddenFragments: [], minimumWords: 24, maximumWords: 180),
            Scenario(name: "primary-presentation-technical-detailed", profile: profile("presentation", meetingType: .presentation, tone: .technical, length: .detailed, bullets: false, simple: false), question: "Explain hybrid vector and keyword search to an engineering audience.", category: .technical, intent: .instruction, model: AppConfig.primaryGeminiModel, requiredFragment: nil, forbiddenFragments: [], minimumWords: 24, maximumWords: 180),
            Scenario(name: "primary-brainstorm-casual-comprehensive-english", profile: profile("brainstorm", meetingType: .brainstorming, tone: .casual, length: .comprehensive, bullets: false, simple: true, language: "en"), question: "Suggest practical ways to make shared notes useful after a meeting.", category: .caseStudy, intent: .question, model: AppConfig.primaryGeminiModel, requiredFragment: nil, forbiddenFragments: [], minimumWords: 80, maximumWords: 380),
            Scenario(name: "primary-meeting-balanced-concise", profile: profile("meeting", meetingType: .meeting, tone: .balanced, length: .concise, bullets: true, simple: true), question: "What trade-off should we make first when planning a reliable release?", category: .systemDesign, intent: .question, model: AppConfig.primaryGeminiModel, requiredFragment: nil, forbiddenFragments: [], minimumWords: 20, maximumWords: 130),
            Scenario(name: "fallback-exact-profile-fact", profile: profile("fallback", meetingType: .interview, tone: .formal, length: .concise, bullets: false, simple: true, extraContext: "My caching project reduced p95 latency by exactly 35%. Do not invent a different improvement."), question: "What measured improvement did your caching project deliver?", category: .behavioral, intent: .question, model: AppConfig.fallbackGeminiModel, requiredFragment: "35%", forbiddenFragments: ["37%"], minimumWords: 5, maximumWords: 130)
        ]
    }
}
