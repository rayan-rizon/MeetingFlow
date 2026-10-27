import XCTest
@testable import MeetingFlow
#if canImport(MeetingFlowCore)
import MeetingFlowCore
#endif

/// Exhaustive gate for the answer-model decisions in the shared Rust core,
/// which `GeminiAPIClient` now delegates to for every model. The input space is
/// six models × a handful of statuses, so every combination is asserted.
#if canImport(MeetingFlowCore)
final class GeminiRustCoreParityTests: XCTestCase {

    private let allModels: [MeetingFlow.GeminiModel] = [
        .gpt6Luna, .deepSeekV4Flash, .claudeHaiku55, .deepSeekV41Flash, .glm53Flash, .claudeSonnet55,
    ]

    func testSwiftAndRustModelsRoundTrip() {
        XCTAssertEqual(Set(MeetingFlow.GeminiModel.allCases), Set(allModels))
        for model in allModels {
            XCTAssertEqual(model.toRust().toSwift(), model)
        }
        XCTAssertEqual(AppConfig.primaryGeminiModel, .gpt6Luna)
        XCTAssertEqual(AppConfig.fallbackGeminiModel, .deepSeekV4Flash)
    }

    func testEachModelFallsBackToTheOtherProvider() {
        XCTAssertEqual(
            MeetingFlowCore.compatibilityFallbackModel(model: .gpt6Luna).toSwift(),
            .deepSeekV4Flash
        )
        XCTAssertEqual(
            MeetingFlowCore.compatibilityFallbackModel(model: .deepSeekV4Flash).toSwift(),
            .gpt6Luna
        )
        // Every selectable model falls back to GPT-6 Luna, another provider.
        for model in [MeetingFlow.GeminiModel.claudeHaiku55, .deepSeekV41Flash, .glm53Flash, .claudeSonnet55] {
            XCTAssertEqual(MeetingFlowCore.compatibilityFallbackModel(model: model.toRust()).toSwift(), .gpt6Luna)
        }
        for model in allModels {
            XCTAssertEqual(MeetingFlowCore.requestCompatibleModel(model: model.toRust()).toSwift(), model)
            XCTAssertTrue(MeetingFlowCore.shouldFallbackAfterMalformed(model: model.toRust()))
        }
    }

    func testProviderFailuresFallBackButPlanAndRequestErrorsDoNot() {
        func rust(_ status: Int32, _ model: MeetingFlow.GeminiModel) -> Bool {
            MeetingFlowCore.shouldFallbackAfterHttpError(
                error: .RequestFailed(statusCode: status, body: ""),
                model: model.toRust()
            )
        }
        for model in allModels {
            XCTAssertFalse(MeetingFlowCore.shouldFallbackAfterHttpError(
                error: .ModelOverloaded, model: model.toRust()))
            for status: Int32 in [0, 404, 502, 503, 504] {
                XCTAssertTrue(rust(status, model), "status \(status) \(model.rawValue)")
            }
            for status: Int32 in [200, 400, 401, 402, 403, 429, 500] {
                XCTAssertFalse(rust(status, model), "status \(status) \(model.rawValue)")
            }
        }
    }

    func testFirstTokenTimeouts() {
        // Measured TTFT: Luna median 1.2 s / max 1.7 s; DeepSeek 0.44 s / 0.64 s.
        XCTAssertEqual(MeetingFlowCore.firstTokenTimeoutSeconds(model: .gpt6Luna), 4.0)
        XCTAssertEqual(MeetingFlowCore.firstTokenTimeoutSeconds(model: .deepSeekV4Flash), 3.5)
        XCTAssertEqual(MeetingFlowCore.firstTokenTimeoutSeconds(model: .claudeSonnet55), 6.0)
    }

    func testSelectableModelsAndPremiumGate() {
        XCTAssertEqual(MeetingFlow.GeminiModel.selectable,
                       [.gpt6Luna, .claudeHaiku55, .deepSeekV41Flash, .glm53Flash, .claudeSonnet55])
        XCTAssertEqual(MeetingFlow.GeminiModel.allCases.filter(\.isPremium), [.claudeSonnet55])
        XCTAssertFalse(AppConfig.planAnswerModels.contains(MeetingFlow.GeminiModel.claudeSonnet55.rawValue))
        XCTAssertTrue(AppConfig.premiumPlanAnswerModels.contains(MeetingFlow.GeminiModel.claudeSonnet55.rawValue))
        XCTAssertEqual(AdaptiveModelSelector.latencyFallback(for: .claudeSonnet55), .gpt6Luna)
    }

    func testRetiredModelIdsResolveToThePrimary() {
        for legacy in ["gemini-2.5-flash", "gemini-2.5-flash-lite", "gemini-2.0-flash",
                       "gemini-2.5-pro", "gemini-3.0-flash", "gemini-3.0-pro", "", nil] as [String?] {
            XCTAssertEqual(MeetingFlow.GeminiModel.resolving(storedRawValue: legacy), .gpt6Luna)
        }
        XCTAssertEqual(
            MeetingFlow.GeminiModel.resolving(storedRawValue: "deepseek/deepseek-v4-flash-0731"),
            .deepSeekV4Flash
        )
    }
}
#endif
