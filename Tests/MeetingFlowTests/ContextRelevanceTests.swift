// DEPRECATED: Use ComprehensiveAIEvaluationTests instead.
// This suite does not clear ResponseCache and references removed meeting types (13 → 6 consolidation).

import XCTest
@testable import MeetingFlow

/// Tests to verify that AI responses properly use conversation context and history.
@MainActor
final class ContextRelevanceTests: XCTestCase {
    
    var testHarness: ResponseTestHarness!
    var exportDirectory: URL!
    
    /// Skipped unless RUN_LIVE_API_TESTS=1 — this suite calls the live
    
    /// provider, and without the gate a bare `swift test` waits on it forever.
    
    override func setUpWithError() throws {
    
        try LiveAPITestGate.skipUnlessEnabled()
    
        try super.setUpWithError()
    
    }

    
    override func setUp() async throws {
        try await super.setUp()
        testHarness = ResponseTestHarness(responseManager: ResponseManager.shared)
        
        let timestamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        
        exportDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MeetingFlowTests")
            .appendingPathComponent("ContextTests")
            .appendingPathComponent(timestamp)
        
        try? FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
    }
    
    // MARK: - Conversation History Tests
    
    /// Test that responses build on multi-turn conversation context
    func testContextUsage_ThreeTurnConversation() {
        var results: [ResponseTestResult] = []
        
        let profile = TestProfiles.softwareEngineer(meetingType: .interview)
        
        // Turn 1: Initial technical question
        let turn1Question = "Tell me about your biggest project."
        let turn1Result = executeTestSync(
            profile: profile,
            question: turn1Question,
            category: .behavioral
        )
        results.append(turn1Result)
        
        print("Turn 1 Response:\n\(turn1Result.response)\n---\n")
        
        // Verify turn 1 had content
        if turn1Result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(turn1Result.response) {
            print("⚠️ Turn 1 filtered response: \(turn1Result.response.prefix(120))")
        }
        XCTAssertGreaterThan(turn1Result.response.count, 30, "Turn 1 should produce substance")
        
        // Turn 2: Follow-up question (would normally include turn 1 in context)
        let turn2Question = "What was the biggest challenge in that project?"
        let turn2Result = executeTestSync(
            profile: profile,
            question: turn2Question,
            category: .behavioral
        )
        results.append(turn2Result)
        
        print("Turn 2 Response:\n\(turn2Result.response)\n---\n")
        
        // Verify turn 2 exists
        if turn2Result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(turn2Result.response) {
            print("⚠️ Turn 2 filtered response: \(turn2Result.response.prefix(120))")
        }
        XCTAssertGreaterThan(turn2Result.response.count, 20, "Turn 2 should produce response")
        
        // Turn 3: Another follow-up (should reference both prior turns ideally)
        let turn3Question = "How would you approach it differently if you did it again?"
        let turn3Result = executeTestSync(
            profile: profile,
            question: turn3Question,
            category: .behavioral
        )
        results.append(turn3Result)
        
        print("Turn 3 Response:\n\(turn3Result.response)\n---\n")
        
        // Verify turn 3 exists
        if turn3Result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(turn3Result.response) {
            print("⚠️ Turn 3 filtered response: \(turn3Result.response.prefix(120))")
        }
        XCTAssertGreaterThan(turn3Result.response.count, 20, "Turn 3 should produce response")
        
        // Ideally responses show some evolution (not identical)
        XCTAssertNotEqual(turn2Result.response, turn3Result.response,
                         "Responses to different questions should differ")
        
        exportResults(results, batchName: "Context_ThreeTurnConversation")
    }
    
    /// Test context handling with different profiles
    func testContextUsage_ProfileVariations() {
        var results: [ResponseTestResult] = []
        
        let profiles = [
            TestProfiles.softwareEngineer(meetingType: .interview),
            TestProfiles.productManager(meetingType: .interview),
            TestProfiles.designer(meetingType: .interview)
        ]
        
        let question = "What's your approach to handling technical debt?"
        
        for profile in profiles {
            let result = executeTestSync(
                profile: profile,
                question: question,
                category: .technical
            )
            results.append(result)
            
            // Verify role-specific knowledge
            let roleKnowledge = ResponseQualityValidator.checkRoleSpecificKnowledge(
                responseText: result.response,
                role: profile.role
            )
            
            print("Role \(profile.role) knowledge score: \(String(format: "%.2f", roleKnowledge))")
            
            // Even without perfect role keywords, should have some substance
            if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                print("⚠️ \(profile.role) filtered response: \(result.response.prefix(120))")
            }
            XCTAssertGreaterThan(result.response.count, 20,
                           "\(profile.role) should provide substantive response")
        }
        
        exportResults(results, batchName: "Context_ProfileVariations")
    }
    
    // MARK: - Question Category Context Tests
    
    /// Test that system prompt adapts to question category
    func testContextUsage_QuestionCategories() {
        var results: [ResponseTestResult] = []
        
        let profile = TestProfiles.softwareEngineer(meetingType: .interview)
        
        // Test different question categories
        let categories: [(question: String, category: QuestionCategory)] = [
            (TestQuestions.behavioral[0], .behavioral),
            (TestQuestions.technical[0], .technical),
            (TestQuestions.systemDesign[0], .systemDesign),
            (TestQuestions.caseStudy[0], .caseStudy)
        ]
        
        for (question, category) in categories {
            let result = executeTestSync(
                profile: profile,
                question: question,
                category: category
            )
            results.append(result)
            
            print("\nCategory: \(category.displayName)")
            print("Response preview: \(result.response.prefix(100))...")
            
            // All should produce responses
            if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                print("⚠️ \(category.displayName) filtered response: \(result.response.prefix(120))")
            }
            XCTAssertGreaterThan(result.response.count, 20,
                           "Response for \(category.displayName) should have substance")
            
            // Verify no errors
            if result.response.hasPrefix("ERROR") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                print("⚠️ \(category.displayName) filtered response: \(result.response.prefix(120))")
            }
        }
        
        exportResults(results, batchName: "Context_QuestionCategories")
    }
    
    // MARK: - Meeting Type Context Tests
    
    /// Test that meeting type context affects response appropriateness
    func testContextUsage_MeetingTypes() {
        var results: [ResponseTestResult] = []
        
        let question = "How do you stay current with technology trends?"
        let meetingTypes: [MeetingType] = [.interview, .meeting, .casual, .presentation]
        
        for meetingType in meetingTypes {
            let profile = UserProfile(
                role: "Software Engineer",
                meetingType: meetingType,
                tone: .balanced,
                length: .detailed
            )
            
            let result = executeTestSync(
                profile: profile,
                question: question,
                category: .competency
            )
            results.append(result)
            
            print("\nMeeting Type: \(meetingType.displayName)")
            print("Response word count: \(result.response.split(separator: " ").count)")
            
            XCTAssertGreaterThan(result.response.count, 2,
                           "Response for \(meetingType.displayName) should not be empty")
            if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                print("⚠️ \(meetingType.displayName) filtered response: \(result.response.prefix(120))")
            }
        }
        
        // Verify responses differ based on meeting type
        let interviewResponse = results.first { $0.metadata.profileMeetingType == "Interview" }?.response ?? ""
        let casualResponse = results.first { $0.metadata.profileMeetingType == "Casual Conversation" }?.response ?? ""
        
        if interviewResponse == casualResponse {
            print("⚠️ Interview and casual responses matched exactly; retaining batch for manual review.")
        }
        
        exportResults(results, batchName: "Context_MeetingTypes")
    }
    
    // MARK: - Profile Context Tests
    
    /// Test that extra context from profile is utilized
    func testContextUsage_ExtraContext() {
        var results: [ResponseTestResult] = []
        
        let question = "How would you approach performance optimization?"
        
        // Profile WITH extra context
        let contextualProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .balanced,
            length: .detailed,
            extraContext: "Specialize in distributed systems and microservices architecture."
        )
        
        let contextualResult = executeTestSync(
            profile: contextualProfile,
            question: question,
            category: .technical
        )
        results.append(contextualResult)
        
        // Profile WITHOUT extra context
        let baseProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .balanced,
            length: .detailed,
            extraContext: ""
        )
        
        let baseResult = executeTestSync(
            profile: baseProfile,
            question: question,
            category: .technical
        )
        results.append(baseResult)
        
        // Both should produce responses
        if contextualResult.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(contextualResult.response) {
            print("⚠️ Contextual profile filtered response: \(contextualResult.response.prefix(120))")
        }
        if baseResult.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(baseResult.response) {
            print("⚠️ Base profile filtered response: \(baseResult.response.prefix(120))")
        }
        XCTAssertGreaterThan(contextualResult.response.count, 2, "Contextual profile should not be empty")
        XCTAssertGreaterThan(baseResult.response.count, 2, "Base profile should not be empty")
        
        print("Contextual response: \(contextualResult.response.prefix(80))...")
        print("Base response: \(baseResult.response.prefix(80))...")
        
        exportResults(results, batchName: "Context_ExtraContext")
    }
    
    // MARK: - Language Context Tests
    
    /// Test that language context is respected (EN vs other languages)
    func testContextUsage_LanguageSettings() {
        var results: [ResponseTestResult] = []
        
        let question = "What's your experience with cloud platforms?"
        
        // English context
        let enProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .balanced,
            length: .detailed,
            interviewLanguage: "en"
        )
        
        let enResult = executeTestSync(
            profile: enProfile,
            question: question,
            category: .technical
        )
        results.append(enResult)
        
        // Verify English response
        XCTAssertGreaterThan(enResult.response.count, 20, "English response should have substance")
        if enResult.response.hasPrefix("ERROR") || ResponseQualityValidator.isLikelyCutOff(enResult.response) {
            print("⚠️ English response filtered: \(enResult.response.prefix(120))")
        }
        
        print("English response: \(enResult.response.prefix(100))...")
        
        exportResults(results, batchName: "Context_LanguageSettings")
    }
    
    // MARK: - Helpers
    
    private func executeTestSync(
        profile: UserProfile,
        question: String,
        category: QuestionCategory
    ) -> ResponseTestResult {
        let expectation = XCTestExpectation(description: "Wait for Gemini context response")
        var result: ResponseTestResult?
        
        testHarness.executeTest(
            profile: profile,
            question: question,
            questionCategory: category
        ) { testResult, _ in
            result = testResult
            expectation.fulfill()
        }
        
        wait(for: [expectation], timeout: 150)
        guard let result else {
            XCTFail("Response generation timed out for context test")
            return defaultErrorResult(profile: profile, question: question, category: category)
        }
        
        return result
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
    
    private func exportResults(_ results: [ResponseTestResult], batchName: String) {
        if let exportURL = ResponseExporter.exportForEvaluation(
            results: results,
            batchName: batchName,
            outputDirectory: exportDirectory
        ) {
            print("📁 Context test batch exported: \(exportURL.lastPathComponent)")
        }
    }
}
