//! Streaming token budgets — caps live and recovery generation by model,
//! category, and resolved policy. Port of `ResponseStreamingBudget.swift`.

use crate::adaptive_response_policy::AdaptiveResponsePolicy;
use crate::models::{GeminiModel, QuestionCategory};
use crate::response_quality::ResponseBand;

/// Hard cross-platform ceiling for a single visible live answer. Policies may
/// tune within this limit but cannot accidentally create unbounded stream cost.
pub const MAX_LIVE_BUDGET: u32 = 2_048;

/// Token budget for the live streaming call.
#[uniffi::export]
pub fn live_token_budget(
    model: GeminiModel,
    policy: AdaptiveResponsePolicy,
    category: QuestionCategory,
) -> u32 {
    let capped = policy
        .max_output_tokens
        .min(model_base_cap(model) + category_boost(category) + band_boost(&policy))
        .min(MAX_LIVE_BUDGET);
    capped.max(96)
}

/// Token budget for the local recovery/retry call.
#[uniffi::export]
pub fn recovery_token_budget(
    model: GeminiModel,
    live_token_budget: u32,
    policy: AdaptiveResponsePolicy,
) -> u32 {
    let recovery_cap = match model {
        GeminiModel::Gemini25FlashLite
        | GeminiModel::Gemini25Flash
        | GeminiModel::Gemini2Flash
        | GeminiModel::Gemini3Flash => {
            if policy.band == ResponseBand::Expanded { 720 } else { 420 }
        }
        GeminiModel::Gemini25Pro | GeminiModel::Gemini3Pro => {
            if policy.band == ResponseBand::Expanded { 960 } else { 540 }
        }
    };

    let budget = live_token_budget.max((f64::from(live_token_budget) * 1.25) as u32);
    budget.max(128).min(policy.alternative_max_output_tokens.min(recovery_cap))
}

/// Minimum trailing words needed before a cut-off signal counts.
#[uniffi::export]
pub fn cut_off_signal_threshold(policy: AdaptiveResponsePolicy) -> u32 {
    match policy.band {
        ResponseBand::Micro | ResponseBand::Short => 4,
        ResponseBand::Standard | ResponseBand::Expanded => 6,
    }
}

fn model_base_cap(model: GeminiModel) -> u32 {
    match model {
        GeminiModel::Gemini25FlashLite => 180,
        GeminiModel::Gemini25Flash | GeminiModel::Gemini2Flash | GeminiModel::Gemini3Flash => 240,
        GeminiModel::Gemini25Pro | GeminiModel::Gemini3Pro => 320,
    }
}

fn category_boost(category: QuestionCategory) -> u32 {
    match category {
        QuestionCategory::SystemDesign | QuestionCategory::CaseStudy => 80,
        QuestionCategory::Behavioral | QuestionCategory::Technical => 40,
        _ => 0,
    }
}

fn band_boost(policy: &AdaptiveResponsePolicy) -> u32 {
    match policy.band {
        ResponseBand::Expanded => {
            if policy.min_words >= 300 { 280 } else { 180 }
        }
        ResponseBand::Standard => {
            if policy.min_words >= 100 { 80 } else { 40 }
        }
        ResponseBand::Short | ResponseBand::Micro => 0,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::adaptive_response_policy::resolve_adaptive_policy;
    use crate::models::{ConversationTurn, SpeakerLabel, UserProfile, UtteranceIntent};

    fn policy_for(category: QuestionCategory) -> AdaptiveResponsePolicy {
        let mut turn = ConversationTurn::new(
            SpeakerLabel::Interviewer,
            "how would you design a globally distributed rate limiter for our public api platform"
                .to_string(),
            0.9,
        );
        turn.utterance_intent = UtteranceIntent::Question;
        turn.question_category = category;
        resolve_adaptive_policy(turn, UserProfile::default(), "en".to_string())
    }

    #[test]
    fn live_budget_respects_policy_cap_and_floor() {
        let policy = policy_for(QuestionCategory::SystemDesign);
        let budget = live_token_budget(GeminiModel::Gemini25Flash, policy.clone(), QuestionCategory::SystemDesign);
        assert!(budget >= 96);
        assert!(budget <= policy.max_output_tokens);
        // 240 base + 80 category + 180 band boost, under the 520 policy cap
        assert_eq!(budget, 240 + 80 + 180);
    }

    #[test]
    fn live_budget_never_exceeds_cross_platform_ceiling() {
        let mut policy = policy_for(QuestionCategory::SystemDesign);
        policy.max_output_tokens = MAX_LIVE_BUDGET + 10_000;
        assert!(live_token_budget(GeminiModel::Gemini25Flash, policy, QuestionCategory::SystemDesign) <= MAX_LIVE_BUDGET);
    }

    #[test]
    fn recovery_budget_scales_and_caps() {
        let policy = policy_for(QuestionCategory::SystemDesign);
        let live = live_token_budget(GeminiModel::Gemini25Flash, policy.clone(), QuestionCategory::SystemDesign);
        let recovery = recovery_token_budget(GeminiModel::Gemini25Flash, live, policy.clone());
        assert!(recovery >= live);
        assert!(recovery <= 720);
        assert!(recovery <= policy.alternative_max_output_tokens);
    }

    #[test]
    fn pro_models_get_larger_recovery_caps() {
        let policy = policy_for(QuestionCategory::SystemDesign);
        let flash = recovery_token_budget(GeminiModel::Gemini25Flash, 600, policy.clone());
        let pro = recovery_token_budget(GeminiModel::Gemini25Pro, 600, policy);
        assert!(pro >= flash);
    }

    #[test]
    fn cut_off_threshold_by_band() {
        assert_eq!(cut_off_signal_threshold(policy_for(QuestionCategory::SystemDesign)), 6);
        let micro = policy_for(QuestionCategory::SmallTalk);
        assert_eq!(cut_off_signal_threshold(micro), 4);
    }
}
