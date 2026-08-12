import XCTest
@testable import MeetingFlow

final class UsageCostModelTests: XCTestCase {
    func testPublishedModelPricesMatchServerCostTable() {
        XCTAssertEqual(GeminiModel.deepSeekV4Flash.inputCostPerMillionTokens, 0.08, accuracy: 0.000_001)
        XCTAssertEqual(GeminiModel.deepSeekV4Flash.outputCostPerMillionTokens, 0.252, accuracy: 0.000_001)
        XCTAssertEqual(GeminiModel.gemini25FlashLite.inputCostPerMillionTokens, 0.10, accuracy: 0.000_001)
        XCTAssertEqual(GeminiModel.gemini25FlashLite.outputCostPerMillionTokens, 0.40, accuracy: 0.000_001)
        XCTAssertEqual(GeminiModel.gemini25Flash.inputCostPerMillionTokens, 0.30, accuracy: 0.000_001)
        XCTAssertEqual(GeminiModel.gemini25Flash.outputCostPerMillionTokens, 2.50, accuracy: 0.000_001)
        XCTAssertEqual(GeminiModel.gemini25Pro.inputCostPerMillionTokens, 1.25, accuracy: 0.000_001)
        XCTAssertEqual(GeminiModel.gemini25Pro.outputCostPerMillionTokens, 10.0, accuracy: 0.000_001)
    }

    func testMixedUseEstimateIsConservativeForTwoFluxLanes() {
        let bufferedEnglishFluxCreditsPerMinute = 2 * 0.0065 * 1.20 / 0.001
        XCTAssertGreaterThan(
            AppConfig.estimatedMixedCreditsPerMinute,
            bufferedEnglishFluxCreditsPerMinute,
            "Mixed usage must leave room for AI answers, vision, reports, and retries."
        )
    }

    func testNovaPendingEstimateUsesBufferedProviderCost() {
        XCTAssertEqual(AppConfig.creditCostSTTPerMinute, 5.45, accuracy: 0.01)
    }
}
