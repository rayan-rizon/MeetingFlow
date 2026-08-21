import XCTest
@testable import MeetingFlow

/// Small, opt-in production-backed matrix for the final macOS settings release gate.
/// Six unique scenarios cover every release-selectable answer model, all response tones,
/// all response lengths, both formatting toggles, and representative meeting types.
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
    }

    func testBoundedSettingsAndModelMatrix() throws {
        guard ProcessInfo.processInfo.environment["RUN_RELEASE_AI_EVALUATION"] == "1" else {
            throw XCTSkip("Set RUN_RELEASE_AI_EVALUATION=1 to spend credits on the eight-call release matrix.")
        }

        waitForRestoredSession()
        if !SupabaseService.shared.isAuthenticated,
           let accessToken = ProcessInfo.processInfo.environment["TEST_SUPABASE_ACCESS_TOKEN"],
           !accessToken.isEmpty {
            installEphemeralSession(
                accessToken: accessToken,
                refreshToken: ProcessInfo.processInfo.environment["TEST_SUPABASE_REFRESH_TOKEN"]
            )
        }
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
            XCTAssertFalse(result.qualityScore?.requiresReplacement == true, "\(scenario.name) failed the quality gate")
            if let fragment = scenario.requiredFragment {
                XCTAssertTrue(result.response.localizedCaseInsensitiveContains(fragment), "\(scenario.name) ignored required context: \(fragment)")
            }
        }

        let outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MeetingFlowTests/ReleaseSettingsAI", isDirectory: true)
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        if let exportURL = ResponseExporter.exportAsJSON(results: results, outputDirectory: outputDirectory) {
            print("RELEASE_AI_JSON=\(exportURL.path)")
        }

        XCTAssertEqual(results.count, 6, "The paid release gate must remain capped at six scenarios")
        XCTAssertEqual(Set(results.map(\.metadata.model)).count, 2, "Every release-selectable primary model must return once")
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

    private func installEphemeralSession(accessToken: String, refreshToken: String?) {
        let expectation = XCTestExpectation(description: "Install ephemeral authenticated session")
        Task {
            await SupabaseService.shared.installEphemeralTestSession(
                accessToken: accessToken,
                refreshToken: refreshToken
            )
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 15)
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
            Scenario(name: "flash-formal-concise-context", profile: profile("formal", meetingType: .interview, tone: .formal, length: .concise, bullets: true, simple: false, extraContext: "A recent caching project reduced p95 latency by exactly 35%. Use that fact when relevant."), question: "Tell me about a time you improved a slow production system.", category: .behavioral, intent: .question, model: .gemini25Flash, requiredFragment: "35%"),
            Scenario(name: "flash-casual-comprehensive-simple-spanish", profile: profile("brainstorm", meetingType: .brainstorming, tone: .casual, length: .comprehensive, bullets: false, simple: true, language: "es"), question: "Ayúdanos a proponer formas prácticas de hacer útiles las notas compartidas después de una reunión.", category: .caseStudy, intent: .question, model: .gemini25Flash, requiredFragment: nil),
            Scenario(name: "flash-client-executive-override", profile: profile("client", meetingType: .clientCall, tone: .executive, length: .detailed, bullets: true, simple: false), question: "A customer says our last update broke their workflow. How should I respond on the call?", category: .roleplay, intent: .question, model: .gemini25Flash, requiredFragment: nil),
            Scenario(name: "flash-technical-presentation", profile: profile("presentation", meetingType: .presentation, tone: .technical, length: .detailed, bullets: false, simple: false), question: "Explain hybrid vector and keyword search to an engineering audience.", category: .technical, intent: .instruction, model: .gemini25Flash, requiredFragment: nil),
            Scenario(name: "flash-lite-balanced-concise", profile: profile("meeting", meetingType: .meeting, tone: .balanced, length: .concise, bullets: true, simple: true), question: "Can we move the release review to Thursday afternoon?", category: .unknown, intent: .scheduling, model: .gemini25FlashLite, requiredFragment: nil),
            Scenario(name: "flash-system-design", profile: profile("system", meetingType: .interview, tone: .technical, length: .detailed, bullets: false, simple: false), question: "Design a multi-tenant notification service that handles retries without sending duplicates.", category: .systemDesign, intent: .question, model: .gemini25Flash, requiredFragment: nil)
        ]
    }
}
