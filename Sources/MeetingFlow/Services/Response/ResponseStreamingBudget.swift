import Foundation
import MeetingFlowCore   // Shared Rust core — budget math

/// Thin façade over the shared core's streaming budgets
/// (response_streaming_budget.rs) — identical on Windows.
enum ResponseStreamingBudget {
    nonisolated static func liveTokenBudget(
        for model: GeminiModel,
        policy: AdaptiveResponsePolicy,
        category: QuestionCategory
    ) -> Int {
        Int(MeetingFlowCore.liveTokenBudget(
            model: model.toRust(),
            policy: policy.toRust(),
            category: category.toRust()
        ))
    }

    nonisolated static func recoveryTokenBudget(
        model: GeminiModel,
        liveTokenBudget: Int,
        policy: AdaptiveResponsePolicy
    ) -> Int {
        Int(MeetingFlowCore.recoveryTokenBudget(
            model: model.toRust(),
            liveTokenBudget: UInt32(max(liveTokenBudget, 0)),
            policy: policy.toRust()
        ))
    }

    nonisolated static func cutOffSignalThreshold(for policy: AdaptiveResponsePolicy) -> Int {
        Int(MeetingFlowCore.cutOffSignalThreshold(policy: policy.toRust()))
    }
}
