use super::{prompt_meeting_type, PromptMeetingType};
use crate::models::{
    ConversationTurn, QuestionCategory, ResponseLength, UserProfile, UtteranceIntent,
};

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub(super) enum AdaptiveResponseBand {
    Micro = 0,
    Short = 1,
    Standard = 2,
    Expanded = 3,
}

impl AdaptiveResponseBand {
    pub(super) fn display_name(self) -> &'static str {
        match self {
            AdaptiveResponseBand::Micro => "Micro reply",
            AdaptiveResponseBand::Short => "Short reply",
            AdaptiveResponseBand::Standard => "Standard reply",
            AdaptiveResponseBand::Expanded => "Expanded reply",
        }
    }
}

#[derive(Debug, Clone)]
pub(super) struct AdaptiveResponsePolicy {
    // Mirrors the Swift `AdaptiveResponsePolicy` shape. Retained for fidelity even
    // though the prompt text derives the intent label from the turn directly.
    #[allow(dead_code)]
    pub(super) utterance_intent: UtteranceIntent,
    pub(super) band: AdaptiveResponseBand,
    pub(super) min_sentences: i32,
    pub(super) max_sentences: i32,
    pub(super) min_words: i32,
    pub(super) max_words: i32,
    pub(super) prefers_bullets: bool,
    pub(super) allows_multiple_paragraphs: bool,
    pub(super) should_lead_with_direct_answer: bool,
    pub(super) speakability_hint: String,
}

struct ResolutionContext {
    trimmed_text: String,
    lowercased_text: String,
    word_count: usize,
    baseline_band: AdaptiveResponseBand,
    intent: UtteranceIntent,
    pmt: PromptMeetingType,
    category: QuestionCategory,
}

impl AdaptiveResponsePolicy {
    pub(super) fn resolve(turn: &ConversationTurn, profile: &UserProfile) -> Self {
        let ctx = ResolutionContext::new(turn, profile);
        let band = resolve_band(&ctx, profile);
        let (min_sentences, max_sentences, min_words, max_words) =
            sentence_and_word_budget(band, profile);

        Self {
            utterance_intent: ctx.intent,
            band,
            min_sentences,
            max_sentences,
            min_words,
            max_words,
            prefers_bullets: profile.use_bullet_points
                && should_use_bullets(&ctx.lowercased_text, band, ctx.category),
            allows_multiple_paragraphs: band == AdaptiveResponseBand::Expanded,
            should_lead_with_direct_answer: should_lead_directly(ctx.intent, ctx.category),
            speakability_hint: speakability_hint(band, ctx.category, ctx.intent),
        }
    }
}

impl ResolutionContext {
    fn new(turn: &ConversationTurn, profile: &UserProfile) -> Self {
        let trimmed_text = turn.text.trim().to_string();
        Self {
            lowercased_text: trimmed_text.to_lowercase(),
            trimmed_text,
            word_count: word_count(turn.text.trim()),
            baseline_band: baseline_band(profile.length),
            intent: turn.utterance_intent,
            pmt: prompt_meeting_type(profile),
            category: turn.question_category,
        }
    }
}

fn resolve_band(ctx: &ResolutionContext, profile: &UserProfile) -> AdaptiveResponseBand {
    let initial = if is_role_play(&ctx.trimmed_text) {
        AdaptiveResponseBand::Micro
    } else {
        ctx.baseline_band
    };
    let intent_band = band_for_intent(initial, ctx, profile);
    let meeting_band = apply_meeting_type_constraints(intent_band, ctx);
    adjusted_band_for_experience_level(meeting_band, profile, ctx)
}

fn band_for_intent(
    current: AdaptiveResponseBand,
    ctx: &ResolutionContext,
    profile: &UserProfile,
) -> AdaptiveResponseBand {
    match ctx.intent {
        UtteranceIntent::Acknowledgement
        | UtteranceIntent::CheckIn
        | UtteranceIntent::Instruction
        | UtteranceIntent::Scheduling
        | UtteranceIntent::Filler => AdaptiveResponseBand::Micro,
        UtteranceIntent::Statement => {
            band_for_statement(ctx.word_count, ctx.baseline_band, ctx.pmt)
        }
        UtteranceIntent::Question | UtteranceIntent::Unknown => {
            band_for_question(current, ctx, profile)
        }
    }
}

fn band_for_question(
    current: AdaptiveResponseBand,
    ctx: &ResolutionContext,
    profile: &UserProfile,
) -> AdaptiveResponseBand {
    let prompt_band = band_for_prompt_shape(current, ctx);
    apply_category_floor(prompt_band, ctx, profile)
}

fn band_for_prompt_shape(
    current: AdaptiveResponseBand,
    ctx: &ResolutionContext,
) -> AdaptiveResponseBand {
    if is_micro_prompt(&ctx.lowercased_text, ctx.word_count, ctx.category) {
        AdaptiveResponseBand::Micro
    } else if is_short_prompt(&ctx.lowercased_text, ctx.word_count, ctx.category) {
        current.min(AdaptiveResponseBand::Short)
    } else {
        current
    }
}

fn apply_category_floor(
    current: AdaptiveResponseBand,
    ctx: &ResolutionContext,
    profile: &UserProfile,
) -> AdaptiveResponseBand {
    match ctx.category {
        QuestionCategory::SystemDesign => current.max(system_design_floor(profile.length)),
        QuestionCategory::Behavioral | QuestionCategory::CaseStudy => {
            current.max(behavioral_floor(profile.length))
        }
        QuestionCategory::Technical
        | QuestionCategory::Situational
        | QuestionCategory::Roleplay => current.max(AdaptiveResponseBand::Short),
        QuestionCategory::SmallTalk => current.min(AdaptiveResponseBand::Short),
        QuestionCategory::Competency | QuestionCategory::CultureFit => {
            if ctx.word_count <= 6 && matches!(profile.length, ResponseLength::Concise) {
                current.min(AdaptiveResponseBand::Short)
            } else {
                current
            }
        }
        QuestionCategory::Unknown => {
            if is_reflective_follow_up(&ctx.lowercased_text) {
                current.max(AdaptiveResponseBand::Short)
            } else {
                current
            }
        }
    }
}

fn apply_meeting_type_constraints(
    band: AdaptiveResponseBand,
    ctx: &ResolutionContext,
) -> AdaptiveResponseBand {
    match ctx.pmt {
        PromptMeetingType::Meeting | PromptMeetingType::Casual => {
            band.min(AdaptiveResponseBand::Short)
        }
        PromptMeetingType::ClientCall => client_call_band(band, ctx),
        PromptMeetingType::Presentation => presentation_band(band, ctx),
        PromptMeetingType::Brainstorming => brainstorming_band(band),
        PromptMeetingType::Interview | PromptMeetingType::Unknown => band,
    }
}

fn client_call_band(band: AdaptiveResponseBand, ctx: &ResolutionContext) -> AdaptiveResponseBand {
    if should_downgrade_client_call_band(band, ctx) {
        AdaptiveResponseBand::Standard
    } else {
        band
    }
}

fn should_downgrade_client_call_band(band: AdaptiveResponseBand, ctx: &ResolutionContext) -> bool {
    band == AdaptiveResponseBand::Expanded
        && matches!(ctx.intent, UtteranceIntent::Question)
        && !matches!(
            ctx.category,
            QuestionCategory::SystemDesign | QuestionCategory::CaseStudy
        )
}

fn presentation_band(band: AdaptiveResponseBand, ctx: &ResolutionContext) -> AdaptiveResponseBand {
    if !matches!(ctx.intent, UtteranceIntent::Question)
        || is_short_prompt(&ctx.lowercased_text, ctx.word_count, ctx.category)
    {
        AdaptiveResponseBand::Short
    } else {
        band
    }
}

fn brainstorming_band(band: AdaptiveResponseBand) -> AdaptiveResponseBand {
    if band == AdaptiveResponseBand::Micro {
        AdaptiveResponseBand::Short
    } else {
        band
    }
}

fn adjusted_band_for_experience_level(
    band: AdaptiveResponseBand,
    profile: &UserProfile,
    ctx: &ResolutionContext,
) -> AdaptiveResponseBand {
    if !matches!(ctx.intent, UtteranceIntent::Question) || is_role_play(&ctx.lowercased_text) {
        return band;
    }

    let level = profile.experience_level.to_lowercase();
    if is_senior_level(&level) {
        return senior_floor(band, profile.length);
    }
    if is_junior_level(&level) {
        return band.min(AdaptiveResponseBand::Standard);
    }
    if is_reflective_topic(ctx) {
        return band.max(AdaptiveResponseBand::Standard);
    }
    band
}

fn is_reflective_topic(ctx: &ResolutionContext) -> bool {
    is_depth_sensitive_category(ctx.category)
        || matches!(ctx.category, QuestionCategory::Behavioral)
        || is_reflective_follow_up(&ctx.category.display_name().to_lowercase())
        || is_reflective_follow_up(&ctx.lowercased_text)
}

fn word_count(text: &str) -> usize {
    text.split(|c: char| c.is_whitespace())
        .filter(|s| !s.is_empty())
        .count()
}

fn is_role_play(text: &str) -> bool {
    let lowered = text.to_lowercase();
    lowered.contains("pretend") || lowered.contains("role-play") || lowered.contains("act as")
}

fn is_reflective_follow_up(text: &str) -> bool {
    let triggers = [
        "elaborate",
        "tell me more",
        "differently next time",
        "describe a situation",
        "give me an example",
        "what else",
        "why did you",
        "how did that",
        "could you explain",
        "walk me through",
        "anything else",
        "share",
    ];
    let lower = text.to_lowercase();
    triggers.iter().any(|t| lower.contains(t))
}

fn baseline_band(length: ResponseLength) -> AdaptiveResponseBand {
    match length {
        ResponseLength::Concise => AdaptiveResponseBand::Short,
        ResponseLength::Detailed => AdaptiveResponseBand::Standard,
        ResponseLength::Comprehensive => AdaptiveResponseBand::Expanded,
    }
}

fn is_micro_prompt(text: &str, word_count: usize, category: QuestionCategory) -> bool {
    if matches!(category, QuestionCategory::SmallTalk) && word_count <= 8 {
        return true;
    }
    if word_count <= 3 {
        return true;
    }
    // Greetings match on word boundaries: substring matching would flag any
    // text containing "hi" or "hey" inside a word ("this", "architecture").
    if ["hello", "hi", "hey", "thanks", "thank you"]
        .iter()
        .any(|g| contains_word_phrase(text, g))
    {
        return true;
    }
    [
        "can you hear me",
        "hear me properly",
        "are you there",
        "good morning",
        "good afternoon",
        "good evening",
        "tea or coffee",
        "grab a tea",
        "grab a coffee",
    ]
    .iter()
    .any(|p| text.contains(p))
}

fn contains_word_phrase(text: &str, phrase: &str) -> bool {
    let words: Vec<&str> = text
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .collect();
    let phrase_words: Vec<&str> = phrase.split_whitespace().collect();
    !phrase_words.is_empty()
        && words
            .windows(phrase_words.len())
            .any(|w| w == phrase_words.as_slice())
}

fn is_short_prompt(text: &str, word_count: usize, category: QuestionCategory) -> bool {
    if matches!(category, QuestionCategory::SmallTalk) || word_count <= 10 {
        return true;
    }
    let phrases = [
        "what are you doing right now",
        "how are you",
        "what's up",
        "tell me about yourself",
        "walk me through",
        "why this role",
        "why this company",
    ];
    phrases.iter().any(|p| text.contains(p)) || text.starts_with("what ") && word_count <= 14
}

fn band_for_statement(
    word_count: usize,
    baseline_band: AdaptiveResponseBand,
    meeting_type: PromptMeetingType,
) -> AdaptiveResponseBand {
    let allows_expanded_discussion = matches!(
        meeting_type,
        PromptMeetingType::Meeting
            | PromptMeetingType::Brainstorming
            | PromptMeetingType::ClientCall
    );

    if allows_expanded_discussion && word_count > 18 {
        return baseline_band
            .max(AdaptiveResponseBand::Short)
            .min(AdaptiveResponseBand::Standard);
    }
    baseline_band
        .max(AdaptiveResponseBand::Micro)
        .min(AdaptiveResponseBand::Short)
}

fn system_design_floor(length: ResponseLength) -> AdaptiveResponseBand {
    if matches!(length, ResponseLength::Concise) {
        AdaptiveResponseBand::Standard
    } else {
        AdaptiveResponseBand::Expanded
    }
}

fn behavioral_floor(length: ResponseLength) -> AdaptiveResponseBand {
    if matches!(length, ResponseLength::Concise) {
        AdaptiveResponseBand::Short
    } else {
        AdaptiveResponseBand::Standard
    }
}

fn senior_floor(band: AdaptiveResponseBand, length: ResponseLength) -> AdaptiveResponseBand {
    if matches!(length, ResponseLength::Concise) {
        band.max(AdaptiveResponseBand::Standard)
    } else {
        band.max(AdaptiveResponseBand::Expanded)
    }
}

fn is_senior_level(level: &str) -> bool {
    ["senior", "lead", "principal", "staff", "director"]
        .iter()
        .any(|needle| level.contains(needle))
}

fn is_junior_level(level: &str) -> bool {
    ["junior", "entry", "associate"]
        .iter()
        .any(|needle| level.contains(needle))
}

fn is_depth_sensitive_category(category: QuestionCategory) -> bool {
    matches!(
        category,
        QuestionCategory::Behavioral
            | QuestionCategory::Technical
            | QuestionCategory::Situational
            | QuestionCategory::Competency
            | QuestionCategory::CaseStudy
            | QuestionCategory::SystemDesign
    )
}

/// (min_sentences, max_sentences, min_words, max_words)
fn sentence_and_word_budget(
    band: AdaptiveResponseBand,
    profile: &UserProfile,
) -> (i32, i32, i32, i32) {
    match band {
        AdaptiveResponseBand::Micro => (1, 1, 4, 24),
        AdaptiveResponseBand::Short => match profile.length {
            ResponseLength::Concise => (1, 3, 12, 48),
            ResponseLength::Detailed => (1, 3, 18, 56),
            ResponseLength::Comprehensive => (1, 4, 30, 64),
        },
        AdaptiveResponseBand::Standard => match profile.length {
            ResponseLength::Concise => (1, 4, 40, 95),
            ResponseLength::Detailed => (1, 5, 50, 115),
            ResponseLength::Comprehensive => (2, 6, 80, 155),
        },
        AdaptiveResponseBand::Expanded => match profile.length {
            ResponseLength::Concise => (3, 6, 60, 160),
            ResponseLength::Detailed => (4, 8, 140, 280),
            ResponseLength::Comprehensive => (6, 10, 300, 520),
        },
    }
}

fn should_lead_directly(intent: UtteranceIntent, category: QuestionCategory) -> bool {
    match intent {
        UtteranceIntent::Question
        | UtteranceIntent::CheckIn
        | UtteranceIntent::Instruction
        | UtteranceIntent::Scheduling => true,
        UtteranceIntent::Acknowledgement
        | UtteranceIntent::Statement
        | UtteranceIntent::Filler
        | UtteranceIntent::Unknown => !matches!(
            category,
            QuestionCategory::Behavioral | QuestionCategory::CaseStudy
        ),
    }
}

fn should_use_bullets(text: &str, band: AdaptiveResponseBand, category: QuestionCategory) -> bool {
    // Must stay in step with `adaptive_response_policy::should_use_bullets`.
    // This copy decides the CURRENT RESPONSE MODE wording; that one decides the
    // `prefers_bullets` flag the platform sees. When they disagreed, the prompt
    // told the model to answer in prose while the policy reported that the user
    // wanted bullets.
    //
    // Micro only: a Standard floor made the setting dead in Business Meeting and
    // Casual, which `band_after_meeting_type` caps at Short.
    if band < AdaptiveResponseBand::Short {
        return false;
    }
    if matches!(
        category,
        QuestionCategory::SystemDesign | QuestionCategory::CaseStudy
    ) {
        return true;
    }
    [
        "top",
        "list",
        "steps",
        "ways",
        "reasons",
        "approach",
        "framework",
        "plan",
    ]
    .iter()
    .any(|s| text.contains(s))
}

fn speakability_hint(
    band: AdaptiveResponseBand,
    category: QuestionCategory,
    intent: UtteranceIntent,
) -> String {
    if let Some(hint) = intent_speakability_hint(intent) {
        return hint.to_string();
    }

    match band {
        AdaptiveResponseBand::Micro => {
            "Keep it short, but still answer in a complete sentence if possible.".to_string()
        }
        AdaptiveResponseBand::Short => {
            "Give a compact answer with one useful detail, not a fragment.".to_string()
        }
        AdaptiveResponseBand::Standard => standard_speakability_hint(category).to_string(),
        AdaptiveResponseBand::Expanded => {
            "Develop the answer fully with context, reasoning, and one concrete result or trade-off."
                .to_string()
        }
    }
}

fn intent_speakability_hint(intent: UtteranceIntent) -> Option<&'static str> {
    match intent {
        UtteranceIntent::Acknowledgement => Some("A brief natural acknowledgement is enough."),
        UtteranceIntent::CheckIn => {
            Some("Reply with a quick confirmation, correction, or tiny clarification.")
        }
        UtteranceIntent::Instruction => Some(
            "Confirm or respond to the instruction briefly without turning it into a full answer.",
        ),
        UtteranceIntent::Scheduling => Some(
            "Keep it practical: confirm timing, availability, or the next step in a short line.",
        ),
        UtteranceIntent::Statement => {
            Some("Respond to the point they made with a short, relevant conversational reply.")
        }
        UtteranceIntent::Filler => Some("Keep it extremely short and grounded in the moment."),
        UtteranceIntent::Question | UtteranceIntent::Unknown => None,
    }
}

fn standard_speakability_hint(category: QuestionCategory) -> &'static str {
    if matches!(
        category,
        QuestionCategory::Technical | QuestionCategory::SystemDesign
    ) {
        "Be clear and grounded, but still complete: answer, explain briefly, and name one trade-off or example."
    } else {
        "Give the answer plus one concrete supporting detail or example."
    }
}
