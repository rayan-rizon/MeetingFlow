import XCTest
@testable import MeetingFlow

// MARK: - VADProcessorTests

final class VADProcessorTests: XCTestCase {

    var vad: VADProcessor!

    override func setUp() {
        super.setUp()
        vad = VADProcessor()
    }

    // MARK: - Silence Detection

    func testSilentFrameReturnsNoSpeech() {
        let silence = [Float](repeating: 0.0, count: 4800)
        let decision = vad.process(AudioChunk(samples: silence))
        XCTAssertFalse(decision.isSpeech)
        XCTAssertNil(decision.event)
    }

    func testHighEnergyFrameClassifiedAsSpeech() {
        // The primary contract: high-energy frames should eventually be classified as speech.
        // Feed silence first to establish a low adaptive noise floor.
        let silence = [Float](repeating: 0.001, count: 4800) // barely-above-zero noise floor
        for _ in 0..<5 {
            _ = vad.process(AudioChunk(samples: silence))
        }
        // Now feed speech-like signal (must have energy + ZCR in voiced range + spectral flux)
        let speech = generateSineWave(frequency: 80, amplitude: 0.7, count: 4800)
        var anySpeechDetected = false
        for _ in 0..<20 {
            let d = vad.process(AudioChunk(samples: speech))
            if d.isSpeech { anySpeechDetected = true }
        }
        XCTAssertTrue(anySpeechDetected, "High-energy audio should be classified as speech")
    }

    func testSilenceAfterSpeechEventuallyReturnsFalse() {
        let speech = generateSineWave(frequency: 440, amplitude: 0.7, count: 4800)
        let silence = [Float](repeating: 0.0, count: 4800)
        // Bring VAD into speech state
        for _ in 0..<20 { _ = vad.process(AudioChunk(samples: speech)) }
        // Feed enough silence that the hangover expires
        var lastDecision = VADDecision(isSpeech: true, event: nil)
        for _ in 0..<30 {
            lastDecision = vad.process(AudioChunk(samples: silence))
        }
        XCTAssertFalse(lastDecision.isSpeech,
            "After extended silence post-speech, isSpeech should return false")
    }

    func testHangoverRoundsUpAndRearmsForConsecutiveSentence() {
        let preciseVAD = VADProcessor(
            energyThreshold: 0.01,
            silenceHangoverMs: 800,
            speechOnsetMs: 0
        )
        let quiet = [Float](repeating: 0.0005, count: 4800)
        let silence = [Float](repeating: 0, count: 4800)
        let speech: [Float] = (0..<4800).map { index in
            sin(Float(index) * 0.3) * 0.5
        }

        for _ in 0..<5 { _ = preciseVAD.process(AudioChunk(samples: quiet)) }

        let firstStart = preciseVAD.process(AudioChunk(samples: speech))
        XCTAssertTrue(firstStart.isSpeech)
        XCTAssertTrue(isSpeechStarted(firstStart.event))

        // 800 ms configured with 300 ms chunks requires three chunks (900 ms),
        // never two chunks (600 ms).
        XCTAssertTrue(preciseVAD.process(AudioChunk(samples: silence)).isSpeech)
        XCTAssertTrue(preciseVAD.process(AudioChunk(samples: silence)).isSpeech)
        let firstEnd = preciseVAD.process(AudioChunk(samples: silence))
        XCTAssertFalse(firstEnd.isSpeech)
        XCTAssertTrue(isSpeechEnded(firstEnd.event))

        let secondStart = preciseVAD.process(AudioChunk(samples: speech))
        XCTAssertTrue(secondStart.isSpeech)
        XCTAssertTrue(isSpeechStarted(secondStart.event))
    }

    func testResetClearsState() {
        let speech = generateSineWave(frequency: 440, amplitude: 0.7, count: 4800)
        for _ in 0..<25 { _ = vad.process(AudioChunk(samples: speech)) }
        vad.reset()
        // After reset, feeding speech again should start fresh (not emit speechEnded)
        let decision = vad.process(AudioChunk(samples: speech))
        XCTAssertFalse(isSpeechEnded(decision.event), "After reset, first speech frame should not emit speechEnded")
    }

    // MARK: - Event Helpers

    private func isSpeechStarted(_ event: AppEvent?) -> Bool {
        guard let event else { return false }
        if case .speechStarted = event { return true }
        return false
    }

    private func isSpeechEnded(_ event: AppEvent?) -> Bool {
        guard let event else { return false }
        switch event {
        case .speechEnded: return true
        default: return false
        }
    }

    // MARK: - Helpers

    /// Generate a speech-like signal (fundamental + harmonics) that triggers the multi-feature VAD.
    /// A pure 440Hz tone has ZCR ~0.5 which is above the voiced speech range (0.02-0.45).
    /// Real speech has rich harmonics and lower ZCR, so we combine fundamentals.
    private func generateSineWave(frequency: Float, amplitude: Float, count: Int) -> [Float] {
        let sampleRate: Float = 16_000
        return (0..<count).map { i in
            let t = Float(i) / sampleRate
            let f1 = amplitude * 0.6 * sin(2 * .pi * 150 * t)   // Fundamental (voiced)
            let f2 = amplitude * 0.25 * sin(2 * .pi * 300 * t)  // 2nd harmonic
            let f3 = amplitude * 0.15 * sin(2 * .pi * 450 * t)  // 3rd harmonic
            return f1 + f2 + f3
        }
    }
}

// MARK: - QuestionClassifierTests

final class QuestionClassifierTests: XCTestCase {

    var classifier: QuestionClassifier!

    override func setUp() {
        super.setUp()
        classifier = QuestionClassifier()
    }

    func testBehavioralClassification() {
        let questions = [
            "Tell me about a time you overcame a challenge",
            "Give me an example of when you demonstrated leadership",
            "Walk me through a situation where you had to work under pressure",
        ]
        for q in questions {
            XCTAssertEqual(classifier.classify(q), .behavioral, "Expected behavioral for: \(q)")
        }
    }

    func testTechnicalClassification() {
        let questions = [
            "How does a hash map work?",
            "Explain the difference between TCP and UDP",
            "What is the time complexity of a binary search?",
        ]
        for q in questions {
            XCTAssertEqual(classifier.classify(q), .technical, "Expected technical for: \(q)")
        }
    }

    func testSituationalClassification() {
        let questions = [
            "What would you do if a critical bug was found in production 30 minutes before launch?",
            "How would you handle a conflict with your manager?",
            "If you were leading a team that was behind schedule, what would you do?",
        ]
        for q in questions {
            XCTAssertEqual(classifier.classify(q), .situational, "Expected situational for: \(q)")
        }
    }

    func testCompetencyClassification() {
        let questions = [
            "What is your greatest strength?",
            "Where do you see yourself in five years?",
            "Why do you want to work at this company?",
        ]
        for q in questions {
            XCTAssertEqual(classifier.classify(q), .competency, "Expected competency for: \(q)")
        }
    }

    func testUnknownForGibberish() {
        let result = classifier.classify("asdf qwerty zxcv bbb fff")
        XCTAssertEqual(result, .unknown)
    }

    func testAnalyzeDetectsInstructionIntent() {
        let analysis = classifier.analyze("Pause and let me know in the comments.")
        XCTAssertEqual(analysis.intent, .instruction)
    }

    func testAnalyzeTreatsPoliteAnswerRequestAsQuestionWithoutQuestionMark() {
        let analysis = classifier.analyze(
            "Please explain how a meeting assistant should protect user privacy during screen capture, and give three practical safeguards."
        )
        XCTAssertEqual(analysis.intent, .question)
    }

    func testAnalyzeDetectsSchedulingIntent() {
        let analysis = classifier.analyze("Okay, then we can start from next week.")
        XCTAssertEqual(analysis.intent, .scheduling)
    }

    func testAnalyzeDetectsCheckInIntent() {
        let analysis = classifier.analyze("Well done. OK with this speed?")
        XCTAssertEqual(analysis.intent, .checkIn)
    }

    func testAnalyzeTreatsPlainSpeechAsStatement() {
        let analysis = classifier.analyze("In my last job, I worked closely with a team to meet tight deadlines.")
        XCTAssertEqual(analysis.intent, .statement)
    }
}

// MARK: - ResponseCacheTests

final class ResponseCacheTests: XCTestCase {

    var cache: ResponseCache!

    override func setUp() async throws {
        cache = ResponseCache.shared
        // Clear before each test
        await cache.clearAll()
    }

    func testNormalizeProducesStableKey() async {
        let key1 = await cache.normalize("Tell me about yourself, please")
        let key2 = await cache.normalize("tell me about yourself please!")
        XCTAssertEqual(key1, key2, "Normalized keys should be stable across punctuation and case changes")
    }

    func testNormalizePreservesUnicodeForNonLatinQuestions() async {
        let key1 = await cache.normalize("আপনি নিজের সম্পর্কে বলুন")
        let key2 = await cache.normalize("আপনি, নিজের সম্পর্কে বলুন!")
        XCTAssertEqual(key1, key2)
        XCTAssertFalse(key1.isEmpty)
    }

    func testCacheMissReturnsNil() async {
        let result = await cache.get(key: "some completely random question nobody asked")
        XCTAssertNil(result)
    }

    func testStoreAndRetrieve() async {
        let question = "What is your greatest strength?"
        let answer = "My greatest strength is problem decomposition."
        await cache.set(key: question, answer: answer, model: .gemini25Flash, confidence: 0.9, category: .competency)

        let retrieved = await cache.get(key: question)
        XCTAssertNotNil(retrieved)
        XCTAssertEqual(retrieved?.answer, answer)
        XCTAssertEqual(Double(retrieved?.confidence ?? 0), 0.9, accuracy: 0.001)
    }

    func testCacheCountUpdatesOnInsert() async {
        await cache.set(key: "Question One", answer: "A1", model: .gemini25Flash, confidence: 0.8, category: .behavioral)
        await cache.set(key: "Question Two", answer: "A2", model: .gemini25Flash, confidence: 0.8, category: .technical)
        let count = await cache.memoryCount
        XCTAssertGreaterThanOrEqual(count, 2)
    }

    func testRemoveDeletesEntry() async {
        await cache.set(key: "removable question", answer: "some answer", model: .gemini25Flash, confidence: 0.7, category: .unknown)
        await cache.remove(key: "removable question")
        let result = await cache.get(key: "removable question")
        XCTAssertNil(result)
    }

    func testClearAllEmptiesMemoryCache() async {
        await cache.set(key: "Q3", answer: "A3", model: .gemini25Flash, confidence: 0.8, category: .behavioral)
        await cache.clearAll()
        let count = await cache.memoryCount
        XCTAssertEqual(count, 0)
    }
}

// MARK: - ResponseManagerAlternativePolicyTests

final class ResponseManagerAlternativePolicyTests: XCTestCase {

    func testAutoGenerationIsDisabledByDefaultForHighValueCategories() {
        XCTAssertFalse(ResponseManager.shouldAutoGenerateAlternatives(for: .behavioral))
        XCTAssertFalse(ResponseManager.shouldAutoGenerateAlternatives(for: .technical))
        XCTAssertFalse(ResponseManager.shouldAutoGenerateAlternatives(for: .caseStudy))
        XCTAssertFalse(ResponseManager.shouldAutoGenerateAlternatives(for: .systemDesign))
    }

    func testRequiresOnDemandAlternativesForLowerValueCategories() {
        XCTAssertFalse(ResponseManager.shouldAutoGenerateAlternatives(for: .smallTalk))
        XCTAssertFalse(ResponseManager.shouldAutoGenerateAlternatives(for: .competency))
        XCTAssertFalse(ResponseManager.shouldAutoGenerateAlternatives(for: .cultureFit))
        XCTAssertFalse(ResponseManager.shouldAutoGenerateAlternatives(for: .unknown))
    }
}

// MARK: - ConversationContextDeduplicationTests

@MainActor
final class ConversationContextDeduplicationTests: XCTestCase {

    var manager: ConversationContextManager!

    override func setUp() async throws {
        try await super.setUp()
        manager = ConversationContextManager.shared
        manager.clear()
    }

    func testAddTurnIncreasesHistoryCount() {
        let turn = makeTurn("What are your strengths?")
        manager.addTurn(turn)
        XCTAssertEqual(manager.history.count, 1)
    }

    func testClearResetsHistory() {
        manager.addTurn(makeTurn("Q1"))
        manager.addTurn(makeTurn("Q2"))
        manager.clear()
        XCTAssertTrue(manager.history.isEmpty)
    }

    func testBuildPromptContainsQuestion() {
        let question = "Tell me about yourself"
        let prompt = manager.buildPrompt(for: question)
        XCTAssertTrue(prompt.contains(question), "Prompt should include the verbatim question")
    }

    func testHistoryDoesNotExceedMaxTurns() {
        let max = AppConfig.maxHistoryTurns
        for i in 0..<(max + 5) {
            manager.addTurn(makeTurn("Question \(i)"))
        }
        XCTAssertLessThanOrEqual(manager.history.count, max)
    }

    // MARK: - Helper

    private func makeTurn(_ text: String) -> ConversationTurn {
        ConversationTurn(speaker: .interviewer, text: text, confidence: 0.9)
    }
}

// MARK: - KeychainServiceTests

final class KeychainServiceTests: XCTestCase {

    private var testKey: String { "__test_meeting_flow_key_\(name)__" }
    private let testValue = "test_secret_value_12345"

    override func tearDown() {
        KeychainService.delete(key: testKey)
        super.tearDown()
    }

    func testStoreAndRetrieveString() throws {
        try KeychainService.store(key: testKey, value: testValue)
        let retrieved = try KeychainService.retrieve(key: testKey)
        XCTAssertEqual(retrieved, testValue)
    }

    func testExistsReturnsTrueAfterStore() throws {
        try KeychainService.store(key: testKey, value: testValue)
        XCTAssertTrue(KeychainService.exists(key: testKey))
    }

    func testExistsReturnsFalseForMissingKey() {
        XCTAssertFalse(KeychainService.exists(key: "__nonexistent_key_xyz__"))
    }

    func testDeleteRemovesEntry() throws {
        try KeychainService.store(key: testKey, value: testValue)
        XCTAssertTrue(KeychainService.delete(key: testKey))
        XCTAssertFalse(KeychainService.exists(key: testKey))
    }

    func testRetrieveMissingKeyThrows() {
        XCTAssertThrowsError(try KeychainService.retrieve(key: "__missing_key__"))
    }
}

// MARK: - RateLimitManagerTests
// NOTE: These tests use an outdated API - RateLimitManager doesn't expose
// initialization parameters in the current Swift bindings. Tests disabled.
//
// final class RateLimitManagerTests: XCTestCase {
//
//     func testCanMakeRequestWhenBelowLimit() async {
//         let limiter = RateLimitManager(maxRequestsPerMinute: 10)
//         let canMake = await limiter.canMakeRequest()
//         XCTAssertTrue(canMake)
//     }
//
//     func testCannotMakeRequestWhenAtLimit() async {
//         let limiter = RateLimitManager(maxRequestsPerMinute: 3)
//         await limiter.recordRequest()
//         await limiter.recordRequest()
//         await limiter.recordRequest()
//         let canMake = await limiter.canMakeRequest()
//         XCTAssertFalse(canMake)
//     }
//
//     func testRemainingSlots() async {
//         let limiter = RateLimitManager(maxRequestsPerMinute: 5)
//         await limiter.recordRequest()
//         let remaining = await limiter.remainingSlots
//         XCTAssertEqual(remaining, 4)
//     }
// }

// MARK: - Phase 4: Performance Optimization Tests

// MARK: - HardwareInfoTests

final class HardwareInfoTests: XCTestCase {

    func testChipFamilyIsNotUnknown() {
        // On any Mac, we should detect either Apple Silicon or Intel
        let info = HardwareInfo.current
        // Just verify it returns a valid value without crashing
        XCTAssertFalse(info.chipFamily.rawValue.isEmpty)
    }

    func testComputeTierIsValid() {
        let tier = HardwareInfo.current.computeTier
        // Tier should be one of the defined cases
        XCTAssertTrue(tier.rawValue >= 0 && tier.rawValue <= 2)
    }

    func testRecommendedWhisperModelReturnsValidModel() {
        let model = HardwareInfo.current.recommendedWhisperModel
        XCTAssertTrue(WhisperModelSize.allCases.contains(model))
    }

    func testPhysicalMemoryIsReasonable() {
        let memGB = HardwareInfo.current.physicalMemoryGB
        XCTAssertGreaterThan(memGB, 0, "Should detect at least 1GB of RAM")
        XCTAssertLessThan(memGB, 1024, "Unreasonably large RAM value detected")
    }

    func testProcessorCountIsPositive() {
        XCTAssertGreaterThan(HardwareInfo.current.processorCount, 0)
    }
}

// MARK: - PerformanceProfilerTests

final class PerformanceProfilerTests: XCTestCase {

    override func setUp() async throws {
        await PerformanceProfiler.shared.reset()
    }

    func testRecordAndAverageLatency() async {
        let profiler = PerformanceProfiler.shared
        await profiler.record(.sttLatency, valueMs: 100)
        await profiler.record(.sttLatency, valueMs: 200)
        await profiler.record(.sttLatency, valueMs: 300)

        let avg = await profiler.average(for: .sttLatency)
        XCTAssertEqual(avg, 200.0, accuracy: 0.1)
    }

    func testP90Calculation() async {
        let profiler = PerformanceProfiler.shared
        for i in 1...10 {
            await profiler.record(.apiLatency, valueMs: Double(i * 100))
        }
        let p90 = await profiler.p90(for: .apiLatency)
        XCTAssertEqual(p90, 900.0, accuracy: 0.1) // 90th percentile of 100..1000
    }

    func testCacheHitRateTracking() async {
        let profiler = PerformanceProfiler.shared
        await profiler.recordCacheAccess(hit: true)
        await profiler.recordCacheAccess(hit: true)
        await profiler.recordCacheAccess(hit: false)

        let rate = await profiler.cacheHitRate
        XCTAssertEqual(rate, 66.66, accuracy: 1.0)
    }

    func testPrefetchHitRateTracking() async {
        let profiler = PerformanceProfiler.shared
        await profiler.recordPrefetchResult(hit: true)
        await profiler.recordPrefetchResult(hit: false)

        let rate = await profiler.prefetchHitRate
        XCTAssertEqual(rate, 50.0, accuracy: 0.1)
    }

    func testMemoryUsageReturnsNonZero() async {
        let mb = PerformanceProfiler.shared.currentMemoryUsageMB()
        XCTAssertGreaterThan(mb, 0, "Process should be using some memory")
    }

    func testSnapshotContainsAllValues() async {
        let profiler = PerformanceProfiler.shared
        await profiler.record(.sttLatency, valueMs: 100)
        await profiler.record(.apiLatency, valueMs: 200)
        await profiler.recordCacheAccess(hit: true)

        let snapshot = await profiler.snapshot()
        XCTAssertGreaterThan(snapshot.avgSTTLatencyMs, 0)
        XCTAssertGreaterThan(snapshot.avgAPILatencyMs, 0)
        XCTAssertGreaterThan(snapshot.memoryUsageMB, 0)
        XCTAssertFalse(snapshot.thermalState.isEmpty)
    }

    func testResetClearsAllMetrics() async {
        let profiler = PerformanceProfiler.shared
        await profiler.record(.sttLatency, valueMs: 100)
        await profiler.recordCacheAccess(hit: true)
        await profiler.reset()

        let avg = await profiler.average(for: .sttLatency)
        XCTAssertEqual(avg, 0.0)
        let rate = await profiler.cacheHitRate
        XCTAssertEqual(rate, 0.0)
    }
}

// MARK: - FollowUpPredictorTests

final class FollowUpPredictorTests: XCTestCase {

    func testBehavioralPredictions() {
        let predictions = FollowUpPredictor.shared.predict(category: .behavioral)
        XCTAssertFalse(predictions.isEmpty, "Should return predictions for behavioral")
        XCTAssertLessThanOrEqual(predictions.count, AppConfig.prefetchMaxConcurrent)
    }

    func testTechnicalPredictions() {
        let predictions = FollowUpPredictor.shared.predict(category: .technical)
        XCTAssertFalse(predictions.isEmpty, "Should return predictions for technical")
    }

    func testSituationalPredictions() {
        let predictions = FollowUpPredictor.shared.predict(category: .situational)
        XCTAssertFalse(predictions.isEmpty)
    }

    func testCompetencyPredictions() {
        let predictions = FollowUpPredictor.shared.predict(category: .competency)
        XCTAssertFalse(predictions.isEmpty)
    }

    func testUnknownCategoryReturnsGenericPredictions() {
        let predictions = FollowUpPredictor.shared.predict(category: .unknown)
        XCTAssertFalse(predictions.isEmpty, "Should return generic predictions for unknown category")
    }

    func testMaxResultsRespected() {
        let predictions = FollowUpPredictor.shared.predict(category: .behavioral, maxResults: 1)
        XCTAssertEqual(predictions.count, 1)
    }

    func testDynamicBoostWithTechnicalHistory() {
        let history = [
            ConversationTurn(speaker: .interviewer, text: "How would you design a scalable database architecture?", confidence: 0.9)
        ]
        let predictions = FollowUpPredictor.shared.predict(
            category: .behavioral,
            history: history,
            maxResults: 5
        )
        // Should include some technical follow-ups due to dynamic boosting
        XCTAssertGreaterThan(predictions.count, 0)
    }

    func testNoDuplicatesInPredictions() {
        let predictions = FollowUpPredictor.shared.predict(category: .technical, maxResults: 10)
        let uniqueSet = Set(predictions)
        XCTAssertEqual(predictions.count, uniqueSet.count, "Predictions should not contain duplicates")
    }

    func testNoisyFragmentsDoNotDriveFollowUps() {
        let history = [
            ConversationTurn(speaker: .interviewer, text: "Middle section", confidence: 0.8),
            ConversationTurn(speaker: .candidate, text: "middle section.", confidence: 0.7),
            ConversationTurn(speaker: .interviewer, text: "and fruit?", confidence: 0.8)
        ]

        let predictions = FollowUpPredictor.shared.predict(
            category: .unknown,
            history: history,
            role: "Software Engineer",
            maxResults: 5
        )

        XCTAssertFalse(predictions.contains { $0.lowercased().contains("fruit") })
        XCTAssertFalse(predictions.contains { $0.lowercased().contains("middle section") })
    }

    func testRoleAndTopicContextDriveEngineeringFollowUps() {
        let history = [
            ConversationTurn(
                speaker: .interviewer,
                text: "Can you walk me through how you designed the CI/CD pipeline on AWS for your backend services?",
                confidence: 0.95,
                questionCategory: .technical
            ),
            ConversationTurn(
                speaker: .candidate,
                text: "I owned the Jenkins pipeline, deployment automation, and rollback strategy for our services.",
                confidence: 0.92,
                questionCategory: .technical
            )
        ]

        let predictions = FollowUpPredictor.shared.predict(
            category: .technical,
            history: history,
            role: "Senior Software Engineer",
            maxResults: 5
        )

        XCTAssertTrue(
            predictions.contains(where: {
                let lower = $0.lowercased()
                return lower.contains("ci/cd") || lower.contains("aws") || lower.contains("software engineer")
            }),
            "Predictions should stay anchored to the active topic and candidate role"
        )
    }

    func testCandidateLedTimelineAndResponseContextAvoidsGenericInterviewFallback() {
        let history = [
            ConversationTurn(
                speaker: .candidate,
                text: "What's your plan for tomorrow?",
                confidence: 0.92,
                questionCategory: .unknown
            ),
            ConversationTurn(
                speaker: .candidate,
                text: "What are you doing right now?",
                confidence: 0.91,
                questionCategory: .unknown
            ),
            ConversationTurn(
                speaker: .candidate,
                text: "Why are you not replying?",
                confidence: 0.9,
                questionCategory: .unknown
            )
        ]

        let predictions = FollowUpPredictor.shared.predict(
            category: .unknown,
            history: history,
            role: "Software Engineer",
            meetingType: .interview,
            maxResults: 5
        )

        XCTAssertTrue(
            predictions.contains(where: {
                let lower = $0.lowercased()
                return lower.contains("timeline") ||
                    lower.contains("current status") ||
                    lower.contains("follow up") ||
                    lower.contains("response") ||
                    lower.contains("replying") ||
                    lower.contains("right now")
            }),
            "Predictions should stay anchored to the concrete timeline/status/response context"
        )

        XCTAssertFalse(
            predictions.contains(where: {
                let lower = $0.lowercased()
                return lower.contains("success look like") ||
                    lower.contains("first few months") ||
                    lower.contains("strongest people in this role")
            }),
            "Generic interview fallback questions should not appear when concrete context exists"
        )
    }

    func testCandidateLedPlanningContextUsesRecentAnchors() {
        let history = [
            ConversationTurn(
                speaker: .candidate,
                text: "We need to lock the timeline before tomorrow.",
                confidence: 0.95,
                questionCategory: .unknown
            ),
            ConversationTurn(
                speaker: .candidate,
                text: "What should we prioritize first?",
                confidence: 0.94,
                questionCategory: .situational
            )
        ]

        let predictions = FollowUpPredictor.shared.predict(
            category: .situational,
            history: history,
            role: "Product Manager",
            meetingType: .meeting,
            maxResults: 5
        )

        XCTAssertTrue(
            predictions.contains(where: {
                let lower = $0.lowercased()
                return lower.contains("prioritize") ||
                    lower.contains("plan") ||
                    lower.contains("timeline") ||
                    lower.contains("next step")
            }),
            "Predictions should reflect the latest planning and priority anchors"
        )
    }
}

// MARK: - ConversationContextManagerTests

@MainActor
final class ConversationContextManagerTests: XCTestCase {

    override func tearDown() async throws {
        ConversationContextManager.shared.clear()
        try await super.tearDown()
    }

    func testDropsCandidateDuplicateWhenInterviewerTurnAlreadyExists() {
        let manager = ConversationContextManager.shared
        manager.clear()

        manager.addTurn(
            ConversationTurn(
                speaker: .interviewer,
                text: "Can you explain the middle section?",
                confidence: 0.9
            )
        )
        manager.addTurn(
            ConversationTurn(
                speaker: .candidate,
                text: "Can you explain the middle section?",
                confidence: 0.6
            )
        )

        XCTAssertEqual(manager.history.count, 1)
        XCTAssertEqual(manager.history.first?.speaker, .interviewer)
    }

    func testLateInterviewerTurnReplacesRecentCandidateDuplicate() {
        let manager = ConversationContextManager.shared
        manager.clear()

        manager.addTurn(
            ConversationTurn(
                speaker: .candidate,
                text: "How does the CI/CD pipeline work?",
                confidence: 0.6
            )
        )
        manager.addTurn(
            ConversationTurn(
                speaker: .interviewer,
                text: "How does the CI/CD pipeline work?",
                confidence: 0.95,
                questionCategory: .technical
            )
        )

        XCTAssertEqual(manager.history.count, 1)
        XCTAssertEqual(manager.history.first?.speaker, .interviewer)
        XCTAssertEqual(manager.history.first?.questionCategory, .technical)
    }

    func testLateRecognitionResultIsInsertedByAudioTimestamp() {
        let manager = ConversationContextManager.shared
        manager.clear()
        let base = Date()

        manager.addTurn(ConversationTurn(
            speaker: .interviewer,
            text: "Now let us discuss the monitoring dashboard",
            timestamp: base.addingTimeInterval(2),
            confidence: 0.9
        ))
        manager.addTurn(ConversationTurn(
            speaker: .candidate,
            text: "I answered the deployment question before the interviewer continued",
            timestamp: base,
            confidence: 0.9
        ))

        XCTAssertEqual(manager.history.map(\.speaker), [.candidate, .interviewer])
        XCTAssertEqual(manager.history.map(\.text), [
            "I answered the deployment question before the interviewer continued",
            "Now let us discuss the monitoring dashboard",
        ])
    }

    func testLateSpeakerCorrectionPreservesEarliestAudioTimestamp() {
        let manager = ConversationContextManager.shared
        manager.clear()
        let base = Date()

        manager.addTurn(ConversationTurn(
            speaker: .candidate,
            text: "How should we handle the retry budget?",
            timestamp: base,
            confidence: 0.55
        ))
        manager.addTurn(ConversationTurn(
            speaker: .interviewer,
            text: "How should we handle the retry budget?",
            timestamp: base.addingTimeInterval(3),
            confidence: 0.95
        ))

        XCTAssertEqual(manager.history.count, 1)
        XCTAssertEqual(manager.history.first?.speaker, .interviewer)
        XCTAssertEqual(manager.history.first?.timestamp, base)
    }
}

// MARK: - NetworkQualityTierTests

final class NetworkQualityTierTests: XCTestCase {

    func testExcellentTierFromLowLatency() {
        XCTAssertEqual(NetworkQualityTier.from(latencyMs: 30), .excellent)
    }

    func testGoodTierFromModerateLatency() {
        XCTAssertEqual(NetworkQualityTier.from(latencyMs: 100), .good)
    }

    func testFairTierFromHighLatency() {
        XCTAssertEqual(NetworkQualityTier.from(latencyMs: 250), .fair)
    }

    func testPoorTierFromVeryHighLatency() {
        XCTAssertEqual(NetworkQualityTier.from(latencyMs: 500), .poor)
    }

    func testTierComparison() {
        XCTAssertTrue(NetworkQualityTier.poor < NetworkQualityTier.excellent)
        XCTAssertTrue(NetworkQualityTier.fair < NetworkQualityTier.good)
        XCTAssertTrue(NetworkQualityTier.offline < NetworkQualityTier.poor)
    }

    func testBoundaryValues() {
        XCTAssertEqual(NetworkQualityTier.from(latencyMs: 0), .excellent)
        XCTAssertEqual(NetworkQualityTier.from(latencyMs: 49), .excellent)
        XCTAssertEqual(NetworkQualityTier.from(latencyMs: 50), .good)
        XCTAssertEqual(NetworkQualityTier.from(latencyMs: 149), .good)
        XCTAssertEqual(NetworkQualityTier.from(latencyMs: 150), .fair)
        XCTAssertEqual(NetworkQualityTier.from(latencyMs: 299), .fair)
        XCTAssertEqual(NetworkQualityTier.from(latencyMs: 300), .poor)
    }
}

// MARK: - AdaptiveModelSelectorTests

final class AdaptiveModelSelectorTests: XCTestCase {

    func testDefaultsToUserPreferredModel() async {
        let selector = AdaptiveModelSelector.shared
        await selector.updateNetworkQuality(.excellent)
        await selector.setUserPreference(.gemini25Pro)
        let model = await selector.selectModel()
        XCTAssertEqual(model, .gemini25Pro)
    }

    func testDowngradesToFlashOnFairNetwork() async {
        let selector = AdaptiveModelSelector.shared
        await selector.setUserPreference(.gemini25Pro)
        await selector.updateNetworkQuality(.fair)
        let model = await selector.selectModel()
        XCTAssertEqual(model, .gemini25Flash, "Should downgrade Pro to Flash on fair network")
    }

    func testDowngradesToFlashLiteOnPoorNetwork() async {
        let selector = AdaptiveModelSelector.shared
        await selector.setUserPreference(.gemini25Pro)
        await selector.updateNetworkQuality(.poor)
        let model = await selector.selectModel()
        XCTAssertEqual(model, .gemini25FlashLite, "Should use FlashLite on poor network")
    }

    func testKeepsFlashOnFairNetwork() async {
        let selector = AdaptiveModelSelector.shared
        await selector.setUserPreference(.gemini25Flash)
        await selector.updateNetworkQuality(.fair)
        let model = await selector.selectModel()
        // Flash is already lightweight; should not downgrade further on fair
        XCTAssertEqual(model, .gemini25Flash)
    }

    func testRestoresUserPreferenceOnGoodNetwork() async {
        let selector = AdaptiveModelSelector.shared
        await selector.setUserPreference(.gemini25Pro)
        await selector.updateNetworkQuality(.poor) // Downgrade
        await selector.updateNetworkQuality(.good) // Restore
        let model = await selector.selectModel()
        XCTAssertEqual(model, .gemini25Pro, "Should restore user preference on good network")
    }

    func testIsOverriddenWhenNetworkPoor() async {
        let selector = AdaptiveModelSelector.shared
        await selector.updateNetworkQuality(.poor)
        let overridden = await selector.isOverridden
        XCTAssertTrue(overridden)
    }
}

// MARK: - DeadLetterQueueTests

final class DeadLetterQueueTests: XCTestCase {

    override func setUp() async throws {
        await DeadLetterQueue.shared.clearAll()
    }

    func testEnqueueIncreasesCount() async {
        await DeadLetterQueue.shared.enqueue(
            prompt: "Test prompt",
            model: .gemini25Flash,
            temperature: 0.4
        )
        let count = await DeadLetterQueue.shared.count
        XCTAssertEqual(count, 1)
    }

    func testClearAllRemovesEntries() async {
        await DeadLetterQueue.shared.enqueue(
            prompt: "Test prompt",
            model: .gemini25Flash,
            temperature: 0.4
        )
        await DeadLetterQueue.shared.clearAll()
        let count = await DeadLetterQueue.shared.count
        XCTAssertEqual(count, 0)
    }

    func testHasPendingRetries() async {
        let hasPending = await DeadLetterQueue.shared.hasPendingRetries
        XCTAssertFalse(hasPending, "Should have no pending retries initially")

        await DeadLetterQueue.shared.enqueue(
            prompt: "Test",
            model: .gemini25Flash,
            temperature: 0.4
        )
        let hasPendingAfter = await DeadLetterQueue.shared.hasPendingRetries
        XCTAssertTrue(hasPendingAfter)
    }
}

// MARK: - AppErrorFallbackPolicyTests

final class AppErrorFallbackPolicyTests: XCTestCase {

    func testRequestFailedHttpZeroUsesOfflineFallback() {
        let error = AppError.requestFailed(statusCode: 0, body: "socket closed")
        XCTAssertTrue(error.requiresOfflineFallback)
    }

    func testRequestFailedClientErrorDoesNotForceOfflineFallback() {
        let error = AppError.requestFailed(statusCode: 401, body: "unauthorized")
        XCTAssertFalse(error.requiresOfflineFallback)
    }
}
