import XCTest
@testable import MeetingFlow
import MeetingFlowCore

/// Exhaustive gate for the answer-model decisions in the shared Rust core,
/// which `AIProxyClient` now delegates to for every model. The input space is
/// six models × a handful of statuses, so every combination is asserted.
final class AIClientRustCoreParityTests: XCTestCase {

    private let allModels: [MeetingFlow.AIModel] = [
        .gpt6Luna, .deepSeekV4Flash, .claudeHaiku55, .deepSeekV41Flash, .glm53Flash, .claudeSonnet55,
    ]

    func testSwiftAndRustModelsRoundTrip() {
        XCTAssertEqual(Set(MeetingFlow.AIModel.allCases), Set(allModels))
        for model in allModels {
            XCTAssertEqual(model.toRust().toSwift(), model)
        }
        XCTAssertEqual(AppConfig.primaryAIModel, .gpt6Luna)
        XCTAssertEqual(AppConfig.fallbackAIModel, .deepSeekV4Flash)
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
        for model in [MeetingFlow.AIModel.claudeHaiku55, .deepSeekV41Flash, .glm53Flash] {
            XCTAssertEqual(MeetingFlowCore.compatibilityFallbackModel(model: model.toRust()).toSwift(), .gpt6Luna)
        }
        // Sonnet's hard coding questions fall back to Haiku, which is strong at code.
        XCTAssertEqual(
            MeetingFlowCore.compatibilityFallbackModel(model: MeetingFlow.AIModel.claudeSonnet55.toRust()).toSwift(),
            .claudeHaiku55
        )
        for model in allModels {
            XCTAssertEqual(MeetingFlowCore.requestCompatibleModel(model: model.toRust()).toSwift(), model)
            XCTAssertTrue(MeetingFlowCore.shouldFallbackAfterMalformed(model: model.toRust()))
        }
    }

    func testProviderFailuresFallBackButPlanAndRequestErrorsDoNot() {
        func rust(_ status: Int32, _ model: MeetingFlow.AIModel) -> Bool {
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
        XCTAssertEqual(MeetingFlow.AIModel.selectable,
                       [.gpt6Luna, .claudeHaiku55, .deepSeekV41Flash, .glm53Flash, .claudeSonnet55])
        XCTAssertEqual(MeetingFlow.AIModel.allCases.filter(\.isPremium), [.claudeSonnet55])
        XCTAssertFalse(AppConfig.planAnswerModels.contains(MeetingFlow.AIModel.claudeSonnet55.rawValue))
        XCTAssertTrue(AppConfig.premiumPlanAnswerModels.contains(MeetingFlow.AIModel.claudeSonnet55.rawValue))
        XCTAssertEqual(AdaptiveModelSelector.latencyFallback(for: .claudeSonnet55), .gpt6Luna)
    }

    func testRetiredModelIdsResolveToThePrimary() {
        for legacy in ["gemini-2.5-flash", "gemini-2.5-flash-lite", "gemini-2.0-flash",
                       "gemini-2.5-pro", "gemini-3.0-flash", "gemini-3.0-pro", "", nil] as [String?] {
            XCTAssertEqual(MeetingFlow.AIModel.resolving(storedRawValue: legacy), .gpt6Luna)
        }
        XCTAssertEqual(
            MeetingFlow.AIModel.resolving(storedRawValue: "deepseek/deepseek-v4-flash-0731"),
            .deepSeekV4Flash
        )
    }
}
