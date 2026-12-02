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
use once_cell::sync::Lazy;
use regex::Regex;

static CODE_REQUEST: Lazy<Regex> = Lazy::new(|| {
    Regex::new(concat!(
        r"(?i)^(?:(?:can|could|would) you\s+)?(?:please\s+)?",
        r"(?:now\s+)?(?:(?:write|give|show|provide|generate)\s+(?:me\s+|us\s+)?",
        r"(?:(?:a|an|the|some|complete|full|working|runnable|minimal|production-ready|",
        r"python|javascript|typescript|java|rust|go|swift|ruby|kotlin|php|bash|shell|sql|",
        r"c\+\+|c#|c|[0-9]+)\s+)*",
        r"(?:code|function|class|method|script|program|query|sql|regex|snippet|implementation)\b",
        r"|(?:implement|code)\s+(?:(?:it|this)\b|[^.!?;]*",
        r"\b(?:cache|queue|stack|tree|graph|parser|search|sort|algorithm|function|class|method|iterator|limiter|encoder|decoder)\b))"
    ))
    .expect("code request pattern should compile")
});

fn requests_code(turn: &ConversationTurn, intent: UtteranceIntent) -> bool {
    matches!(intent, UtteranceIntent::Question | UtteranceIntent::Instruction | UtteranceIntent::Unknown)
        && CODE_REQUEST.is_match(turn.text.trim_start())
}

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
    pub requires_code: bool,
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
    let requires_code = requests_code(&turn, context.intent);
    let band = resolved_band(&context);
    let budget = sentence_and_word_budget(band, profile.length, context.intent);
    let prefers_bullets =
        // The bullet switch was retired: a full answer lists only when the speech
        // asks for several items; Key points is the always-list format.
        should_use_bullets(&context.lowered, band, context.category);
    let max_output_tokens = token_budget(band, &profile, &speech_language_code);

    // A cached answer is in the language it was generated for: the same words
    // asked again after the spoken language was (re)detected must not return the
    // old one. English keys keep their original shape.
    let spoken_language = turn.detected_language.trim().to_lowercase();
    let language_part = (!spoken_language.is_empty() && spoken_language != "en")
        .then(|| format!("lang-{spoken_language}"));

    let mut cache_variant_parts = vec![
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
    ];
    cache_variant_parts.extend(language_part);
    let language_scale = language_token_multiplier(&profile);
    cache_variant_parts.extend((language_scale > 1).then(|| format!("{LANGUAGE_SCALE_KEY_PREFIX}{language_scale}")));
    cache_variant_parts.extend(requires_code.then(|| "code".to_string()));
    let cache_variant_key = cache_variant_parts.join("|");



    AdaptiveResponsePolicy {
        utterance_intent: context.intent,
        band,
        min_sentences: budget.min_sentences,
        max_sentences: budget.max_sentences,
        min_words: budget.min_words,
        max_words: budget.max_words,
        max_output_tokens,
        requires_code,
        prefers_bullets,
        allows_multiple_paragraphs: band == ResponseBand::Expanded,
        should_lead_with_direct_answer: should_lead_directly(context.intent, context.category),
        speakability_hint: if matches!(context.intent, UtteranceIntent::Question | UtteranceIntent::Unknown) {
            SELF_FACT_HINT.to_string()
        } else {
            speakability_hint(band, context.category, context.intent).to_string()
        },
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
        // A fact about the user is not a substantive answer: padding it to the
        // style's depth is how a missing fact becomes an invented one.
        if matches!(context.intent, UtteranceIntent::Question | UtteranceIntent::Unknown) {

            // Asking what was said earlier ("what volume did I say we handle?")
            // is answered in one line; padding it to interview depth got the
            // correct short answer rejected as "below the resolved depth".
            if is_conversation_recall(&context.lowered, context.word_count) {
                return ResponseBand::Micro;
            }
        }
        // Small talk has no interview-depth answer. Padding it to the style's
        // band is how a reply ends up reciting the user's role to fill space.
        if matches!(context.intent, UtteranceIntent::Question)
            && context.category == QuestionCategory::SmallTalk
        {
            return if is_micro_prompt(&context.lowered, context.word_count, context.category) {
                ResponseBand::Micro
            } else {
                ResponseBand::Short
            };
        }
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
        MeetingGroup::Casual => band_min(band, ResponseBand::Short),
        // A working meeting keeps replies short by default, but a substantive
        // question (design, technical, case) or a Comprehensive style may take a
        // standard answer, so the Length setting still has an effect here.
        MeetingGroup::Meeting => {
            let substantive = context.intent == UtteranceIntent::Question
                && (is_depth_sensitive(context.category)
                    || context.profile.length == ResponseLength::Comprehensive);
            band_min(band, if substantive { ResponseBand::Standard } else { ResponseBand::Short })
        }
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

    // Seniority deepens substantive topics only. A senior asked "How was your
    // weekend?" or "Where are you based?" still owes a short reply; raising
    // every question gave small talk a 140-280 word budget.
    if context.is_senior_level() {
        if !context.is_reflective_topic() {
            return band;
        }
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
        // Short / Medium / Long must differ visibly inside every band, and even
        // Long stays sayable in about a minute: the old Expanded+Comprehensive
        // budget (300-520 words) was two to three minutes of speech, while
        // Concise and Detailed overlapped almost entirely.
        ResponseBand::Short => match length {
            Concise => budget(1, 2, 8, 35),
            Detailed => budget(1, 3, 18, 60),
            Comprehensive => budget(2, 4, 30, 80),
        },
        ResponseBand::Standard => match length {
            Concise => budget(2, 3, 30, 60),
            Detailed => budget(3, 5, 60, 120),
            Comprehensive => budget(4, 7, 90, 160),
        },
        ResponseBand::Expanded => match length {
            Concise => budget(3, 5, 60, 110),
            Detailed => budget(4, 8, 110, 190),
            Comprehensive => budget(5, 9, 130, 220),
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

/// Tokens a word costs outside English, relative to English: Bengali, Hindi,
/// Arabic and CJK answers take about twice as many.
fn language_token_multiplier(profile: &UserProfile) -> u32 {
    if profile.interview_language.eq_ignore_ascii_case("en") {
        1
    } else {
        2
    }
}

/// The key part that records a non-English token allowance (`x2`). English keys
/// keep their original shape.
const LANGUAGE_SCALE_KEY_PREFIX: &str = "x";

/// How many times the English token allowance this policy was resolved with,
/// read back from its key so callers need not carry the language separately.
#[uniffi::export]
pub fn policy_language_scale(policy: AdaptiveResponsePolicy) -> u32 {
    language_scale_of(&policy)
}

pub(crate) fn language_scale_of(policy: &AdaptiveResponsePolicy) -> u32 {
    policy
        .cache_variant_key
        .split('|')
        .find_map(|part| part.strip_prefix(LANGUAGE_SCALE_KEY_PREFIX)?.parse::<u32>().ok())
        .unwrap_or(1)
        .max(1)
}

fn token_budget(band: ResponseBand, profile: &UserProfile, speech_language_code: &str) -> u32 {
    let multiplier = language_token_multiplier(profile);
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

/// Sits next to the question in the response mode, where it is read last: the
/// system prompt's rule alone was not enough to stop a one-line invented answer.
/// It names the user's own words in the conversation as a source, as the system
/// prompt's rule 6 does: "profile only" made models blank out a position the
/// user had stated two lines earlier.
const SELF_FACT_HINT: &str = "If this asks for a checkable fact about you, use only your profile or your own earlier words; follow PERSONAL DETAILS POLICY for unknown facts. For a general explanation, use general knowledge without inventing personal history. The target is a ceiling, not a quota: when most of the answer would be missing personal facts, say less, with no more than two «your …» cues.";

/// The question asks the user for something about themselves. A closed fact (name,
/// age, school...) is one line; so is an intro ("tell me about yourself") with no CV
/// or notes behind it: a single fill-in-the-blanks sentence. Full interview depth
/// for either can only be filled with invention.
/// The question is about the conversation itself: what a speaker said or
/// mentioned earlier. Only the speech act counts ("did I say", "did you
/// mention"); "you mentioned X, what was the hardest part?" is a probe that
/// still needs a full answer.
fn is_conversation_recall(text: &str, word_count: u32) -> bool {
    const RECALL: &[&str] = &[
        "did i say", "did i mention", "did i tell", "did you say", "did you mention",
        "did you tell me", "what i said", "what you said", "what i mentioned",
        "what you mentioned", "remind me what",
    ];
    const OPEN: &[&str] = &["why", "would", "explain", "describe", "walk me", "approach", "think"];
    if word_count > 22 {
        return false;
    }
    let padded = format!(" {} ", text);
    RECALL.iter().any(|r| text.contains(r))
        && !OPEN.iter().any(|o| contains_word_phrase(&padded, o))
}

fn is_self_intro(text: &str, word_count: u32) -> bool {
    const INTRO: &[&str] = &[
        "about yourself", "introduce yourself", "your background", "your story", "who you are",
        "walk me through your resume", "walk me through your cv",
    ];
    word_count <= 14 && INTRO.iter().any(|i| text.contains(i))
}

/// What a question asks of the user about themselves, split by stakes. The system
/// prompt allows a generic reply to a low-stakes topic (mood, plans, tastes, free
/// time) and requires a «your …» cue for anything checkable, so the answer-side
/// guard has to tell the two apart: "What's your name and what do you do in your
/// spare time?" asks for both.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) struct SelfQuestion {
    /// A fact the other person could check: name, age, place, employer, school,
    /// title, credentials, pay, contact, or (with no background) an intro.
    pub checkable: bool,
    /// A topic where a plausible, generic reply is fine.
    pub low_stakes: bool,
}

/// Phrases that make a self question low-stakes. Longest first: "what do you do
/// in your free time" must go whole, or its "what do you do" would read as a
/// request for the user's job.
const LOW_STAKES_TOPICS: &[&str] = &[
    "what do you do when you're not working", "what do you do when you are not working",
    "what do you do in your spare time", "what do you do in your free time",
    "what do you do outside of work", "what do you do outside work",
    "what do you do on the weekends", "what do you do on the weekend",
    "what do you do on weekends", "what do you do after work", "what do you do for fun",
    "outside of work", "outside work", "in your spare time", "in your free time",
    "your spare time", "your free time", "spare time", "free time", "for fun",
    "hobbies", "hobby", "your weekends", "your weekend", "weekends",
];

/// For the answer-side guard: what does this question ask the user about
/// themselves (or, with no CV or notes behind them, about their background)?
pub(crate) fn self_question(question: &str, no_background: bool) -> SelfQuestion {
    let lowered = question.to_lowercase();
    let words = word_count(&lowered);
    let mut checkable_part = lowered.clone();
    for topic in LOW_STAKES_TOPICS {
        checkable_part = checkable_part.replace(topic, " ");
    }
    SelfQuestion {
        checkable: is_self_fact_lookup(&checkable_part, words)
            || (no_background && is_self_intro(&checkable_part, words)),
        low_stakes: checkable_part != lowered,
    }
}

/// A closed question asking for one fact about the person answering (name, age,
/// place, employer, school, title, pay, contact). The fact nouns are a bounded
/// set — the fields of a CV and an intro — so this does not enumerate questions.
/// Anything that asks for reasoning or a story ("why", "when ...", "with X") is
/// left to the normal depth rules.
fn is_self_fact_lookup(text: &str, word_count: u32) -> bool {
    const OPEN: &[&str] = &[
        "why", " when ", " if ", " while ", " during ", " about ", "think", "would",
        "explain", "describe", "walk me", "approach",
    ];
    const FACTS: &[&str] = &[
        "your name", "call you", "how old", "your age", "birthday", "where do you live",
        "where are you from", "where are you based", "where you live", "which city",
        "what city", "which country", "what country", "hometown", "nationality",
        "what do you do", "for a living", "day job", "your job", "job title", "your title",
        "your role", "your position", "occupation", "profession", "who do you work",
        "work for", "work at", "your employer", "your company", "which company",
        "what company", "which university", "what university", "which school", "what school",
        "where did you study", "where did you graduate", "your degree", "what did you study",
        "your major", "salary", "compensation", "notice period", "your email",
        "email address", "phone number", "your number", "linkedin", "portfolio",
        "how many years", "languages do you speak", "who am i speaking", "who am i talking",
        "who are you", "do for work", "line of work", "what you do", "where do you stay",
        "where do you reside", "neighbourhood", "neighborhood", "area do you live", "live in",
        "where were you born", "last name", "first name", "full name", "where did you train",
        "last job", "previous job", "previous company", "last company", "last role", "previous role",
        "current employer", "married", "your kids", "children", "health condition", "your health", "visa", "award", "certification", "relocat", "work remotely", "where are you currently", "where do you currently", "languages do you", "fluent in",
    ];
    if word_count > 14 {
        return false;
    }
    let padded = format!(" {} ", text);
    // "experience with X" asks about a skill, not a CV field.
    let about_a_skill = padded.contains(" with ") && (text.contains("experience") || text.contains("years"));
    // "your position on X" asks for a stance, not a job title.
    let about_a_stance = ["position on ", "position regarding ", "position toward"]
        .iter()
        .any(|s| text.contains(s));
    // The caller asking who is on the line addresses nobody by "you".
    let addressed = text.contains("who am i speaking")
        || text.contains("who am i talking")
        || ["you", "your", "yours", "yourself"]
            .iter()
            .any(|w| contains_word_phrase(text, w));
    addressed
        && !about_a_skill
        && !about_a_stance
        && !OPEN.iter().any(|o| padded.contains(o))
        && FACTS.iter().any(|f| text.contains(f))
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
    // "What's your plan for the weekend?" is a pleasantry, not a request for steps.
    if category == QuestionCategory::SmallTalk {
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
    LIST_SIGNALS.iter().any(|s| contains_word_phrase(text, s))
}

/// Counted per script: a whole Japanese, Chinese or Thai sentence has no
/// spaces, and counting them would size every such question as one word.
fn word_count(text: &str) -> u32 {
    crate::turn_admission::spoken_word_count(text) as u32
}

#[cfg(test)]
#[path = "adaptive_response_policy_tests.rs"]
mod tests;
