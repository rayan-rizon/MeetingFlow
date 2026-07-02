import Foundation

enum ResponseStreamingBudget {
    nonisolated static func liveTokenBudget(
        for model: GeminiModel,
        policy: AdaptiveResponsePolicy,
        category: QuestionCategory
    ) -> Int {
        let capped = min(
            policy.maxOutputTokens,
            modelBaseCap(model) + categoryBoost(category) + bandBoost(policy)
        )
        return max(96, capped)
    }

    private nonisolated static func modelBaseCap(_ model: GeminiModel) -> Int {
        let baseCap: Int
        switch model {
        case .gemini25FlashLite:
            baseCap = 180
        case .gemini25Flash, .gemini2Flash, .gemini3Flash:
            baseCap = 240
        case .gemini25Pro, .gemini3Pro:
            baseCap = 320
        }
        return baseCap
    }

    private nonisolated static func categoryBoost(_ category: QuestionCategory) -> Int {
        let categoryBoost: Int
        switch category {
        case .systemDesign, .caseStudy:
            categoryBoost = 80
        case .behavioral, .technical:
            categoryBoost = 40
        default:
            categoryBoost = 0
        }
        return categoryBoost
    }

    private nonisolated static func bandBoost(_ policy: AdaptiveResponsePolicy) -> Int {
        let bandBoost: Int
        switch policy.band {
        case .expanded:
            bandBoost = policy.minWords >= 300 ? 280 : 180
        case .standard:
            bandBoost = policy.minWords >= 100 ? 80 : 40
        case .short, .micro:
            bandBoost = 0
        }
        return bandBoost
    }

    nonisolated static func recoveryTokenBudget(
        model: GeminiModel,
        liveTokenBudget: Int,
        policy: AdaptiveResponsePolicy
    ) -> Int {
        let recoveryCap: Int
        switch model {
        case .gemini25FlashLite, .gemini25Flash, .gemini2Flash, .gemini3Flash:
            recoveryCap = policy.band == .expanded ? 720 : 420
        case .gemini25Pro, .gemini3Pro:
            recoveryCap = policy.band == .expanded ? 960 : 540
        }

        let budget = max(liveTokenBudget, Int(Double(liveTokenBudget) * 1.25))
        return min(max(128, budget), min(policy.alternativeMaxOutputTokens, recoveryCap))
    }

    nonisolated static func cutOffSignalThreshold(for policy: AdaptiveResponsePolicy) -> Int {
        switch policy.band {
        case .micro, .short:
            return 4
        case .standard, .expanded:
            return 6
        }
    }
}
