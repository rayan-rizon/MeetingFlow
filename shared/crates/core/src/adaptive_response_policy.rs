//! Adaptive response policy — resolves response length band, sentence/word/token
//! budgets, and formatting hints from utterance intent, question category,
//! meeting type, and user preferences.
//!
//! Canonical port of the macOS `AdaptiveResponsePolicy.swift` (the source of
//! truth; the C# copy had drifted). Platform façades pass a `ConversationTurn`
//! and `UserProfile` and receive a fully-resolved policy record — no policy
//! logic remains platform-side.
//!
//! `speech_language_code` is the active STT language (macOS:
//! `WhisperModelResolver.currentLanguageCode()`); it controls the token-budget
//! cap and is deliberately distinct from `profile.interview_language`, which
//! controls the budget multiplier — matching the Swift behaviour.

use crate::models::{
    ConversationTurn, MeetingType, QuestionCategory, ResponseLength, UserProfile, UtteranceIntent,
};
use crate::response_quality::ResponseBand;

// ─────────────────────────────────────────────
// MARK: - Policy record
// ─────────────────────────────────────────────

/// Fully-resolved response policy. All derived values (sampling params, cache
/// key) are computed at resolve time so façades carry no logic.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct AdaptiveResponsePolicy {
    pub utterance_intent: UtteranceIntent,
    pub band: ResponseBand,
    pub min_sentences: u32,
    pub max_sentences: u32,
    pub min_words: u32,
    pub max_words: u32,
    pub max_output_tokens: u32,
    pub prefers_bullets: bool,
    pub allows_multiple_paragraphs: bool,
    pub should_lead_with_direct_answer: bool,
    pub speakability_hint: String,
    pub is_brief: bool,
    /// Per-band nucleus sampling probability. Tighter for micro/short.
    pub top_p: f64,
    /// Per-band top-K sampling. Fewer candidates for fast micro replies.
    pub top_k: u32,
    pub alternative_max_output_tokens: u32,
    pub cache_variant_key: String,
}

// ─────────────────────────────────────────────
// MARK: - Band helpers
// ─────────────────────────────────────────────

fn band_rank(band: ResponseBand) -> u8 {
    match band {
        ResponseBand::Micro => 0,
        ResponseBand::Short => 1,
        ResponseBand::Standard => 2,
        ResponseBand::Expanded => 3,
    }
}

fn band_min(a: ResponseBand, b: ResponseBand) -> ResponseBand {
    if band_rank(a) <= band_rank(b) { a } else { b }
}

fn band_max(a: ResponseBand, b: ResponseBand) -> ResponseBand {
    if band_rank(a) >= band_rank(b) { a } else { b }
}

/// Matches Swift `AdaptiveResponseBand.displayName` — embedded in cache keys.
pub(crate) fn band_display_name(band: ResponseBand) -> &'static str {
    match band {
        ResponseBand::Micro => "Micro reply",
        ResponseBand::Short => "Short reply",
        ResponseBand::Standard => "Standard reply",
        ResponseBand::Expanded => "Expanded reply",
    }
}

// ─────────────────────────────────────────────
// MARK: - Meeting-type policy groups
// ─────────────────────────────────────────────

/// The policy only distinguishes seven meeting behaviours; the richer
/// `MeetingType` variants collapse into these buckets. Must stay aligned with
/// the Windows `MeetingTypeNormalizer.ToKey` grouping.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum MeetingGroup {
    Interview,
    Meeting,
    ClientCall,
    Presentation,
    Casual,
    Brainstorming,
    Unknown,
}

pub(crate) fn meeting_group(meeting_type: MeetingType) -> MeetingGroup {
    match meeting_type {
        MeetingType::Interview => MeetingGroup::Interview,
        MeetingType::BusinessMeeting
        | MeetingType::TeamSync
        | MeetingType::OneOnOne
        | MeetingType::ProjectPlanning => MeetingGroup::Meeting,
        MeetingType::Casual | MeetingType::Networking => MeetingGroup::Casual,
        MeetingType::SalesCall | MeetingType::CustomerSupport => MeetingGroup::ClientCall,
        MeetingType::Presentation | MeetingType::Training => MeetingGroup::Presentation,
        MeetingType::Brainstorming => MeetingGroup::Brainstorming,
        MeetingType::Unknown => MeetingGroup::Unknown,
    }
}

// ─────────────────────────────────────────────
// MARK: - Resolution context
// ─────────────────────────────────────────────

struct PolicyContext<'a> {
    profile: &'a UserProfile,
    intent: UtteranceIntent,
    category: QuestionCategory,
    trimmed: String,
    lowered: String,
    word_count: u32,
    baseline_band: ResponseBand,
}

impl<'a> PolicyContext<'a> {
    fn new(turn: &ConversationTurn, profile: &'a UserProfile) -> Self {
        let trimmed = turn.text.trim().to_string();
        let lowered = trimmed.to_lowercase();
        let word_count = word_count(&trimmed);
        Self {
            profile,
            intent: turn.utterance_intent,
            category: turn.question_category,
            trimmed,
            lowered,
            word_count,
            baseline_band: baseline_band(profile.length),
        }
    }

    fn is_concise(&self) -> bool {
        self.profile.length == ResponseLength::Concise
    }

    fn is_deep_client_call_category(&self) -> bool {
        matches!(
            self.category,
            QuestionCategory::SystemDesign | QuestionCategory::CaseStudy
        )
    }

    fn should_clamp_expanded_client_call(&self, band: ResponseBand) -> bool {
        band == ResponseBand::Expanded
            && self.intent == UtteranceIntent::Question
            && !self.is_deep_client_call_category()
    }

    fn contains_experience_level(&self, keywords: &[&str]) -> bool {
        let level = self.profile.experience_level.to_lowercase();
        keywords.iter().any(|k| level.contains(k))
    }

    fn is_senior_level(&self) -> bool {
        self.contains_experience_level(&["senior", "lead", "principal", "staff", "director"])
    }

    fn is_junior_level(&self) -> bool {
        self.contains_experience_level(&["junior", "entry", "associate"])
    }

    fn is_reflective_topic(&self) -> bool {
        is_depth_sensitive(self.category)
            || is_reflective_follow_up_text(&self.category.display_name().to_lowercase())
            || is_reflective_follow_up_text(&self.lowered)
    }
}

fn is_depth_sensitive(category: QuestionCategory) -> bool {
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

// ─────────────────────────────────────────────
// MARK: - Public API
// ─────────────────────────────────────────────

/// Resolve the adaptive response policy for a turn and profile.
///
/// `speech_language_code` caps the token budget for non-English speech; pass
/// "en" when unknown.
#[uniffi::export]
pub fn resolve_adaptive_policy(
    turn: ConversationTurn,
    profile: UserProfile,
    speech_language_code: String,
) -> AdaptiveResponsePolicy {
    let context = PolicyContext::new(&turn, &profile);
    let band = resolved_band(&context);
    let budget = sentence_and_word_budget(band, profile.length, context.intent);
    let prefers_bullets =
        profile.use_bullet_points && should_use_bullets(&context.lowered, band, context.category);
    let max_output_tokens = token_budget(band, &profile, &speech_language_code);

    let cache_variant_key = [
        context.intent.serialized_value().to_string(),
        band_display_name(band).to_string(),
        format!("s{}-{}", budget.min_sentences, budget.max_sentences),
        format!("w{}-{}", budget.min_words, budget.max_words),
        format!("t{max_output_tokens}"),
        if prefers_bullets { "bullets" } else { "prose" }.to_string(),
        if band == ResponseBand::Expanded {
            "multi-paragraph"
        } else {
            "single-paragraph"
        }
        .to_string(),
    ]
    .join("|");

    AdaptiveResponsePolicy {
        utterance_intent: context.intent,
        band,
        min_sentences: budget.min_sentences,
        max_sentences: budget.max_sentences,
        min_words: budget.min_words,
        max_words: budget.max_words,
        max_output_tokens,
        prefers_bullets,
        allows_multiple_paragraphs: band == ResponseBand::Expanded,
        should_lead_with_direct_answer: should_lead_directly(context.intent, context.category),
        speakability_hint: speakability_hint(band, context.category, context.intent).to_string(),
        is_brief: band_rank(band) <= band_rank(ResponseBand::Short),
        top_p: match band {
            ResponseBand::Micro => 0.85,
            ResponseBand::Short => 0.88,
            ResponseBand::Standard => 0.90,
            ResponseBand::Expanded => 0.92,
        },
        top_k: match band {
            ResponseBand::Micro => 20,
            ResponseBand::Short => 25,
            ResponseBand::Standard => 30,
            ResponseBand::Expanded => 35,
        },
        alternative_max_output_tokens: (max_output_tokens * 2 + 64).min(1536),
        cache_variant_key,
    }
}

/// Reflective follow-up detection ("tell me more", "elaborate", …). Exported
/// because both platforms use it outside the policy resolver too.
#[uniffi::export]
pub fn is_reflective_follow_up(text: String) -> bool {
    is_reflective_follow_up_text(&text)
}

fn is_reflective_follow_up_text(text: &str) -> bool {
    const TRIGGERS: [&str; 12] = [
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
    TRIGGERS.iter().any(|t| lower.contains(t))
}

// ─────────────────────────────────────────────
// MARK: - Band resolution
// ─────────────────────────────────────────────

fn resolved_band(context: &PolicyContext) -> ResponseBand {
    if matches!(meeting_group(context.profile.meeting_type), MeetingGroup::Interview | MeetingGroup::Unknown) {
        // The selected interview style governs every substantive answer.
        // Classifier labels, prompt word count, and seniority shape content,
        // but cannot silently turn the same style into a one-line answer.
        return match context.intent {
            UtteranceIntent::Acknowledgement | UtteranceIntent::CheckIn
            | UtteranceIntent::Scheduling | UtteranceIntent::Filler => ResponseBand::Micro,
            UtteranceIntent::Instruction if !is_substantive_instruction(context.category) => ResponseBand::Micro,
            UtteranceIntent::Statement => ResponseBand::Short,
            UtteranceIntent::Question | UtteranceIntent::Unknown | UtteranceIntent::Instruction => {
                match context.profile.length {
                    ResponseLength::Concise | ResponseLength::Detailed => ResponseBand::Standard,
                    ResponseLength::Comprehensive => ResponseBand::Expanded,
                }
            }
        };
    }
    let intent_band = band_after_intent(context);
    let meeting_band = band_after_meeting_type(intent_band, context);
    adjusted_band_for_experience_level(meeting_band, context)
}

fn band_after_intent(context: &PolicyContext) -> ResponseBand {
    if crate::response_quality::is_role_play(context.trimmed.clone()) {
        return ResponseBand::Micro;
    }

    match context.intent {
        UtteranceIntent::Acknowledgement
        | UtteranceIntent::CheckIn
        | UtteranceIntent::Scheduling
        | UtteranceIntent::Filler => ResponseBand::Micro,
        UtteranceIntent::Instruction if is_substantive_instruction(context.category) => band_max(
            band_for_question(context.baseline_band, context),
            ResponseBand::Standard,
        ),
        UtteranceIntent::Instruction => ResponseBand::Micro,
        UtteranceIntent::Statement => band_for_statement(
            context.word_count,
            context.baseline_band,
            meeting_group(context.profile.meeting_type),
        ),
        UtteranceIntent::Question | UtteranceIntent::Unknown => {
            band_for_question(context.baseline_band, context)
        }
    }
}

fn band_for_question(baseline_band: ResponseBand, context: &PolicyContext) -> ResponseBand {
    let prompt_band = band_after_prompt_length(baseline_band, context);
    band_after_question_category(prompt_band, context)
}

fn band_after_prompt_length(band: ResponseBand, context: &PolicyContext) -> ResponseBand {
    if is_micro_prompt(&context.lowered, context.word_count, context.category) {
        return ResponseBand::Micro;
    }
    if is_short_prompt(&context.lowered, context.word_count, context.category) {
        return band_min(band, ResponseBand::Short);
    }
    band
}

fn band_after_question_category(band: ResponseBand, context: &PolicyContext) -> ResponseBand {
    match context.category {
        QuestionCategory::SystemDesign => band_max(
            band,
            if context.is_concise() {
                ResponseBand::Standard
            } else {
                ResponseBand::Expanded
            },
        ),
        QuestionCategory::Behavioral | QuestionCategory::CaseStudy => band_max(
            band,
            if context.is_concise() {
                ResponseBand::Short
            } else {
                ResponseBand::Standard
            },
        ),
        QuestionCategory::Technical | QuestionCategory::Situational | QuestionCategory::Roleplay => {
            band_max(band, ResponseBand::Short)
        }
        QuestionCategory::SmallTalk => band_min(band, ResponseBand::Short),
        QuestionCategory::Competency | QuestionCategory::CultureFit => {
            if context.word_count <= 6 && context.is_concise() {
                band_min(band, ResponseBand::Short)
            } else {
                band
            }
        }
        QuestionCategory::Unknown => {
            if is_reflective_follow_up_text(&context.lowered) {
                band_max(band, ResponseBand::Short)
            } else {
                band
            }
        }
    }
}

fn band_after_meeting_type(band: ResponseBand, context: &PolicyContext) -> ResponseBand {
    match meeting_group(context.profile.meeting_type) {
        MeetingGroup::Meeting | MeetingGroup::Casual => band_min(band, ResponseBand::Short),
        MeetingGroup::ClientCall => {
            if context.should_clamp_expanded_client_call(band) {
                ResponseBand::Standard
            } else {
                band
            }
        }
        MeetingGroup::Presentation => {
            let substantive_turn = context.intent == UtteranceIntent::Question
                || (context.intent == UtteranceIntent::Instruction
                    && is_substantive_instruction(context.category));
            let substantive_instruction = context.intent == UtteranceIntent::Instruction
                && is_substantive_instruction(context.category);
            if !substantive_turn
                || (!substantive_instruction
                    && is_short_prompt(&context.lowered, context.word_count, context.category))
            {
                ResponseBand::Short
            } else {
                band
            }
        }
        MeetingGroup::Brainstorming => {
            if band == ResponseBand::Micro {
                ResponseBand::Short
            } else {
                band
            }
        }
        MeetingGroup::Interview | MeetingGroup::Unknown => band,
    }
}

fn band_for_statement(
    word_count: u32,
    baseline_band: ResponseBand,
    group: MeetingGroup,
) -> ResponseBand {
    let allows_expanded_discussion = matches!(
        group,
        MeetingGroup::Meeting | MeetingGroup::Brainstorming | MeetingGroup::ClientCall
    );

    if allows_expanded_discussion && word_count > 18 {
        return band_min(
            band_max(baseline_band, ResponseBand::Short),
            ResponseBand::Standard,
        );
    }

    band_min(
        band_max(baseline_band, ResponseBand::Micro),
        ResponseBand::Short,
    )
}

fn adjusted_band_for_experience_level(band: ResponseBand, context: &PolicyContext) -> ResponseBand {
    if context.intent != UtteranceIntent::Question {
        return band;
    }

    // Role-play / creative prompts stay brief even for seniors.
    if crate::response_quality::is_role_play(context.lowered.clone()) {
        return band;
    }

    if context.is_senior_level() {
        return band_max(
            band,
            if context.is_concise() {
                ResponseBand::Standard
            } else {
                ResponseBand::Expanded
            },
        );
    }

    if context.is_junior_level() {
        return band_min(band, ResponseBand::Standard);
    }

    // Mid-level: enforce a standard floor for complex/reflective topics.
    if context.is_reflective_topic() {
        return band_max(band, ResponseBand::Standard);
    }
    band
}

fn baseline_band(length: ResponseLength) -> ResponseBand {
    match length {
        ResponseLength::Concise => ResponseBand::Short,
        ResponseLength::Detailed => ResponseBand::Standard,
        ResponseLength::Comprehensive => ResponseBand::Expanded,
    }
}

// ─────────────────────────────────────────────
// MARK: - Budgets
// ─────────────────────────────────────────────

struct SentenceWordBudget {
    min_sentences: u32,
    max_sentences: u32,
    min_words: u32,
    max_words: u32,
}

const fn budget(
    min_sentences: u32,
    max_sentences: u32,
    min_words: u32,
    max_words: u32,
) -> SentenceWordBudget {
    SentenceWordBudget {
        min_sentences,
        max_sentences,
        min_words,
        max_words,
    }
}

fn sentence_and_word_budget(
    band: ResponseBand,
    length: ResponseLength,
    intent: UtteranceIntent,
) -> SentenceWordBudget {
    use ResponseLength::{Comprehensive, Concise, Detailed};
    match band {
        // The prompt tells the model to answer a plain acknowledgement in one to
        // three words ("Got it.", "Makes sense."), so a four-word floor would
        // charge a length penalty for doing exactly as it was told — and, worse,
        // spend a retry re-asking for a longer version of a correct reply.
        ResponseBand::Micro if is_minimal_reply_intent(intent) => budget(1, 1, 1, 24),
        ResponseBand::Micro => budget(1, 1, 4, 24),
        ResponseBand::Short => match length {
            Concise => budget(1, 3, 12, 48),
            Detailed => budget(1, 3, 18, 56),
            Comprehensive => budget(1, 4, 30, 64),
        },
        ResponseBand::Standard => match length {
            Concise => budget(2, 4, 40, 95),
            Detailed => budget(3, 5, 50, 115),
            Comprehensive => budget(2, 6, 80, 155),
        },
        ResponseBand::Expanded => match length {
            Concise => budget(3, 6, 60, 160),
            Detailed => budget(4, 8, 140, 280),
            Comprehensive => budget(6, 10, 300, 520),
        },
    }
}

/// Intents whose correct reply is a couple of words.
fn is_minimal_reply_intent(intent: UtteranceIntent) -> bool {
    matches!(
        intent,
        UtteranceIntent::Acknowledgement | UtteranceIntent::Filler
    )
}

fn token_budget(band: ResponseBand, profile: &UserProfile, speech_language_code: &str) -> u32 {
    let multiplier: u32 = if profile.interview_language.eq_ignore_ascii_case("en") {
        1
    } else {
        2
    };
    let base_budget: u32 = match (profile.length, band) {
        (ResponseLength::Concise, ResponseBand::Micro) => 48,
        (ResponseLength::Concise, ResponseBand::Short) => 96,
        (ResponseLength::Concise, ResponseBand::Standard) => 160,
        (ResponseLength::Concise, ResponseBand::Expanded) => 220,
        (ResponseLength::Detailed, ResponseBand::Micro) => 64,
        (ResponseLength::Detailed, ResponseBand::Short) => 128,
        (ResponseLength::Detailed, ResponseBand::Standard) => 320,
        (ResponseLength::Detailed, ResponseBand::Expanded) => 520,
        (ResponseLength::Comprehensive, ResponseBand::Micro) => 72,
        (ResponseLength::Comprehensive, ResponseBand::Short) => 192,
        (ResponseLength::Comprehensive, ResponseBand::Standard) => 420,
        (ResponseLength::Comprehensive, ResponseBand::Expanded) => 960,
    };
    (base_budget * multiplier).min(length_max_output_tokens(profile.length, speech_language_code))
}

/// Swift `ResponseLength.maxOutputTokens` — capped by the active *speech*
/// language, not the profile's interview language.
fn length_max_output_tokens(length: ResponseLength, speech_language_code: &str) -> u32 {
    let multiplier: u32 = if speech_language_code.eq_ignore_ascii_case("en") {
        1
    } else {
        2
    };
    let base: u32 = match length {
        ResponseLength::Concise => 384,
        ResponseLength::Detailed => 768,
        ResponseLength::Comprehensive => 1536,
    };
    base * multiplier
}

// ─────────────────────────────────────────────
// MARK: - Formatting decisions
// ─────────────────────────────────────────────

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

fn speakability_hint(
    band: ResponseBand,
    category: QuestionCategory,
    intent: UtteranceIntent,
) -> &'static str {
    if intent == UtteranceIntent::Instruction && is_substantive_instruction(category) {
        return band_speakability_hint(band, category);
    }
    if let Some(intent_hint) = intent_speakability_hint(intent) {
        return intent_hint;
    }
    band_speakability_hint(band, category)
}

fn is_substantive_instruction(category: QuestionCategory) -> bool {
    !matches!(category, QuestionCategory::Unknown | QuestionCategory::SmallTalk)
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

fn band_speakability_hint(band: ResponseBand, category: QuestionCategory) -> &'static str {
    match band {
        ResponseBand::Micro => "Keep it short, but still answer in a complete sentence if possible.",
        ResponseBand::Short => "Give a compact answer with one useful detail, not a fragment.",
        ResponseBand::Standard => {
            if matches!(
                category,
                QuestionCategory::Technical | QuestionCategory::SystemDesign
            ) {
                "Be clear and grounded, but still complete: answer, explain briefly, and name one trade-off or example."
            } else {
                "Give the answer plus one concrete supporting detail or example."
            }
        }
        ResponseBand::Expanded => {
            "Develop the answer fully with context, reasoning, and one concrete result or trade-off."
        }
    }
}

// ─────────────────────────────────────────────
// MARK: - Prompt classification
// ─────────────────────────────────────────────

fn is_micro_prompt(text: &str, word_count: u32, category: QuestionCategory) -> bool {
    if category == QuestionCategory::SmallTalk && word_count <= 8 {
        return true;
    }
    if word_count <= 3 {
        return true;
    }

    // A greeting embedded in a substantive question must not shrink its answer.
    // Longer social/check-in turns are already handled by their intent.
    if word_count > 8 {
        return false;
    }

    // Greetings match on word boundaries: substring matching would flag any
    // text containing "hi" or "hey" inside a word ("this", "architecture").
    const GREETINGS: [&str; 5] = ["hello", "hi", "hey", "thanks", "thank you"];
    if GREETINGS.iter().any(|g| contains_word_phrase(text, g)) {
        return true;
    }

    const PHRASES: [&str; 9] = [
        "can you hear me",
        "hear me properly",
        "are you there",
        "good morning",
        "good afternoon",
        "good evening",
        "tea or coffee",
        "grab a tea",
        "grab a coffee",
    ];
    PHRASES.iter().any(|p| text.contains(p))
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

fn is_short_prompt(text: &str, word_count: u32, category: QuestionCategory) -> bool {
    if category == QuestionCategory::SmallTalk {
        return true;
    }
    if word_count <= 10 {
        return true;
    }

    const PHRASES: [&str; 7] = [
        "what are you doing right now",
        "how are you",
        "what's up",
        "tell me about yourself",
        "walk me through",
        "why this role",
        "why this company",
    ];
    if PHRASES.iter().any(|p| text.contains(p)) {
        return true;
    }

    text.starts_with("what ") && word_count <= 14
}

fn should_use_bullets(text: &str, band: ResponseBand, category: QuestionCategory) -> bool {
    // Micro only. A four-word acknowledgement must never be a list.
    //
    // The floor used to be Standard, which made the user's bullet-point setting
    // dead in the app's most common meeting type: `band_after_meeting_type`
    // caps Business Meeting and Casual at Short, so those turns could never
    // reach Standard and never qualified for bullets however the setting was
    // configured. Bullets still require the speech to signal a list (or a
    // system-design/case-study question), and the response-mode line stays
    // conditional — "if you need structure" — so a single-point answer is
    // still prose.
    if band_rank(band) < band_rank(ResponseBand::Short) {
        return false;
    }
    if matches!(
        category,
        QuestionCategory::SystemDesign | QuestionCategory::CaseStudy
    ) {
        return true;
    }

    const LIST_SIGNALS: [&str; 8] = [
        "top", "list", "steps", "ways", "reasons", "approach", "framework", "plan",
    ];
    LIST_SIGNALS.iter().any(|s| text.contains(s))
}

fn word_count(text: &str) -> u32 {
    text.split_whitespace().count() as u32
}

#[cfg(test)]
#[path = "adaptive_response_policy_tests.rs"]
mod tests;
