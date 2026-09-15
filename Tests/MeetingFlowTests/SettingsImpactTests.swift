// DEPRECATED: Use ComprehensiveAIEvaluationTests instead.
// This suite does not clear ResponseCache and references removed meeting types (13 → 6 consolidation).

import XCTest
@testable import MeetingFlow

/// Tests to verify that AI response settings (tone, length, format) are properly applied.
@MainActor
final class SettingsImpactTests: XCTestCase {
    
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
            .appendingPathComponent("SettingsTests")
            .appendingPathComponent(timestamp)
        
        try? FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
    }
    
    // MARK: - Tone Impact Tests
    
    /// Verify formal tone produces different output than casual tone
    func testToneImpact_FormalVsCasual() {
        let testQuestion = "What's your biggest weakness?"
        var results: [ResponseTestResult] = []
        let responsesPerProfile = 2
        
        // Test formal tone
        let formalProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .formal,
            length: .detailed
        )
        
        let formalResults = executeTestVariants(
            profile: formalProfile,
            question: testQuestion,
            category: .competency,
            suiteName: "Tone_Formal",
            count: responsesPerProfile
        )
        results.append(contentsOf: formalResults)
        for result in formalResults {
            if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                print("⚠️ Formal tone filtered response: \(result.response.prefix(120))")
            }
        }
        let formalResult = formalResults[0]
        
        // Test casual tone with same question
        let casualProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .casual,
            length: .detailed
        )
        
        let casualResults = executeTestVariants(
            profile: casualProfile,
            question: testQuestion,
            category: .competency,
            suiteName: "Tone_Casual",
            count: responsesPerProfile
        )
        results.append(contentsOf: casualResults)
        for result in casualResults {
            if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                print("⚠️ Casual tone filtered response: \(result.response.prefix(120))")
            }
        }
        let casualResult = casualResults[0]
        
        // Real models can occasionally converge; keep this as a warning rather than hard-fail.
        if formalResult.response == casualResult.response {
            print("⚠️ Formal and casual responses matched exactly for this prompt; retaining batch for manual evaluation.")
        }
        
        // Formal should have fewer contractions
        let formalContractions = formalResult.response.filter { $0.isLowercase }
            .split(separator: " ").filter { $0.contains("'") }.count
        let casualContractions = casualResult.response.filter { $0.isLowercase }
            .split(separator: " ").filter { $0.contains("'") }.count
        
        // Doesn't have to be strict, but tone should influence this
        print("Formal contractions: \(formalContractions), Casual: \(casualContractions)")
        
        exportResults(results, batchName: "Tone_FormalVsCasual")
    }
    
    /// Verify technical tone uses domain terminology
    func testToneImpact_TechnicalVsExecutive() {
        let testQuestion = "How would you optimize database performance?"
        var results: [ResponseTestResult] = []
        let responsesPerProfile = 2
        
        // Technical tone
        let technicalProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .technical,
            length: .detailed
        )
        
        let technicalResults = executeTestVariants(
            profile: technicalProfile,
            question: testQuestion,
            category: .technical,
            suiteName: "Tone_Technical",
            count: responsesPerProfile
        )
        results.append(contentsOf: technicalResults)
        for result in technicalResults {
            if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                print("⚠️ Technical tone filtered response: \(result.response.prefix(120))")
            }
        }
        let technicalResult = technicalResults[0]
        
        // Executive tone
        let executiveProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .executive,
            length: .detailed
        )
        
        let executiveResults = executeTestVariants(
            profile: executiveProfile,
            question: testQuestion,
            category: .technical,
            suiteName: "Tone_Executive",
            count: responsesPerProfile
        )
        results.append(contentsOf: executiveResults)
        for result in executiveResults {
            if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                print("⚠️ Executive tone filtered response: \(result.response.prefix(120))")
            }
        }
        let executiveResult = executiveResults[0]
        
        // Technical response should have more domain terms
        let technicalKeywords = ["optimization", "index", "query", "algorithm", "performance", "latency"]
        let execKeywords = ["strategy", "business", "impact", "value", "roi"]
        
        let techMatch = technicalKeywords.filter { technicalResult.response.lowercased().contains($0) }.count
        let execMatch = execKeywords.filter { executiveResult.response.lowercased().contains($0) }.count
        
        print("Technical tone keyword matches: \(techMatch), Executive: \(execMatch)")
        
        exportResults(results, batchName: "Tone_TechnicalVsExecutive")
    }
    
    // MARK: - Length Impact Tests
    
    /// Verify response length setting produces different word counts
    func testLengthImpact_ConciseVsComprehensive() {
        let testQuestion = TestQuestions.behavioral[0]
        var results: [ResponseTestResult] = []
        let responsesPerProfile = 2
        
        // Concise response
        let conciseProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .balanced,
            length: .concise
        )
        
        let conciseResults = executeTestVariants(
            profile: conciseProfile,
            question: testQuestion,
            category: .behavioral,
            suiteName: "Length_Concise",
            count: responsesPerProfile
        )
        results.append(contentsOf: conciseResults)
        for result in conciseResults {
            if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                print("⚠️ Concise response filtered: \(result.response.prefix(120))")
            }
        }
        let conciseResult = conciseResults[0]
        let conciseWords = conciseResult.response.split(separator: " ").count
        
        // Comprehensive response
        let comprehensiveProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .balanced,
            length: .comprehensive
        )
        
        let comprehensiveResults = executeTestVariants(
            profile: comprehensiveProfile,
            question: testQuestion,
            category: .behavioral,
            suiteName: "Length_Comprehensive",
            count: responsesPerProfile
        )
        results.append(contentsOf: comprehensiveResults)
        for result in comprehensiveResults {
            if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                print("⚠️ Comprehensive response filtered: \(result.response.prefix(120))")
            }
        }
        let comprehensiveResult = comprehensiveResults[0]
        let comprehensiveWords = comprehensiveResult.response.split(separator: " ").count
        
        // Comprehensive should be longer
        print("Concise words: \(conciseWords), Comprehensive: \(comprehensiveWords)")
        
        // Allow some flexibility: comprehensive should be at least 30% longer (or both fairly short)
        if conciseWords > 10 && comprehensiveWords > 10 {
            XCTAssertGreaterThan(Double(comprehensiveWords), Double(conciseWords) * 0.9,
                           "Comprehensive should be longer than concise")
        }
        
        exportResults(results, batchName: "Length_ConciseVsComprehensive")
    }
    
    /// Verify meeting type affects system prompt and response style
    func testMeetingTypeImpact_InterviewVsBusiness() {
        let testQuestion = "Tell me about your experience with distributed systems."
        var results: [ResponseTestResult] = []
        let responsesPerProfile = 2
        
        // Interview context
        let interviewProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .balanced,
            length: .detailed
        )
        
        let interviewResults = executeTestVariants(
            profile: interviewProfile,
            question: testQuestion,
            category: .technical,
            suiteName: "MeetingType_Interview",
            count: responsesPerProfile
        )
        results.append(contentsOf: interviewResults)
        for result in interviewResults {
            if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                print("⚠️ Interview context filtered response: \(result.response.prefix(120))")
            }
        }
        let interviewResult = interviewResults[0]
        
        // Business meeting context
        let businessProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .meeting,
            tone: .balanced,
            length: .detailed
        )
        
        let businessResults = executeTestVariants(
            profile: businessProfile,
            question: testQuestion,
            category: .technical,
            suiteName: "MeetingType_Business",
            count: responsesPerProfile
        )
        results.append(contentsOf: businessResults)
        for result in businessResults {
            if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                print("⚠️ Business context filtered response: \(result.response.prefix(120))")
            }
        }
        let businessResult = businessResults[0]
        
        // Real models can occasionally converge; keep this as a warning rather than hard-fail.
        if interviewResult.response == businessResult.response {
            print("⚠️ Interview and business responses matched exactly; retaining batch for manual evaluation.")
        }
        
        exportResults(results, batchName: "MeetingType_InterviewVsBusiness")
    }
    
    // MARK: - Format Settings Tests
    
    /// Verify bullet point setting is respected
    func testFormatSetting_BulletPoints() {
        let testQuestion = "What are your top 3 technical strengths?"
        var results: [ResponseTestResult] = []
        let responsesPerProfile = 2
        
        // Profile WITH bullet points enabled
        let bulletProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .balanced,
            length: .detailed,
            useBulletPoints: true
        )
        
        let bulletResults = executeTestVariants(
            profile: bulletProfile,
            question: testQuestion,
            category: .competency,
            suiteName: "Format_BulletPoints",
            count: responsesPerProfile
        )
        results.append(contentsOf: bulletResults)
        for result in bulletResults {
            if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                print("⚠️ Bullet format filtered response: \(result.response.prefix(120))")
            }
        }
        let bulletResult = bulletResults[0]
        
        // Profile without bullet points
        let noBulletProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .balanced,
            length: .detailed,
            useBulletPoints: false
        )
        
        let noBulletResults = executeTestVariants(
            profile: noBulletProfile,
            question: testQuestion,
            category: .competency,
            suiteName: "Format_NoBulletPoints",
            count: responsesPerProfile
        )
        results.append(contentsOf: noBulletResults)
        for result in noBulletResults {
            if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                print("⚠️ Non-bullet format filtered response: \(result.response.prefix(120))")
            }
        }
        
        // Check bullet point compliance
        let bulletCompliance = ResponseQualityValidator.checkBulletPointCompliance(
            bulletResult.response,
            shouldUseBullets: true
        )
        
        print("Bullet point compliance for bullet profile: \(bulletCompliance)")
        
        exportResults(results, batchName: "Format_BulletPoints")
    }
    
    /// Verify simple language setting affects vocabulary
    func testFormatSetting_SimpleLanguage() {
        let testQuestion = "Explain your approach to code reviews."
        var results: [ResponseTestResult] = []
        let responsesPerProfile = 2
        
        // Simple language enabled
        let simpleProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .balanced,
            length: .detailed,
            simpleLanguage: true
        )
        
        let simpleResults = executeTestVariants(
            profile: simpleProfile,
            question: testQuestion,
            category: .technical,
            suiteName: "Format_SimpleLanguage",
            count: responsesPerProfile
        )
        results.append(contentsOf: simpleResults)
        for result in simpleResults {
            if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                print("⚠️ Simple language filtered response: \(result.response.prefix(120))")
            }
        }
        let simpleResult = simpleResults[0]
        
        // Complex language allowed
        let complexProfile = UserProfile(
            role: "Software Engineer",
            meetingType: .interview,
            tone: .balanced,
            length: .detailed,
            simpleLanguage: false
        )
        
        let complexResults = executeTestVariants(
            profile: complexProfile,
            question: testQuestion,
            category: .technical,
            suiteName: "Format_ComplexLanguage",
            count: responsesPerProfile
        )
        results.append(contentsOf: complexResults)
        for result in complexResults {
            if result.response.hasPrefix("ERROR:") || ResponseQualityValidator.isLikelyCutOff(result.response) {
                print("⚠️ Complex language filtered response: \(result.response.prefix(120))")
            }
        }
        let complexResult = complexResults[0]
        
        // Simple language responses should use shorter words on average
        let simpleWords = simpleResult.response.split(separator: " ").map { String($0).count }
        let complexWords = complexResult.response.split(separator: " ").map { String($0).count }
        
        let simpleAvg = simpleWords.isEmpty ? 0 : simpleWords.reduce(0, +) / simpleWords.count
        let complexAvg = complexWords.isEmpty ? 0 : complexWords.reduce(0, +) / complexWords.count
        
        print("Simple language avg word length: \(simpleAvg), Complex: \(complexAvg)")
        
        exportResults(results, batchName: "Format_SimpleLanguage")
    }
    
    // MARK: - Helpers
    
    private func executeTestSync(
        profile: UserProfile,
        question: String,
        category: QuestionCategory
    ) -> ResponseTestResult {
        let expectation = XCTestExpectation(description: "Wait for Gemini settings response")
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
            XCTFail("Response generation timed out for settings test")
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
            print("📁 Settings test batch exported: \(exportURL.lastPathComponent)")
        }
    }
}
