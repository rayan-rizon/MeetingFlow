//! Streaming token budgets — caps live and recovery generation by model,
//! category, and resolved policy. Port of `ResponseStreamingBudget.swift`.

use crate::adaptive_response_policy::AdaptiveResponsePolicy;
use crate::models::{GeminiModel, QuestionCategory};
use crate::response_quality::ResponseBand;

/// Hard cross-platform ceiling for a single visible live answer. Policies may
/// tune within this limit but cannot accidentally create unbounded stream cost.
pub const MAX_LIVE_BUDGET: u32 = 2_048;
const CODE_LIVE_TOKENS: u32 = 768;
const CODE_RECOVERY_TOKENS: u32 = 1_280;

/// Token budget for the live streaming call.
#[uniffi::export]
pub fn live_token_budget(
    model: GeminiModel,
    policy: AdaptiveResponsePolicy,
    category: QuestionCategory,
) -> u32 {
    if policy.requires_code {
        return policy.max_output_tokens.max(CODE_LIVE_TOKENS).min(MAX_LIVE_BUDGET);
    }
    // Room for the diagram a design answer ends with, on top of its words.
    let diagram = if category == QuestionCategory::SystemDesign
        && matches!(policy.band, ResponseBand::Standard | ResponseBand::Expanded)
    {
        crate::answer_diagram::DIAGRAM_TOKEN_ALLOWANCE
    } else {
        0
    };
    // The cap is tuned in English tokens; the policy already scaled its own
    // allowance for a language that costs more tokens per word, so the cap scales
    // with it. Otherwise a Bengali answer is cut at half the words it was asked for.
    let cap = (model_base_cap(model) + category_boost(category) + band_boost(&policy))
        * crate::adaptive_response_policy::language_scale_of(&policy);
    let capped = (policy.max_output_tokens + diagram)
        .min(cap + diagram)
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
    if policy.requires_code {
        return live_token_budget.max(CODE_RECOVERY_TOKENS).min(MAX_LIVE_BUDGET);
    }
    // The fast models are non-reasoning tiers (reasoning is disabled on every
    // request), so they share the recovery cap. Sonnet is chosen for code and
    // hard problems, whose complete answers run longer.
    let recovery_cap = match model {
        GeminiModel::ClaudeSonnet55 => {
            if policy.band == ResponseBand::Expanded { 960 } else { 560 }
        }
        GeminiModel::Gpt6Luna
        | GeminiModel::DeepSeekV4Flash
        | GeminiModel::ClaudeHaiku55
        | GeminiModel::DeepSeekV41Flash
        | GeminiModel::Glm53Flash => {
            if policy.band == ResponseBand::Expanded { 720 } else { 420 }
        }
    };

    let recovery_cap = recovery_cap * crate::adaptive_response_policy::language_scale_of(&policy);
    let budget = live_token_budget.max((f64::from(live_token_budget) * 1.25) as u32);
    // Never below the live call: a retry of a design answer still needs the
    // room its diagram was given.
    budget
        .max(128)
        .min(policy.alternative_max_output_tokens.min(recovery_cap))
        .max(live_token_budget.min(MAX_LIVE_BUDGET))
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
        GeminiModel::ClaudeSonnet55 => 320,
        GeminiModel::Gpt6Luna
        | GeminiModel::DeepSeekV4Flash
        | GeminiModel::ClaudeHaiku55
        | GeminiModel::DeepSeekV41Flash
        | GeminiModel::Glm53Flash => 240,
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
        let budget = live_token_budget(GeminiModel::Gpt6Luna, policy.clone(), QuestionCategory::SystemDesign);
        assert!(budget >= 96);
        assert!(budget <= policy.max_output_tokens + crate::answer_diagram::DIAGRAM_TOKEN_ALLOWANCE);
        // The Detailed/standard policy caps the words at 320 tokens; a design
        // answer gets room for its diagram on top.
        assert_eq!(budget, 320 + crate::answer_diagram::DIAGRAM_TOKEN_ALLOWANCE);
        assert_eq!(live_token_budget(GeminiModel::Gpt6Luna, policy.clone(), QuestionCategory::Technical), 320);
    }

    #[test]
    fn live_budget_never_exceeds_cross_platform_ceiling() {
        let mut policy = policy_for(QuestionCategory::SystemDesign);
        policy.max_output_tokens = MAX_LIVE_BUDGET + 10_000;
        assert!(live_token_budget(GeminiModel::Gpt6Luna, policy, QuestionCategory::SystemDesign) <= MAX_LIVE_BUDGET);
    }

    #[test]
    fn recovery_budget_scales_and_caps() {
        let policy = policy_for(QuestionCategory::SystemDesign);
        let live = live_token_budget(GeminiModel::Gpt6Luna, policy.clone(), QuestionCategory::SystemDesign);
        let recovery = recovery_token_budget(GeminiModel::Gpt6Luna, live, policy.clone());
        assert!(recovery >= live);
        assert!(recovery <= 720);
        assert!(recovery <= policy.alternative_max_output_tokens);
    }

    #[test]
    fn both_answer_models_share_the_recovery_cap() {
        let policy = policy_for(QuestionCategory::SystemDesign);
        assert_eq!(
            recovery_token_budget(GeminiModel::Gpt6Luna, 600, policy.clone()),
            recovery_token_budget(GeminiModel::DeepSeekV4Flash, 600, policy)
        );
    }

    #[test]
    fn cut_off_threshold_by_band() {
        assert_eq!(cut_off_signal_threshold(policy_for(QuestionCategory::SystemDesign)), 6);
        let mut micro = policy_for(QuestionCategory::SmallTalk);
        micro.band = ResponseBand::Micro;
        assert_eq!(cut_off_signal_threshold(micro), 4);
    }

    #[test]
    fn a_non_english_answer_keeps_the_policys_doubled_allowance() {
        // Bengali, Hindi and Arabic take about twice the tokens per word, so the
        // policy doubles its allowance. The model/category cap is tuned in
        // English tokens and must scale with it, or the answer is cut mid-sentence.
        let mut turn = ConversationTurn::new(
            SpeakerLabel::Interviewer,
            "tell me about a time you debugged a hard production incident under pressure".to_string(),
            0.9,
        );
        turn.utterance_intent = UtteranceIntent::Question;
        turn.question_category = QuestionCategory::Technical;
        let english = resolve_adaptive_policy(turn.clone(), UserProfile::default(), "en".to_string());
        let mut bengali_profile = UserProfile::default();
        bengali_profile.interview_language = "bn".to_string();
        let bengali = resolve_adaptive_policy(turn, bengali_profile, "bn".to_string());
        assert_eq!(bengali.max_output_tokens, english.max_output_tokens * 2);
        let english_live = live_token_budget(GeminiModel::Gpt6Luna, english.clone(), QuestionCategory::Technical);
        let bengali_live = live_token_budget(GeminiModel::Gpt6Luna, bengali.clone(), QuestionCategory::Technical);
        assert_eq!(english_live, 320);
        assert_eq!(bengali_live, bengali.max_output_tokens);
        // A repair of a cut-off Bengali answer gets room to finish it, as English does.
        let english_recovery = recovery_token_budget(GeminiModel::Gpt6Luna, english_live, english);
        assert!(english_recovery > english_live);
        let bengali_recovery = recovery_token_budget(GeminiModel::Gpt6Luna, bengali_live, bengali);
        assert!(bengali_recovery > bengali_live);
    }
}
