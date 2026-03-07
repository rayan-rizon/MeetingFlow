# Testing Framework — Meeting Flow

## Testing Philosophy

Tests are organized in three layers:
1. **Unit Tests** — Isolated module correctness
2. **Integration Tests** — Cross-module data flows
3. **Stealth Validation** — Undetectability and behavioral checks

All tests run in CI via GitHub Actions (macOS 14 runners).

---

## 1. Unit Tests

### STT Engine Tests

```swift
// Tests/STTServiceTests.swift
class STTServiceTests: XCTestCase {
    
    var sttService: STTService!
    
    override func setUp() {
        sttService = STTService(config: .init(model: .tiny_en))  // Tiny for speed
    }
    
    func testTranscriptionAccuracy() async throws {
        // Load fixture audio files (pre-recorded interview questions)
        let audioURL = Bundle.test.url(forResource: "sample_question_1", withExtension: "wav")!
        let audio = try AVAudioFile(forReading: audioURL)
        
        let result = try await sttService.transcribe(audio)
        
        XCTAssertEqual(result.text.normalized, "Tell me about yourself".normalized)
        XCTAssertGreaterThan(result.confidence, 0.85)
        XCTAssertLessThan(result.latency, 0.2)  // < 200ms
    }
    
    func testLanguageDetection() async throws {
        // French audio
        let result = try await sttService.transcribe(frenchAudioSample)
        XCTAssertEqual(result.detectedLanguage, "fr")
    }
    
    func testVADSilenceFiltering() {
        let silentBuffer = generateSilentBuffer(duration: 2.0)
        let result = VADProcessor.shared.isSpeech(silentBuffer)
        XCTAssertFalse(result)
    }
    
    func testNoisyCaptureFiltering() async throws {
        // Background noise at 60dB SNR
        let noisyAudio = TestFixtures.noisyInterviewAudio
        let result = try await sttService.transcribe(noisyAudio)
        XCTAssertGreaterThan(result.confidence, 0.75)
    }
}
```

### Context Manager Tests

```swift
class ContextManagerTests: XCTestCase {
    
    func testTokenLimitEnforcement() {
        var manager = ConversationContextManager(maxTokens: 1000)
        
        // Add 20 turns with ~100 tokens each
        for i in 0..<20 {
            manager.addTurn(.init(speaker: .interviewer, text: String(repeating: "word ", count: 75)))
        }
        
        let prompt = manager.buildPrompt(for: "New question")
        let tokenCount = TokenCounter.count(prompt)
        
        XCTAssertLessThanOrEqual(tokenCount, 1000)
    }
    
    func testQuestionTypeDetection() {
        let cases: [(String, QuestionCategory)] = [
            ("Tell me about a time you failed", .behavioral),
            ("How does a hash map work", .technical),
            ("What would you do if your team disagreed", .situational),
            ("What are your strengths", .competency)
        ]
        
        for (question, expected) in cases {
            let detected = QuestionClassifier.classify(question)
            XCTAssertEqual(detected, expected, "Failed for: \(question)")
        }
    }
}
```

### Response Cache Tests

```swift
class ResponseCacheTests: XCTestCase {
    
    func testLRUEviction() {
        let cache = ResponseCache(maxSize: 1024)  // 1KB for testing
        
        // Fill cache beyond capacity
        for i in 0..<100 {
            cache.set("key\(i)", value: CachedResponse(answer: String(repeating: "x", count: 20)))
        }
        
        // Oldest entries should be evicted
        XCTAssertNil(cache.get("key0"))
        XCTAssertNotNil(cache.get("key99"))
    }
    
    func testCacheKeyNormalization() {
        let cache = ResponseCache()
        
        // Different phrasings of similar questions should hit same cache entry
        let key1 = cache.cacheKey(for: "Tell me about yourself")
        let key2 = cache.cacheKey(for: "Tell me about yourself.")
        let key3 = cache.cacheKey(for: "tell me about yourself")
        
        XCTAssertEqual(key1, key2)
        XCTAssertEqual(key2, key3)
    }
    
    func testCacheExpiry() {
        let cache = ResponseCache(maxAge: 0.01)  // 10ms for testing
        cache.set("key", value: CachedResponse(answer: "test"))
        
        Thread.sleep(forTimeInterval: 0.02)
        
        XCTAssertNil(cache.get("key"))  // Should be expired
    }
}
```

### API Rate Limit Tests

```swift
class RateLimitManagerTests: XCTestCase {
    
    func testRateLimitEnforcement() {
        let manager = RateLimitManager(maxRPM: 5)
        
        for _ in 0..<5 {
            XCTAssertTrue(manager.canMakeRequest())
            manager.recordRequest()
        }
        
        XCTAssertFalse(manager.canMakeRequest())  // 6th request should be blocked
    }
    
    func testExponentialBackoff() async {
        let manager = RateLimitManager(maxRPM: 0)  // Always rate limited
        
        let start = Date()
        // Attempt 3 retries (should back off: 1s, 2s, 4s)
        try? await manager.waitIfNeeded()
        let elapsed = Date().timeIntervalSince(start)
        
        XCTAssertGreaterThan(elapsed, 0.9)
    }
}
```

---

## 2. Integration Tests

### Full Pipeline Test (Audio → STT → Gemini → UI)

```swift
class PipelineIntegrationTests: XCTestCase {
    
    func testEndToEndPipeline() async throws {
        let app = MeetingFlowApp.shared
        
        // Simulate audio input
        let audioInput = TestFixtures.question("Tell me about yourself")
        app.audioCapture.inject(audioInput)
        
        // Wait for response with timeout
        let response = try await withTimeout(5.0) {
            try await app.waitForNextResponse()
        }
        
        XCTAssertFalse(response.text.isEmpty)
        XCTAssertGreaterThan(response.confidence, 0.5)
        XCTAssertLessThan(response.timeToFirstToken, 0.5)  // < 500ms
    }
    
    func testFallbackToFlash_OnProOverload() async throws {
        // Simulate 503 from Pro model
        GeminiMockServer.simulateOverload(for: .pro)
        
        let response = try await GeminiAPIClient.shared.generate("test question")
        
        XCTAssertEqual(response.usedModel, .flash)  // Should have fallen back
        GeminiMockServer.reset()
    }
    
    func testOfflineFallback() async throws {
        NetworkSimulator.setOffline(true)
        
        let response = try await ResponseManager.shared.getResponse(for: "Tell me about yourself")
        
        XCTAssertTrue(response.isTemplate)  // Should use pre-loaded template
        XCTAssertFalse(response.text.isEmpty)
        
        NetworkSimulator.setOffline(false)
    }
}
```

### Keychain Integration Tests

```swift
class KeychainIntegrationTests: XCTestCase {
    
    func testStoreAndRetrieve() throws {
        let key = "test_api_key_\(UUID())"
        let value = "test-value-12345"
        
        try KeychainService.store(key: key, value: value)
        let retrieved = try KeychainService.retrieve(key: key)
        
        XCTAssertEqual(String(data: retrieved, encoding: .utf8), value)
        
        // Cleanup
        try KeychainService.delete(key: key)
    }
    
    func testKeyNotLeakedInLogs() throws {
        // Capture log output and verify key doesn't appear
        let logCapture = LogCaptureHandler()
        Logger.shared.addHandler(logCapture)
        
        try KeychainService.store(key: "leak_test", value: "my-secret-key-xyz")
        let _ = try KeychainService.retrieve(key: "leak_test")
        
        XCTAssertFalse(logCapture.captured.contains("my-secret-key-xyz"))
    }
}
```

---

## 3. Stealth Mode Validation Tests

### Window Behavior Tests

```swift
class StealthModeTests: XCTestCase {
    
    func testWindowDoesNotAppearInMissionControl() {
        let overlay = OverlayWindowController.shared
        overlay.show()
        
        // Check collection behavior excludes from Mission Control spaces
        let behavior = overlay.window!.collectionBehavior
        XCTAssertTrue(behavior.contains(.ignoresCycle))
        XCTAssertTrue(behavior.contains(.stationary))
    }
    
    func testWindowNotInAppSwitcher() {
        let overlay = OverlayWindowController.shared
        overlay.show()
        
        // Window level should be floating but not appear in Cmd+Tab
        XCTAssertEqual(overlay.window!.level, .floating)
        XCTAssertFalse(overlay.window!.collectionBehavior.contains(.participatesInCycle))
    }
    
    func testScreenShareAutoHide() async {
        ScreenShareSimulator.setSharing(true)
        
        // Wait for detection and auto-hide
        try? await Task.sleep(for: .milliseconds(200))
        
        XCTAssertTrue(OverlayWindowController.shared.isHidden)
        
        ScreenShareSimulator.setSharing(false)
    }
    
    func testResponseTimingRandomization() {
        var delays: [TimeInterval] = []
        
        for _ in 0..<50 {
            let delay = ResponseTimingEngine.calculateDelay(questionWordCount: 15)
            delays.append(delay)
        }
        
        // Delays should not be identical (verifying randomization)
        let uniqueDelays = Set(delays.map { Int($0 * 1000) })  // ms precision
        XCTAssertGreaterThan(uniqueDelays.count, 10, "Insufficient timing variation")
        
        // But should be within plausible human range (0.2s - 2.0s)
        XCTAssertTrue(delays.allSatisfy { $0 >= 0.2 && $0 <= 2.0 })
    }
}
```

---

## 4. Performance Tests

```swift
class PerformanceTests: XCTestCase {
    
    func testSTTLatency() {
        let test_audio = TestFixtures.tenSecondSpeech
        
        measure {
            let _ = STTService.shared.transcribeSync(test_audio)
        }
        // XCTest measure automatically checks against baseline
    }
    
    func testGeminiFirstTokenLatency() async throws {
        var firstTokenTime: TimeInterval?
        let start = Date()
        
        let stream = GeminiAPIClient.shared.stream("Tell me about yourself")
        for try await token in stream {
            if firstTokenTime == nil {
                firstTokenTime = Date().timeIntervalSince(start)
                break
            }
        }
        
        XCTAssertLessThan(firstTokenTime!, 0.5)  // < 500ms to first token
    }
    
    func testMemoryFootprintUnderLoad() {
        let memBefore = MemoryUsage.current()
        
        // Simulate active session: 30 questions
        for _ in 0..<30 {
            let _ = ResponseManager.shared.getResponseSync(for: TestFixtures.randomQuestion())
        }
        
        let memAfter = MemoryUsage.current()
        let increase = memAfter - memBefore
        
        XCTAssertLessThan(increase, 100 * 1024 * 1024)  // < 100MB increase
    }
}
```

---

## 5. CI/CD Pipeline

```yaml
# .github/workflows/tests.yml
name: Test Suite

on: [push, pull_request]

jobs:
  unit-tests:
    runs-on: macos-14
    steps:
      - uses: actions/checkout@v4
      - name: Build and Test
        run: |
          swift test --filter "STTServiceTests|ContextManagerTests|ResponseCacheTests|RateLimitManagerTests"
        env:
          GEMINI_API_KEY: ${{ secrets.GEMINI_TEST_KEY }}

  integration-tests:
    runs-on: macos-14
    steps:
      - uses: actions/checkout@v4
      - name: Integration Tests
        run: swift test --filter "PipelineIntegrationTests|KeychainIntegrationTests"

  stealth-tests:
    runs-on: macos-14
    steps:
      - uses: actions/checkout@v4
      - name: Stealth Validation
        run: swift test --filter "StealthModeTests"

  performance-tests:
    runs-on: macos-14-xlarge  # Apple Silicon runner
    steps:
      - uses: actions/checkout@v4
      - name: Performance Tests
        run: swift test --filter "PerformanceTests"
```

---

## 6. Test Coverage Targets

| Module | Target Coverage | Priority |
|---|---|---|
| STTService | 90% | High |
| GeminiAPIClient | 85% | High |
| ConversationContextManager | 90% | High |
| ResponseCache | 95% | High |
| KeychainService | 80% | High |
| OverlayWindowController | 70% | Medium |
| RateLimitManager | 95% | High |
| AudioCaptureService | 60% | Medium (hardware-dependent) |
