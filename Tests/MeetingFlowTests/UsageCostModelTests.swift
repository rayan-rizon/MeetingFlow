import XCTest
@testable import MeetingFlow

final class UsageCostModelTests: XCTestCase {
    func testPublishedModelPricesMatchServerCostTable() {
        // OpenRouter list prices, 2026-09-24. DeepSeek's is the typical
        // latency-routed endpoint (Wafer); the proxy settles on billed cost.
        XCTAssertEqual(GeminiModel.gpt6Luna.inputCostPerMillionTokens, 0.10, accuracy: 0.000_001)
        XCTAssertEqual(GeminiModel.gpt6Luna.outputCostPerMillionTokens, 0.50, accuracy: 0.000_001)
        XCTAssertEqual(GeminiModel.deepSeekV4Flash.inputCostPerMillionTokens, 0.087, accuracy: 0.000_001)
        XCTAssertEqual(GeminiModel.deepSeekV4Flash.outputCostPerMillionTokens, 0.35, accuracy: 0.000_001)
    }

    func testMixedUseEstimateIsConservativeForTwoFluxLanes() {
        let bufferedEnglishFluxCreditsPerMinute = 2 * 0.0065 * 1.20 / 0.001
        XCTAssertGreaterThan(
            AppConfig.estimatedMixedCreditsPerMinute,
            bufferedEnglishFluxCreditsPerMinute,
            "Mixed usage must leave room for AI answers, vision, reports, and retries."
        )
    }

    func testBatchSTTPendingEstimateUsesBufferedProviderCost() {
        // MAI-Transcribe 2 batch at $0.10 per audio *hour* — the only STT model
        // here priced by the hour — plus the OpenRouter fee and the buffer.
        XCTAssertEqual(AppConfig.creditCostSTTPerMinute, (0.10 / 60) * 1.055 * 1.20 / 0.001, accuracy: 0.02)
    }

    func testNovaStreamingRateMatchesTheDirectDeepgramLease() {
        XCTAssertEqual(
            AppConfig.creditCostNovaStreamingPerLaneMinute,
            0.0048 * 1.20 / 0.001,
            accuracy: 0.001
        )
        XCTAssertEqual(
            TranscriptionEngine.nova3.creditsPerLaneMinute,
            AppConfig.creditCostNovaStreamingPerLaneMinute,
            accuracy: 0.001
        )
    }

    func testFluxLaneRatesMatchTheServerLeaseTable() {
        // These must track `start_flux_usage_lease`, which is what actually
        // bills. A drift here shows the user a number they are not charged.
        XCTAssertEqual(AppConfig.creditCostFluxPerLaneMinute, 0.0065 * 1.20 / 0.001, accuracy: 0.001)
        XCTAssertEqual(AppConfig.creditCostFluxMultilingualPerLaneMinute, 0.0078 * 1.20 / 0.001, accuracy: 0.001)
    }

    func testLocalEnginesAreFreeAndCloudEnginesAreNot() {
        // The settings picker presents this as the headline difference, so it
        // must stay true if an engine is ever added or re-routed.
        XCTAssertEqual(TranscriptionEngine.whisper.creditsPerLaneMinute, 0)
        XCTAssertEqual(TranscriptionEngine.appleDictation.creditsPerLaneMinute, 0)
        XCTAssertTrue(TranscriptionEngine.whisper.runsOnDevice)
        XCTAssertTrue(TranscriptionEngine.appleDictation.runsOnDevice)

        XCTAssertGreaterThan(TranscriptionEngine.nova3.creditsPerLaneMinute, 0)
        XCTAssertGreaterThan(TranscriptionEngine.deepgramFlux.creditsPerLaneMinute, 0)
        XCTAssertFalse(TranscriptionEngine.nova3.runsOnDevice)
        XCTAssertFalse(TranscriptionEngine.deepgramFlux.runsOnDevice)
    }

    func testIdleSuspensionCannotInterruptATurn() {
        // Flux finalizes a turn after 1.8s of silence. The suspension threshold
        // has to sit far above that, or a lane would close mid-sentence and drop
        // the tail of what somebody said.
        XCTAssertGreaterThan(AppConfig.fluxIdleSuspendSeconds, 5.0)
        XCTAssertGreaterThan(AppConfig.fluxResumePreRollSeconds, 0.5)
    }
}
