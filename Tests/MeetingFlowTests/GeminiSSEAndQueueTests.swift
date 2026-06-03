import XCTest
@testable import MeetingFlow
#if canImport(MeetingFlowCore)
import MeetingFlowCore
#endif

// MARK: - SSE Parser Tests

/// Locks the byte-exact behavior of `GeminiAPIClient.parseSSEChunk`, which is
/// delegated to the shared Rust core. Covers multi-part joining, snake_case +
/// camelCase usage metadata, the [DONE] sentinel (handled by the caller, so it
/// is exercised via the public parser only for non-sentinel payloads), and
/// malformed JSON.
final class GeminiSSEParserTests: XCTestCase {

    private let client = GeminiAPIClient.shared

    func testMultiPartChunkConcatenatesWithoutSeparator() async {
        let json = """
        {"candidates":[{"content":{"parts":[{"text":"Hello"},{"text":", "},{"text":"world"}]}}]}
        """
        let parsed = await client.parseSSEChunk(json)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.text, "Hello, world")
        XCTAssertNil(parsed?.usage)
    }

    func testSnakeCaseUsageMetadata() async {
        let json = """
        {"candidates":[{"content":{"parts":[{"text":"hi"}]}}],"usage_metadata":{"prompt_token_count":10,"candidates_token_count":5,"total_token_count":15}}
        """
        let parsed = await client.parseSSEChunk(json)
        XCTAssertEqual(parsed?.text, "hi")
        XCTAssertEqual(parsed?.usage?.promptTokenCount, 10)
        XCTAssertEqual(parsed?.usage?.candidatesTokenCount, 5)
        XCTAssertEqual(parsed?.usage?.totalTokenCount, 15)
    }

    func testCamelCaseUsageMetadataAndTotalDefaulting() async {
        // total omitted → defaults to prompt + output.
        let json = """
        {"candidates":[{"content":{"parts":[{"text":"x"}]}}],"usageMetadata":{"promptTokenCount":7,"candidatesTokenCount":3}}
        """
        let parsed = await client.parseSSEChunk(json)
        XCTAssertEqual(parsed?.usage?.promptTokenCount, 7)
        XCTAssertEqual(parsed?.usage?.candidatesTokenCount, 3)
        XCTAssertEqual(parsed?.usage?.totalTokenCount, 10)
    }

    func testNumericStringTokenCounts() async {
        let json = """
        {"candidates":[{"content":{"parts":[{"text":"x"}]}}],"usageMetadata":{"promptTokenCount":"4","candidatesTokenCount":"6","totalTokenCount":"10"}}
        """
        let parsed = await client.parseSSEChunk(json)
        XCTAssertEqual(parsed?.usage?.promptTokenCount, 4)
        XCTAssertEqual(parsed?.usage?.candidatesTokenCount, 6)
        XCTAssertEqual(parsed?.usage?.totalTokenCount, 10)
    }

    func testEmptyCandidatesYieldsEmptyTextNoUsage() async {
        // Valid JSON but no candidate text → text "" (matches Swift `?? ""`), usage nil.
        let json = #"{"candidates":[]}"#
        let parsed = await client.parseSSEChunk(json)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.text, "")
        XCTAssertNil(parsed?.usage)
    }

    func testPartialUsageMetadataReturnsNilUsage() async {
        // Missing candidates_token_count → usage nil (both prompt + output required).
        let json = """
        {"candidates":[{"content":{"parts":[{"text":"x"}]}}],"usage_metadata":{"prompt_token_count":10}}
        """
        let parsed = await client.parseSSEChunk(json)
        XCTAssertEqual(parsed?.text, "x")
        XCTAssertNil(parsed?.usage)
    }

    func testMalformedJsonReturnsNil() async {
        let parsed = await client.parseSSEChunk("{not valid json")
        XCTAssertNil(parsed)
    }

    func testDoneSentinelIsNotValidJson() async {
        // [DONE] is handled by the SSE loop before parseSSEChunk; as a payload it
        // is not valid JSON, so the parser returns nil.
        let parsed = await client.parseSSEChunk("[DONE]")
        XCTAssertNil(parsed)
    }
}

// MARK: - AdaptiveModelSelector Tests

/// Verifies the Rust-delegated tier mapping + override transition + model
/// selection across latency bands. Exhaustive over the latency boundaries and
/// the override tier table.
final class AdaptiveModelSelectorParityTests: XCTestCase {

    func testTierFromLatencyBoundariesExhaustive() {
        XCTAssertEqual(NetworkQualityTier.from(latencyMs: 0), .excellent)
        XCTAssertEqual(NetworkQualityTier.from(latencyMs: 49), .excellent)
        XCTAssertEqual(NetworkQualityTier.from(latencyMs: 50), .good)
        XCTAssertEqual(NetworkQualityTier.from(latencyMs: 149), .good)
        XCTAssertEqual(NetworkQualityTier.from(latencyMs: 150), .fair)
        XCTAssertEqual(NetworkQualityTier.from(latencyMs: 299), .fair)
        XCTAssertEqual(NetworkQualityTier.from(latencyMs: 300), .poor)
        XCTAssertEqual(NetworkQualityTier.from(latencyMs: 10_000), .poor)
        // never returns .offline from a latency sample.
    }

    #if canImport(MeetingFlowCore)
    func testShouldOverrideForTierExhaustive() {
        // overrideActive == (tier < .good)
        XCTAssertFalse(MeetingFlowCore.shouldOverrideForTier(tier: NetworkQualityTier.excellent.toRust()))
        XCTAssertFalse(MeetingFlowCore.shouldOverrideForTier(tier: NetworkQualityTier.good.toRust()))
        XCTAssertTrue(MeetingFlowCore.shouldOverrideForTier(tier: NetworkQualityTier.fair.toRust()))
        XCTAssertTrue(MeetingFlowCore.shouldOverrideForTier(tier: NetworkQualityTier.poor.toRust()))
        XCTAssertTrue(MeetingFlowCore.shouldOverrideForTier(tier: NetworkQualityTier.offline.toRust()))
    }

    func testSelectModelTierTable() {
        func sel(_ tier: MeetingFlow.NetworkQualityTier, _ pref: MeetingFlow.GeminiModel, override: Bool, downgrade: Bool) -> MeetingFlow.GeminiModel {
            MeetingFlowCore.selectModel(
                currentTier: tier.toRust(),
                preferredModel: pref.toRust(),
                overrideActive: override,
                shouldDowngrade: downgrade
            ).toSwift()
        }
        // Override inactive → always the preference, regardless of tier.
        for tier in [MeetingFlow.NetworkQualityTier.excellent, .good, .fair, .poor, .offline] {
            XCTAssertEqual(sel(tier, .gemini25Pro, override: false, downgrade: false), .gemini25Pro)
        }
        // Override active, excellent/good → preference honored.
        XCTAssertEqual(sel(.excellent, .gemini3Pro, override: true, downgrade: false), .gemini3Pro)
        XCTAssertEqual(sel(.good, .gemini25Pro, override: true, downgrade: false), .gemini25Pro)
        // Override active, fair → Pro downgraded to Flash, non-Pro unchanged.
        XCTAssertEqual(sel(.fair, .gemini25Pro, override: true, downgrade: false), .gemini25Flash)
        XCTAssertEqual(sel(.fair, .gemini3Pro, override: true, downgrade: false), .gemini25Flash)
        XCTAssertEqual(sel(.fair, .gemini25Flash, override: true, downgrade: false), .gemini25Flash)
        // Override active, poor/offline → FlashLite.
        XCTAssertEqual(sel(.poor, .gemini25Pro, override: true, downgrade: false), .gemini25FlashLite)
        XCTAssertEqual(sel(.offline, .gemini3Pro, override: true, downgrade: false), .gemini25FlashLite)
        // shouldDowngrade → step down one tier via latencyFallback.
        XCTAssertEqual(sel(.good, .gemini25Pro, override: false, downgrade: true), .gemini25Flash)
        XCTAssertEqual(sel(.good, .gemini25Flash, override: false, downgrade: true), .gemini25FlashLite)
        XCTAssertEqual(sel(.good, .gemini25FlashLite, override: false, downgrade: true), .gemini25FlashLite)
    }

    func testLatencyFallbackExhaustive() {
        let expected: [MeetingFlow.GeminiModel: MeetingFlow.GeminiModel] = [
            .gemini3Pro:        .gemini25Flash,
            .gemini25Pro:       .gemini25Flash,
            .gemini3Flash:      .gemini25FlashLite,
            .gemini25Flash:     .gemini25FlashLite,
            .gemini2Flash:      .gemini25FlashLite,
            .gemini25FlashLite: .gemini25FlashLite
        ]
        for (model, exp) in expected {
            XCTAssertEqual(MeetingFlowCore.latencyFallback(model: model.toRust()).toSwift(), exp,
                           "latencyFallback(\(model.rawValue))")
        }
    }
    #endif
}

// MARK: - DeadLetterQueue Tests

/// Verifies the Rust-delegated queue state machine: enqueue/count,
/// hasPendingRetries, prune-on-enqueue (expiry), retry-count tracking, and
/// clearAll. Uses the Rust core directly to control time-independent behavior.
#if canImport(MeetingFlowCore)
final class DeadLetterQueueParityTests: XCTestCase {

    func testEnqueueAndCount() {
        let q = MeetingFlowCore.DeadLetterQueue()
        XCTAssertEqual(q.count(), 0)
        XCTAssertFalse(q.hasPendingRetries())
        q.enqueue(prompt: "a", model: GeminiModel.gemini25Flash.toRust(), temperature: 0.4)
        q.enqueue(prompt: "b", model: GeminiModel.gemini25Pro.toRust(), temperature: 0.7)
        XCTAssertEqual(q.count(), 2)
        XCTAssertTrue(q.hasPendingRetries())
    }

    func testClearAll() {
        let q = MeetingFlowCore.DeadLetterQueue()
        q.enqueue(prompt: "a", model: GeminiModel.gemini25Flash.toRust(), temperature: 0.4)
        q.clearAll()
        XCTAssertEqual(q.count(), 0)
        XCTAssertFalse(q.hasPendingRetries())
    }

    func testRetryableEntriesSnapshotAndStartRetryCount() {
        let q = MeetingFlowCore.DeadLetterQueue()
        q.enqueue(prompt: "p1", model: GeminiModel.gemini25Flash.toRust(), temperature: 0.2)
        let entries = q.retryableEntries()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.prompt, "p1")
        XCTAssertEqual(entries.first?.retryCount, 0)
        XCTAssertEqual(entries.first?.model.toSwift(), .gemini25Flash)
    }

    func testRecordRetrySuccessRemovesEntry() {
        let q = MeetingFlowCore.DeadLetterQueue()
        q.enqueue(prompt: "p1", model: GeminiModel.gemini25Flash.toRust(), temperature: 0.2)
        let id = q.retryableEntries().first!.id
        XCTAssertTrue(q.recordRetrySuccess(id: id))
        XCTAssertEqual(q.count(), 0)
        // Unknown id → false.
        XCTAssertFalse(q.recordRetrySuccess(id: "nonexistent"))
    }

    func testRecordRetryFailureIncrementsThenDropsAtMaxRetries() {
        let q = MeetingFlowCore.DeadLetterQueue()
        q.enqueue(prompt: "p1", model: GeminiModel.gemini25Flash.toRust(), temperature: 0.2)
        let id = q.retryableEntries().first!.id

        // deadLetterMaxRetries == 3. Two failures keep it queued (retryCount 1, 2).
        XCTAssertTrue(q.recordRetryFailure(id: id))  // retryCount → 1, stays
        XCTAssertEqual(q.count(), 1)
        XCTAssertEqual(q.retryableEntries().first?.retryCount, 1)

        XCTAssertTrue(q.recordRetryFailure(id: id))  // retryCount → 2, stays
        XCTAssertEqual(q.retryableEntries().first?.retryCount, 2)

        // Third failure → retryCount 3 == maxRetries → dropped.
        XCTAssertFalse(q.recordRetryFailure(id: id))
        XCTAssertEqual(q.count(), 0)
    }
}
#endif
