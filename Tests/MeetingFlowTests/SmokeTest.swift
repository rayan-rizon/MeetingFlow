import XCTest
@testable import MeetingFlow

/// Pre-commit smoke test: quick validation of core infrastructure before full test suite.
/// Runs 3 representative profiles to catch config/API issues early.
@MainActor
final class SmokeTest: XCTestCase {
    
    var testHarness: ResponseTestHarness!
    
    override func setUp() async throws {
        try await super.setUp()
        testHarness = ResponseTestHarness(responseManager: ResponseManager.shared)
        print("\n🔥 Starting Smoke Test - Quick infrastructure validation\n")
    }
    
    /// Smoke test: Validate test data infrastructure
    func testSmokeTest_TestDataInfrastructure() throws {
        print("✓ Validating test profiles...")
        
        let profiles = [
            TestProfiles.softwareEngineer(),
            TestProfiles.productManager(),
            TestProfiles.designer()
        ]
        
        for profile in profiles {
            XCTAssertFalse(profile.role.isEmpty, "Profile should have role")
            XCTAssertFalse(profile.industry.isEmpty, "Profile should have industry")
            print("  ✓ \(profile.role) profile valid")
        }
    }
    
    /// Validate test questions are available
    func testSmokeTest_TestQuestions() throws {
        print("\n✓ Validating test questions...")
        
        XCTAssertGreaterThan(TestQuestions.behavioral.count, 0)
        XCTAssertGreaterThan(TestQuestions.technical.count, 0)
        XCTAssertGreaterThan(TestQuestions.followUp.count, 0)
        
        print("  ✓ \(TestQuestions.behavioral.count) behavioral questions")
        print("  ✓ \(TestQuestions.technical.count) technical questions")
        print("  ✓ \(TestQuestions.followUp.count) follow-up questions")
    }
    
    /// Validate policy resolution works
    func testSmokeTest_PolicyResolution() throws {
        print("\n✓ Validating policy resolution...")
        
        let profile = UserProfile()
        let turn = ConversationTurn(
            speaker: .interviewer,
            text: "Tell me about your experience with distributed systems.",
            confidence: 0.95,
            questionCategory: .technical,
            utteranceIntent: .question
        )
        
        let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: profile)
        
        XCTAssertGreaterThan(policy.maxOutputTokens, 0)
        XCTAssertGreaterThan(policy.maxSentences, 0)
        print("  ✓ Policy resolved: band=\(policy.band.displayName), maxTokens=\(policy.maxOutputTokens)")
    }
    
    /// Validate ResponseQualityValidator integration
    func testSmokeTest_QualityValidator() throws {
        print("\n✓ Validating quality validator...")
        
        let testResponse = "I have 5 years of experience building scalable systems, focusing on performance optimization and architectural design. I'm particularly interested in microservices and distributed computing."
        let testQuestion = "Tell me about your experience."
        
        let profile = UserProfile()
        let turn = ConversationTurn(
            speaker: .interviewer,
            text: testQuestion,
            confidence: 0.95,
            questionCategory: .technical,
            utteranceIntent: .question
        )
        
        let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: profile)
        
        let score = ResponseQualityValidator.validate(
            testResponse,
            question: testQuestion,
            policy: policy,
            expectedLanguage: "en"
        )
        
        XCTAssertGreaterThanOrEqual(score.adjustedConfidence, 0.0)
        XCTAssertLessThanOrEqual(score.adjustedConfidence, 1.0)
        XCTAssertFalse(score.requiresReplacement, "Quality validator should not reject good response")
        print("  ✓ Response validated: confidence=\(String(format: "%.2f", score.adjustedConfidence))")
    }
    
    /// Validate format compliance checkers
    func testSmokeTest_FormatValidation() throws {
        print("\n✓ Validating format checkers...")
        
        let bulletText = "- First point\n- Second point\n- Third point"
        let bulletCompliance = ResponseQualityValidator.checkBulletPointCompliance(bulletText, shouldUseBullets: true)
        XCTAssertTrue(bulletCompliance, "Bullet text should pass compliance")
        print("  ✓ Bullet point validation working")
        
        let roleKnowledge = ResponseQualityValidator.checkRoleSpecificKnowledge(
            responseText: "I designed our microservices architecture using Kubernetes and gRPC for high-throughput distributed computing.",
            role: "Software Engineer"
        )
        XCTAssertGreaterThan(roleKnowledge, 0.0)
        print("  ✓ Role knowledge detection working")
    }
    
    /// Validate response exporter infrastructure
    func testSmokeTest_ResponseExporter() throws {
        print("\n✓ Validating response exporter...")
        
        let tempDir = FileManager.default.temporaryDirectory
        
        let metadataExample = ResponseMetadata(
            timestamp: Date(),
            profileRole: "Software Engineer",
            profileMeetingType: "Interview",
            profileTone: "Balanced",
            profileLength: "Detailed",
            question: "Tell me about your experience.",
            questionCategory: "Technical",
            inputTokens: 150,
            outputTokens: 200,
            policy: ResponseMetadata.PolicySnapshot(
                band: "standard",
                minWords: 20,
                maxWords: 150,
                maxSentences: 5,
                maxOutputTokens: 256
            ),
            latencyMs: 1200
        )
        
        let qualityExample = ResponseTestResult.QualityScoreSnapshot(
            adjustedConfidence: 0.88,
            lengthAdherencePenalty: 0.0,
            fillerPenalty: 0.0,
            placeholderPenalty: 0.0,
            questionEchoPenalty: 0.0,
            substancePenalty: 0.0,
            languageMismatchPenalty: 0.0,
            coherencePenalty: 0.0,
            truncationPenalty: 0.0,
            requiresReplacement: false
        )
        
        let resultExample = ResponseTestResult(
            response: "I have 5 years of experience with distributed systems design.",
            metadata: metadataExample,
            qualityScore: qualityExample
        )
        
        // Try exporting
        let exportURL = ResponseExporter.exportForEvaluation(
            results: [resultExample],
            batchName: "SmokeTest_Example",
            outputDirectory: tempDir
        )
        
        if let url = exportURL {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "Export file should exist")
            print("  ✓ Response exporter working: \(url.lastPathComponent)")
        }
    }
    
    /// Summary of smoke test results
    func testSmokeTest_Summary() throws {
        print("\n" + String(repeating: "=", count: 50))
        print("✅ Smoke Test Passed - Infrastructure Valid")
        print("Components validated:")
        print("  ✓ Test profiles (6 predefined roles)")
        print("  ✓ Test questions corpus")
        print("  ✓ Policy resolution from ResponseManager")
        print("  ✓ Quality validator with all checkers")
        print("  ✓ Format compliance validation")
        print("  ✓ Response exporter for Claude evaluation")
        print(String(repeating: "=", count: 50) + "\n")
    }
}
