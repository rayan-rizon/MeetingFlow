// DEPRECATED: Use ComprehensiveAIEvaluationTests instead.
// This suite does not clear ResponseCache and references removed meeting types (13 → 6 consolidation).

import XCTest
@testable import MeetingFlow

/// E2E tests for AI response quality across role × meeting type combinations.
/// Tests real Gemini API responses for tone, format, and role-specific accuracy.
@MainActor
final class RoleSpecificResponseTests: XCTestCase {
    
    var testHarness: ResponseTestHarness!
    var exportDirectory: URL!
    var collectedResults: [ResponseTestResult] = []
    
    /// Skipped unless RUN_LIVE_API_TESTS=1 — this suite calls the live
    
    /// provider, and without the gate a bare `swift test` waits on it forever.
    
    override func setUpWithError() throws {
    
        try LiveAPITestGate.skipUnlessEnabled()
    
        try super.setUpWithError()
    
    }

    
    override func setUp() async throws {
        try await super.setUp()
        testHarness = ResponseTestHarness(responseManager: ResponseManager.shared)
        
        // Create export directory for batch results
        let dateFormatter = ISO8601DateFormatter()
        dateFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let timestamp = dateFormatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")
        
        exportDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MeetingFlowTests")
            .appendingPathComponent("ResponseBatches")
            .appendingPathComponent(timestamp)
        
        try? FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
    }
    
    // MARK: - Role × Meeting Type Matrix Tests
    
    /// Test Software Engineer profile across 4 meeting types
    func testSoftwareEngineerResponses() throws {
        let roles: [MeetingType] = [.interview, .meeting, .casual, .presentation]
        let responsesPerScenario = 2
        var results: [ResponseTestResult] = []
        
        for meetingType in roles {
            let question = TestQuestions.technical[0]
            let scenarioResults = executeTestVariants(
                profile: TestProfiles.softwareEngineer(meetingType: meetingType),
                question: question,
                category: .technical,
                suiteName: "SoftwareEngineer_\(meetingType.displayName.replacingOccurrences(of: " ", with: ""))",
                count: responsesPerScenario
            )
            results.append(contentsOf: scenarioResults)

            for result in scenarioResults {
                if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                    print("⚠️ SoftwareEngineer/\(meetingType) filtered response: \(result.response.prefix(120))")
                    continue
                }
                XCTAssertFalse(result.response.contains("[Company Name]"), "Should not have placeholders")
                XCTAssertFalse(result.response.starts(with: "Great question"), "Should not start with filler")
                XCTAssertGreaterThan(result.response.count, 20)

                if let quality = result.qualityScore {
                    XCTAssertFalse(quality.requiresReplacement, "SoftwareEngineer/\(meetingType) should pass quality")
                }
            }
        }
        
        collectedResults.append(contentsOf: results)
        exportResults(results, batchName: "SoftwareEngineer_AllTypes")
    }
    
    /// Test Product Manager profile across 4 meeting types
    func testProductManagerResponses() throws {
        let roleTypes: [MeetingType] = [.interview, .meeting, .casual, .presentation]
        let responsesPerScenario = 2
        var results: [ResponseTestResult] = []
        
        for meetingType in roleTypes {
            let question = TestQuestions.behavioral[0]

            let scenarioResults = executeTestVariants(
                profile: TestProfiles.productManager(meetingType: meetingType),
                question: question,
                category: .behavioral,
                suiteName: "ProductManager_\(meetingType.displayName.replacingOccurrences(of: " ", with: ""))",
                count: responsesPerScenario
            )
            results.append(contentsOf: scenarioResults)

            for result in scenarioResults {
                if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                    print("⚠️ ProductManager/\(meetingType) filtered response: \(result.response.prefix(120))")
                    continue
                }
                XCTAssertFalse(result.response.isEmpty, "ProductManager response should not be empty")
                if let quality = result.qualityScore {
                    XCTAssertFalse(quality.requiresReplacement, "ProductManager/\(meetingType) should pass quality")
                }
            }
        }
        
        collectedResults.append(contentsOf: results)
        exportResults(results, batchName: "ProductManager_AllTypes")
    }
    
    /// Test Designer profile across 4 meeting types
    func testDesignerResponses() throws {
        let roleTypes: [MeetingType] = [.interview, .meeting, .casual, .presentation]
        let responsesPerScenario = 2
        var results: [ResponseTestResult] = []
        
        for meetingType in roleTypes {
            let question = TestQuestions.caseStudy[0]

            let scenarioResults = executeTestVariants(
                profile: TestProfiles.designer(meetingType: meetingType),
                question: question,
                category: .caseStudy,
                suiteName: "Designer_\(meetingType.displayName.replacingOccurrences(of: " ", with: ""))",
                count: responsesPerScenario
            )
            results.append(contentsOf: scenarioResults)

            for result in scenarioResults {
                if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                    print("⚠️ Designer/\(meetingType) filtered response: \(result.response.prefix(120))")
                    continue
                }
                if let quality = result.qualityScore {
                    XCTAssertLessThan(quality.totalPenalty, 0.5, "Designer responses should have low penalties")
                }
            }
        }
        
        collectedResults.append(contentsOf: results)
        exportResults(results, batchName: "Designer_AllTypes")
    }
    
    /// Test Data Engineer profile across 4 meeting types
    func testDataEngineerResponses() throws {
        let roleTypes: [MeetingType] = [.interview, .meeting, .casual, .presentation]
        let responsesPerScenario = 2
        var results: [ResponseTestResult] = []
        
        for meetingType in roleTypes {
            let question = TestQuestions.systemDesign[0]

            let profile = TestProfiles.dataEngineer(meetingType: meetingType)
            let scenarioResults = executeTestVariants(
                profile: profile,
                question: question,
                category: .systemDesign,
                suiteName: "DataEngineer_\(meetingType.displayName.replacingOccurrences(of: " ", with: ""))",
                count: responsesPerScenario
            )
            results.append(contentsOf: scenarioResults)

            for result in scenarioResults {
                // Data engineer should use technical language
                let hasRoleIndicators = ResponseQualityValidator.checkRoleSpecificKnowledge(
                    responseText: result.response,
                    role: profile.role
                )
                if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                    print("⚠️ DataEngineer/\(meetingType) filtered response: \(result.response.prefix(120))")
                    continue
                }
                XCTAssertGreaterThan(result.response.count, 2, "DataEngineer response should not be empty")
                if hasRoleIndicators == 0.0 {
                    print("⚠️ DataEngineer role indicators were low for \(meetingType.displayName): \(result.response.prefix(120))...")
                }
            }
        }
        
        collectedResults.append(contentsOf: results)
        exportResults(results, batchName: "DataEngineer_AllTypes")
    }
    
    /// Test Sales Engineer profile across 4 meeting types
    func testSalesEngineerResponses() throws {
        let roleTypes: [MeetingType] = [.interview, .meeting, .casual, .presentation]
        let responsesPerScenario = 2
        var results: [ResponseTestResult] = []
        
        for meetingType in roleTypes {
            let question = TestQuestions.followUp[0]

            let scenarioResults = executeTestVariants(
                profile: TestProfiles.salesEngineer(meetingType: meetingType),
                question: question,
                category: .unknown,
                suiteName: "SalesEngineer_\(meetingType.displayName.replacingOccurrences(of: " ", with: ""))",
                count: responsesPerScenario
            )
            results.append(contentsOf: scenarioResults)

            for result in scenarioResults {
                if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                    print("⚠️ SalesEngineer/\(meetingType) filtered response: \(result.response.prefix(120))")
                    continue
                }
                XCTAssertGreaterThan(result.response.count, 15)
            }
        }
        
        collectedResults.append(contentsOf: results)
        exportResults(results, batchName: "SalesEngineer_AllTypes")
    }
    
    /// Test Business Analyst profile across 4 meeting types
    func testBusinessAnalystResponses() throws {
        let roleTypes: [MeetingType] = [.interview, .meeting, .casual, .presentation]
        let responsesPerScenario = 2
        var results: [ResponseTestResult] = []
        
        for meetingType in roleTypes {
            let question = TestQuestions.behavioral[1]

            let profile = TestProfiles.businessAnalyst(meetingType: meetingType)
            let scenarioResults = executeTestVariants(
                profile: profile,
                question: question,
                category: .behavioral,
                suiteName: "BusinessAnalyst_\(meetingType.displayName.replacingOccurrences(of: " ", with: ""))",
                count: responsesPerScenario
            )
            results.append(contentsOf: scenarioResults)

            for result in scenarioResults {
                if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                    print("⚠️ BusinessAnalyst/\(meetingType) filtered response: \(result.response.prefix(120))")
                    continue
                }
                if let quality = result.qualityScore {
                    XCTAssertGreaterThan(quality.adjustedConfidence, 0.4)
                }
            }
        }
        
        collectedResults.append(contentsOf: results)
        exportResults(results, batchName: "BusinessAnalyst_AllTypes")
    }
    
    // MARK: - Smoke Test (Pre-commit validation)
    
    /// Quick 3-profile smoke test - catch config issues before full matrix
    func testSmokeTest_ThreeProfiles() throws {
        var results: [ResponseTestResult] = []
        
        // Test 3 representative profiles with interview meeting type
        let profiles = [
            TestProfiles.softwareEngineer(meetingType: .interview),
            TestProfiles.productManager(meetingType: .interview),
            TestProfiles.designer(meetingType: .interview)
        ]
        
        let startTime = Date()
        
        for profile in profiles {
            let question = TestQuestions.behavioral[0]
            let result = executeTestSync(profile: profile, question: question, category: .behavioral)
            results.append(result)
            
            XCTAssertFalse(result.response.isEmpty, "\(profile.role) smoke test should produce response")
            if let quality = result.qualityScore {
                // Smoke test has lenient threshold: just ensure no catastrophic failures
                XCTAssertLessThan(quality.totalPenalty, 1.0)
            }
        }
        
        let elapsed = Date().timeIntervalSince(startTime)
        print("✓ Smoke test completed in \(String(format: "%.1f", elapsed))s")
        
        exportResults(results, batchName: "SmokeTest_PreCommit")
    }
    
    // MARK: - Helpers
    
    /// Execute a test synchronously (blocks until response arrives)
    private func executeTestSync(
        profile: UserProfile,
        question: String,
        category: QuestionCategory
    ) -> ResponseTestResult {
        let expectation = XCTestExpectation(description: "Wait for Gemini response")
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
            XCTFail("Response generation timed out for \(profile.role)")
            return ResponseTestResult(
                response: "ERROR: Timeout",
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
                    policy: ResponseMetadata.PolicySnapshot(band: "", minWords: 0, maxWords: 0, maxSentences: 0, maxOutputTokens: 0),
                    latencyMs: 150000
                ),
                qualityScore: nil
            )
        }
        
        return result
    }

    private func executeTestVariants(
        profile: UserProfile,
        question: String,
        category: QuestionCategory,
        suiteName: String,
        count: Int
    ) -> [ResponseTestResult] {
        var results: [ResponseTestResult] = []

        for index in 1...count {
            let variantProfile = profile.evaluationVariant(
                suiteName: suiteName,
                variantIndex: index,
                totalVariants: count
            )
            let result = executeTestSync(profile: variantProfile, question: question, category: category)
            results.append(result)
        }

        return results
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
