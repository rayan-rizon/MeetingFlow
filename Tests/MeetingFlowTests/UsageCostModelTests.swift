import XCTest
@testable import MeetingFlow

final class UsageCostModelTests: XCTestCase {
    func testPublishedModelPricesMatchServerCostTable() {
        // OpenRouter list prices, 2026-09-24. DeepSeek's is the typical
        // latency-routed endpoint (Wafer); the proxy settles on billed cost.
        XCTAssertEqual(AIModel.gpt6Luna.inputCostPerMillionTokens, 0.10, accuracy: 0.000_001)
        XCTAssertEqual(AIModel.gpt6Luna.outputCostPerMillionTokens, 0.50, accuracy: 0.000_001)
        XCTAssertEqual(AIModel.deepSeekV4Flash.inputCostPerMillionTokens, 0.087, accuracy: 0.000_001)
        XCTAssertEqual(AIModel.deepSeekV4Flash.outputCostPerMillionTokens, 0.35, accuracy: 0.000_001)
    }

    func testMixedUseEstimateCoversTheDefaultSmartSaverMinute() {
        // One Soniox lane (the microphone is on-device) plus the ~1.7 credits
        // of AI work measured per assisted minute.
        let smartSaverMinute = AppConfig.creditCostSonioxPerLaneMinute + 1.7
        XCTAssertGreaterThan(
            AppConfig.estimatedMixedCreditsPerMinute,
            smartSaverMinute,
            "The quoted estimate must leave room for retries and screen analysis."
        )
        XCTAssertEqual(AppConfig.estimatedMixedCreditsPerMinute, 4.5,
                       "Must match plan_minutes_estimate() in SQL and the Windows constant.")
    }

    func testBatchSTTPendingEstimateUsesBufferedProviderCost() {
        // MAI-Transcribe 2 batch at $0.10 per audio *hour* — the only STT model
        // here priced by the hour — plus the OpenRouter fee and the buffer.
        XCTAssertEqual(AppConfig.creditCostSTTPerMinute, (0.10 / 60) * 1.055 * 1.20 / 0.001, accuracy: 0.02)
    }

    func testNovaStreamingRatesMatchTheDeepgramLease() {
        // `multi` (English and most languages) is billed at Deepgram's
        // Multilingual rate; only pinned languages are monolingual.
        XCTAssertEqual(AppConfig.creditCostNovaStreamingPerLaneMinute, 0.0077 * 1.20 / 0.001, accuracy: 0.001)
        XCTAssertEqual(AppConfig.creditCostNovaMultilingualStreamingPerLaneMinute, 0.0092 * 1.20 / 0.001, accuracy: 0.001)
        let expected = AppConfig.novaMonolingualLanguages.contains(WhisperModelResolver.currentLanguageCode())
            ? AppConfig.creditCostNovaStreamingPerLaneMinute
            : AppConfig.creditCostNovaMultilingualStreamingPerLaneMinute
        XCTAssertEqual(TranscriptionEngine.nova3.creditsPerLaneMinute, expected, accuracy: 0.001)
    }

    func testFluxLaneRatesMatchTheServerLeaseTable() {
        // These must track `start_flux_usage_lease`, which is what actually
        // bills. A drift here shows the user a number they are not charged.
        XCTAssertEqual(AppConfig.creditCostFluxPerLaneMinute, 0.0077 * 1.20 / 0.001, accuracy: 0.001)
        XCTAssertEqual(AppConfig.creditCostFluxMultilingualPerLaneMinute, 0.0078 * 1.20 / 0.001, accuracy: 0.001)
    }

    func testAssemblyAILaneRateMatchesTheServerLeaseTable() {
        // Universal-3.6 Pro Realtime: $0.45 per session HOUR through the 1.20
        // buffer. Must track the 9.0 in `start_deepgram_stream_usage_lease`.
        XCTAssertEqual(AppConfig.creditCostAssemblyAIPerLaneMinute, 9.0, accuracy: 0.001)
        XCTAssertEqual(
            TranscriptionEngine.assemblyAI.creditsPerLaneMinute,
            AppConfig.creditCostAssemblyAIPerLaneMinute,
            accuracy: 0.001
        )
    }

    func testAssemblyAIEnglishLaneRateMatchesTheServerLeaseTable() {
        // Universal-Streaming English: $0.15 per session HOUR, 1.20 buffer.
        // Must track the 3.0 in `start_deepgram_stream_usage_lease`.
        XCTAssertEqual(AppConfig.creditCostAssemblyAIEnglishPerLaneMinute, 3.0, accuracy: 0.001)
        XCTAssertEqual(
            TranscriptionEngine.assemblyAIEnglish.creditsPerLaneMinute,
            AppConfig.creditCostAssemblyAIEnglishPerLaneMinute,
            accuracy: 0.001
        )
    }

    func testAssemblyAIModelsAreNamedAfterWhatTheRelayRuns() {
        XCTAssertEqual(TranscriptionEngine.assemblyAI.displayName, "AssemblyAI Universal-3.6 Pro (Live)")
        XCTAssertEqual(TranscriptionEngine.assemblyAIEnglish.displayName, "AssemblyAI Universal-Streaming English (Live)")
    }

    func testSonioxLaneRateMatchesTheServerLeaseTable() {
        // $0.12 per audio HOUR, the only live rate quoted hourly. Must track
        // the 2.4 in `start_deepgram_stream_usage_lease`.
        XCTAssertEqual(AppConfig.creditCostSonioxPerLaneMinute, 2.4, accuracy: 0.001)
        XCTAssertEqual(
            TranscriptionEngine.soniox.creditsPerLaneMinute,
            AppConfig.creditCostSonioxPerLaneMinute,
            accuracy: 0.001
        )
        XCTAssertLessThan(
            TranscriptionEngine.soniox.creditsPerLaneMinute,
            TranscriptionEngine.nova3.creditsPerLaneMinute,
            "Soniox is offered as the low-cost live engine"
        )
        XCTAssertFalse(TranscriptionEngine.soniox.runsOnDevice)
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
