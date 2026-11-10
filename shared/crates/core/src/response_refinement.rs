//! What happens to a generated answer between the model and the screen.
//!
//! Each turn may spend one quality retry, so the first gate that fails gets it
//! and the gates after it get none. That makes `GATE_ORDER` a product decision:
//! it says which failure is worth the turn's only second attempt.
//!
//! The flow is `plan_refinement`, then `resolve_refinement_retry` if a retry
//! ran, then `refinement_verdict`. Clients run the model call and supply the
//! two facts they measure themselves (see `RefinementAnswer`).
//!
//! Ported from the sequence in macOS `ResponseManager`, with two deliberate
//! changes: the profile-fact gate now goes first, and text the user has already
//! been shown is committed (see below).
//!
//! ## Shown text is committed
//!
//! The app streams an answer to the screen before it is judged, and the user
//! starts reading it aloud. A retry or a withhold then rewrites or removes words
//! already being spoken, for a second billed request and several seconds. So when
//! `RefinementAnswer::shown_to_user` is set, the answer may be finished or trimmed
//! but never rewritten or removed, unless it is harmful: it contradicts a fact in
//! the user's own profile (`ProfileFact`), or it is not a usable answer at all
//! (`InvalidOutput`, `LowQuality`). Every other gate is about style and does not
//! claim the retry or withhold the answer. A text-integrity problem is repaired
//! locally, and a cut-off ending is trimmed to its last complete sentence, by
//! `finish_shown_answer`, with no model request. An answer nothing was shown of
//! (cached, speculative, non-streamed, or a preview the policy hid) is judged
//! exactly as before.

use crate::foundation_text::trim_whitespace;
use crate::models::{MeetingType, QuestionCategory, UtteranceIntent};
use crate::response_quality::{
    quality_auto_fix, quality_is_likely_cut_off, ResponseBand, ResponseQualityScore,
};
use crate::response_relevance::{
    has_self_focused_client_call_opening, has_text_integrity_issues,
    has_unprompted_client_call_jargon, is_likely_generic_off_topic,
};
use crate::response_retry::QualityRetryFlags;
use crate::response_sanitizer::sanitize_response_output;
use crate::response_text_processor::{
    is_ambiguous_follow_up_question, is_invalid_generated_output, truncate_to_last_complete_sentence,
};
use crate::assumed_parts::{ends_on_sentence_end, strip_trailing_closers};
use crate::turn_admission::spoken_word_count;
use once_cell::sync::Lazy;
use regex::Regex;
use std::collections::HashSet;

/// Cut-off signal floor when judging the original answer of a retry.
const DEFAULT_CUT_OFF_SIGNAL_WORDS: i32 = 6;
/// Word overlap a retry needs to count as the same answer, improved.
const REPLACEMENT_SIMILARITY_FLOOR: f64 = 0.55;
/// A reply to a vague follow-up below this has not grounded the follow-up.
const AMBIGUOUS_FOLLOW_UP_MINIMUM_WORDS: usize = 18;
const COMPLETE_SHORT_ANSWER_MINIMUM_WORDS: usize = 3;
/// The gates that may rewrite text the user has already been shown: a fact that
/// contradicts their profile, or an answer that is not usable at all.
const SHOWN_ANSWER_GATES: [RefinementGate; 2] =
    [RefinementGate::ProfileFact, RefinementGate::LowQuality];
const SENTENCE_TERMINATORS: [char; 10] = ['.', '!', '?', '。', '！', '？', '।', '॥', '؟', '۔'];

// ─────────────────────────────────────────────
// MARK: - Interface
// ─────────────────────────────────────────────

/// A check a generated answer can fail, and that a retry can repair.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum RefinementGate {
    LowQuality,
    OffTopic,
    AmbiguousFollowUp,
    Shallow,
    ClientCall,
    TextIntegrity,
    ProfileFact,
}

/// The order gates claim the turn's retry in.
///
/// A wrong figure from the user's own profile goes first. It is the one failure
/// the verdict always withholds, so losing the retry to a cosmetic gate left the
/// user with no answer.
const GATE_ORDER: [RefinementGate; 7] = [
    RefinementGate::ProfileFact,
    RefinementGate::LowQuality,
    RefinementGate::OffTopic,
    RefinementGate::AmbiguousFollowUp,
    RefinementGate::Shallow,
    RefinementGate::ClientCall,
    RefinementGate::TextIntegrity,
];

/// The turn an answer is being judged against.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct RefinementTurn {
    pub question: String,
    pub expected_language: Option<String>,
    pub meeting_type: MeetingType,
    pub utterance_intent: UtteranceIntent,
    pub question_category: QuestionCategory,
    pub band: ResponseBand,
    pub min_words: u32,
}

/// An answer under judgement.
///
/// `needs_more_depth` and `has_profile_fact_conflict` are measured by the
/// client: depth counts words with the platform's tokenizer, and the fact check
/// reads the client's profile model. `shown_to_user` is true only when words of
/// this answer really reached the screen (a hidden preview does not count), which
/// the client knows and the core cannot.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct RefinementAnswer {
    pub text: String,
    pub quality: ResponseQualityScore,
    pub needs_more_depth: bool,
    pub has_profile_fact_conflict: bool,
    pub shown_to_user: bool,
}

/// What a retry produced.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct RefinementRetry {
    pub text: String,
    pub has_profile_fact_conflict: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum RefinementPlan {
    /// Nothing to retry: go on to the verdict.
    Proceed,
    Retry {
        gate: RefinementGate,
        flags: QualityRetryFlags,
    },
    /// The answer is unusable and no retry can run.
    Withhold,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum RefinementRetryOutcome {
    KeepOriginal,
    UseRetried { text: String },
    Withhold,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum RefinementWithholdReason {
    InvalidOutput,
    CutOff,
    TooShallow,
    BelowMeetingDepth,
    ProfileFactConflict,
    LowQuality,
    OffTopic,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum RefinementVerdict {
    Deliver,
    Withhold { reason: RefinementWithholdReason },
}

// ─────────────────────────────────────────────
// MARK: - Plan
// ─────────────────────────────────────────────

/// Decide whether this answer earns the turn's retry. `can_retry` is false when
/// an earlier recovery already spent it.
#[uniffi::export]
pub fn plan_refinement(
    answer: RefinementAnswer,
    turn: RefinementTurn,
    can_retry: bool,
) -> RefinementPlan {
    if !can_retry {
        // The self-description backstop only earns a retry; without one the answer is kept.
        return if answer.quality.requires_replacement() {
            RefinementPlan::Withhold
        } else {
            RefinementPlan::Proceed
        };
    }

    GATE_ORDER
        .into_iter()
        .filter(|gate| !answer.shown_to_user || SHOWN_ANSWER_GATES.contains(gate))
        .find(|gate| gate_fails(*gate, &answer, &turn))
        .map_or(RefinementPlan::Proceed, |gate| RefinementPlan::Retry {
            gate,
            flags: retry_flags(gate),
        })
}

fn gate_fails(gate: RefinementGate, answer: &RefinementAnswer, turn: &RefinementTurn) -> bool {
    let text = answer.text.as_str();
    match gate {
        RefinementGate::LowQuality => answer.quality.requires_replacement() || describes_instead_of_answering(text, &turn.question),
        RefinementGate::OffTopic => {
            is_likely_generic_off_topic(text, &turn.question, turn.expected_language.clone())
        }
        RefinementGate::AmbiguousFollowUp => {
            is_ambiguous_follow_up_question(turn.question.clone())
                && spoken_word_count(text) < AMBIGUOUS_FOLLOW_UP_MINIMUM_WORDS
        }
        RefinementGate::Shallow => answer.needs_more_depth,
        RefinementGate::ClientCall => {
            turn.meeting_type == MeetingType::SalesCall
                && breaks_client_call_rules(text, &turn.question)
        }
        RefinementGate::TextIntegrity => has_text_integrity_issues(text),
        RefinementGate::ProfileFact => answer.has_profile_fact_conflict,
    }
}

fn retry_flags(gate: RefinementGate) -> QualityRetryFlags {
    let none = QualityRetryFlags {
        force_relevance: false,
        force_plain_language: false,
        force_text_cleanup: false,
        force_continuation: false,
        force_fact_accuracy: false,
    };
    match gate {
        RefinementGate::LowQuality => none,
        RefinementGate::OffTopic | RefinementGate::Shallow => QualityRetryFlags {
            force_relevance: true,
            ..none
        },
        RefinementGate::AmbiguousFollowUp => QualityRetryFlags {
            force_relevance: true,
            force_continuation: true,
            ..none
        },
        RefinementGate::ClientCall => QualityRetryFlags {
            force_plain_language: true,
            ..none
        },
        RefinementGate::TextIntegrity => QualityRetryFlags {
            force_text_cleanup: true,
            ..none
        },
        RefinementGate::ProfileFact => QualityRetryFlags {
            force_relevance: true,
            force_text_cleanup: true,
            force_fact_accuracy: true,
            ..none
        },
    }
}

/// Questions that ask for the user's own past or self ("Tell me about a time you…").
/// A hypothetical ("How would you handle…") is not one: there, "I would" is the answer.
static OWN_PAST_QUESTION: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)\b(?:(?:a|the|one) (?:time|situation|moment|instance|occasion) (?:when |that |where )?(?:you|your)|have you ever|(?:an? )?(?:example|instance) (?:of a time |when |where )?(?:you|from your)|(?:tell|walk|talk|describe)[a-z ]{0,25}\b(?:your|you(?:'|’)ve) (?:experience|background|career|past)|your (?:biggest|greatest|worst|proudest) (?:weakness|strength|failure|mistake|achievement|accomplishment)|(?:a|your) (?:mistake|failure|conflict|disagreement) (?:you|at work))").unwrap()
});
/// An opening that says what the speaker would/could/can share, describe or explain
/// instead of saying it.
static SELF_DESCRIBING_OPENING: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)^\W*(?:I|we)(?:\s+would|\s+could|\s+can|\s+will|\s+might|(?:'|’)d|(?:'|’)ll)\s+(?:like to\s+|be happy to\s+|love to\s+|happily\s+|gladly\s+)?(?:share|describe|explain|discuss|talk about|walk you through|walk through|tell you (?:about|the story)|give you (?:an? )?(?:example|instance)|give (?:an? )?(?:example|instance))\b").unwrap()
});

/// Whether an answer to a question about the user's own past or self opens by describing
/// the answer it could give ("I would share a small mistake…") instead of giving it. Such
/// an answer is not usable and earns the quality retry even when it was already shown.
pub(crate) fn asks_for_own_past(question: &str) -> bool {
    OWN_PAST_QUESTION.is_match(question)
}

fn describes_instead_of_answering(text: &str, question: &str) -> bool {
    if !OWN_PAST_QUESTION.is_match(question) {
        return false;
    }
    let opening = text.trim_start_matches(|c: char| c.is_whitespace() || c == '\u{ab}');
    let Some(found) = SELF_DESCRIBING_OPENING.find(opening) else { return false };
    // "I'd describe myself as direct" is an answer.
    let after = opening[found.end()..].trim_start().to_lowercase();
    !after.starts_with("myself")
}

fn breaks_client_call_rules(text: &str, question: &str) -> bool {
    has_unprompted_client_call_jargon(text, question) || has_self_focused_client_call_opening(text)
}

// ─────────────────────────────────────────────
// MARK: - Retry outcome
// ─────────────────────────────────────────────

/// Decide what a retry changes. `retried` is `None` when it failed or was
/// superseded. Only a low-quality answer is withheld then: every other gate
/// failed on an answer that is still worth judging.
#[uniffi::export]
pub fn resolve_refinement_retry(
    gate: RefinementGate,
    original: String,
    retried: Option<RefinementRetry>,
    turn: RefinementTurn,
) -> RefinementRetryOutcome {
    // An answer that only described itself is replaced by any retry that does not, and is
    // never withheld when the retry fails or describes itself again.
    if gate == RefinementGate::LowQuality && describes_instead_of_answering(&original, &turn.question) {
        return match retried {
            Some(r) if !trim_whitespace(&r.text).is_empty() && !describes_instead_of_answering(&r.text, &turn.question) => {
                RefinementRetryOutcome::UseRetried { text: r.text }
            }
            _ => RefinementRetryOutcome::KeepOriginal,
        };
    }
    let Some(retried) = retried else {
        return if gate == RefinementGate::LowQuality {
            RefinementRetryOutcome::Withhold
        } else {
            RefinementRetryOutcome::KeepOriginal
        };
    };

    let text = if gate == RefinementGate::TextIntegrity {
        sanitize_response_output(retried.text)
    } else {
        retried.text
    };
    let accepted = match gate {
        RefinementGate::LowQuality | RefinementGate::OffTopic => {
            should_accept_replacement(&original, &text, &turn)
        }
        RefinementGate::AmbiguousFollowUp | RefinementGate::Shallow => true,
        RefinementGate::ClientCall => !breaks_client_call_rules(&text, &turn.question),
        RefinementGate::TextIntegrity => !has_text_integrity_issues(&text),
        RefinementGate::ProfileFact => !retried.has_profile_fact_conflict,
    };

    if accepted {
        RefinementRetryOutcome::UseRetried { text }
    } else {
        RefinementRetryOutcome::KeepOriginal
    }
}

/// A retry may rewrite a broken answer freely. A sound one it must only
/// improve, so a retry that wandered off the answer is not taken.
fn should_accept_replacement(original: &str, refined: &str, turn: &RefinementTurn) -> bool {
    let original = trim_whitespace(original);
    let refined = trim_whitespace(refined);
    if original.is_empty() || refined.is_empty() {
        return false;
    }

    let is_cut_off = quality_is_likely_cut_off(
        original.to_string(),
        DEFAULT_CUT_OFF_SIGNAL_WORDS,
        false,
        false,
        false,
    );
    is_cut_off
        || is_likely_generic_off_topic(original, &turn.question, turn.expected_language.clone())
        || jaccard_word_similarity(original, refined) >= REPLACEMENT_SIMILARITY_FLOOR
}

// ─────────────────────────────────────────────
// MARK: - Verdict
// ─────────────────────────────────────────────

/// Decide whether the final answer is shown. `answer.quality` is the plain
/// score for this text: the session and grounding penalties steer the retry,
/// and don't by themselves withhold an answer that retry could not improve.
#[uniffi::export]
pub fn refinement_verdict(answer: RefinementAnswer, turn: RefinementTurn) -> RefinementVerdict {
    match withhold_reason(&answer, &turn) {
        Some(reason) => RefinementVerdict::Withhold { reason },
        None => RefinementVerdict::Deliver,
    }
}

fn withhold_reason(
    answer: &RefinementAnswer,
    turn: &RefinementTurn,
) -> Option<RefinementWithholdReason> {
    let text = answer.text.as_str();
    if is_invalid_generated_output(text.to_string()) {
        return Some(RefinementWithholdReason::InvalidOutput);
    }
    let cut_off_signal_words = verdict_cut_off_signal_words(turn);
    if quality_is_likely_cut_off(text.to_string(), cut_off_signal_words, false, false, false) {
        // Shown text is trimmed, not withheld, as long as a usable answer is left.
        let trimmable = answer.shown_to_user
            && trim_shown_answer(text.to_string(), turn.min_words, cut_off_signal_words as u32).is_some();
        if !trimmable {
            return Some(RefinementWithholdReason::CutOff);
        }
    }
    if answer.shown_to_user {
        // Depth and relevance are style: the user is already reading the answer.
        return if answer.has_profile_fact_conflict {
            Some(RefinementWithholdReason::ProfileFactConflict)
        } else if answer.quality.requires_replacement() {
            Some(RefinementWithholdReason::LowQuality)
        } else {
            None
        };
    }
    // The depth retry has already run. A complete one-line reply ("17% of 2,340
    // is 397.8.") is the right answer to a lookup or a sum; withholding it
    // leaves the user with nothing at all.
    if answer.needs_more_depth && !is_complete_short_answer(text) {
        return Some(RefinementWithholdReason::TooShallow);
    }
    if is_below_required_meeting_depth(text, turn) {
        return Some(RefinementWithholdReason::BelowMeetingDepth);
    }
    if answer.has_profile_fact_conflict {
        return Some(RefinementWithholdReason::ProfileFactConflict);
    }
    if answer.quality.requires_replacement() {
        return Some(RefinementWithholdReason::LowQuality);
    }
    if is_likely_generic_off_topic(text, &turn.question, turn.expected_language.clone()) {
        return Some(RefinementWithholdReason::OffTopic);
    }
    None
}

fn verdict_cut_off_signal_words(turn: &RefinementTurn) -> i32 {
    (turn.min_words / 3).max(4) as i32
}

/// The fewest words a shown answer needs to still be an answer for its band: half
/// the band's minimum. It is the same ratio the clients' depth check uses
/// (`needsMoreResponseDepth`), without that check's absolute six-word floor, so a
/// finished "Got it." stays an answer in the Micro band. The text must also end
/// on a sentence terminator, which is what keeps a fragment from passing.
fn shown_answer_minimum_words(min_words: u32) -> usize {
    (min_words / 2).max(1) as usize
}

/// Text the user has been shown, cut at its last complete sentence, when that is
/// still a usable answer for the band; `None` when little or nothing usable was
/// shown. A model request to replace shown text is only justified then.
/// `cut_off_signal_words` is the band's `cut_off_signal_threshold`: the cut text
/// must not read as cut off by the same measure. If the last whole sentence
/// still does (an unclosed bracket), it goes too, and the one before it is tried.
#[uniffi::export]
pub fn trim_shown_answer(text: String, min_words: u32, cut_off_signal_words: u32) -> Option<String> {
    let minimum = shown_answer_minimum_words(min_words);
    let mut candidate = truncate_to_last_complete_sentence(text);
    loop {
        if spoken_word_count(&candidate) < minimum {
            return None;
        }
        let ends_a_sentence = ends_on_sentence_end(&candidate);
        if ends_a_sentence
            && !is_invalid_generated_output(candidate.clone())
            && !quality_is_likely_cut_off(candidate.clone(), cut_off_signal_words as i32, false, false, false)
        {
            return Some(candidate);
        }
        // Drop the last sentence: strip its terminator, then cut at the one before.
        let without_last = strip_trailing_closers(&candidate).trim_end_matches(|c| SENTENCE_TERMINATORS.contains(&c));
        let shorter = truncate_to_last_complete_sentence(without_last.to_string());
        if shorter == candidate || !ends_on_sentence_end(&shorter) {
            return None;
        }
        candidate = shorter;
    }
}

/// Finish text the user has been shown without a model request: repair a text
/// integrity problem with the sanitizer and the quality auto-fix, and trim a
/// cut-off ending to its last complete sentence. The text is returned unchanged
/// when it needs nothing, or when nothing usable would remain (the verdict then
/// decides). Call it before `plan_refinement` on a shown answer and deliver what
/// it returns.
#[uniffi::export]
pub fn finish_shown_answer(text: String, turn: RefinementTurn) -> String {
    let mut text = trim_whitespace(&text).to_string();
    if has_text_integrity_issues(&text) {
        let sanitized = trim_whitespace(&sanitize_response_output(text.clone())).to_string();
        let fixed = trim_whitespace(&quality_auto_fix(sanitized.clone())).to_string();
        text = [fixed, sanitized]
            .into_iter()
            .find(|candidate| !candidate.is_empty())
            .unwrap_or(text);
    }
    let signal = verdict_cut_off_signal_words(&turn);
    if quality_is_likely_cut_off(text.clone(), signal, false, false, false) {
        if let Some(trimmed) = trim_shown_answer(text.clone(), turn.min_words, signal as u32) {
            return trimmed;
        }
    }
    text
}

/// A finished one-line reply, which is still a real answer after the depth
/// retry.
#[uniffi::export]
pub fn is_complete_short_answer(text: &str) -> bool {
    let trimmed = trim_whitespace(text);
    spoken_word_count(trimmed) >= COMPLETE_SHORT_ANSWER_MINIMUM_WORDS && ends_on_sentence_end(trimmed)
}

fn is_below_required_meeting_depth(text: &str, turn: &RefinementTurn) -> bool {
    let words = spoken_word_count(text);
    if turn.meeting_type == MeetingType::SalesCall
        && turn.utterance_intent == UtteranceIntent::Question
        && matches!(turn.band, ResponseBand::Standard | ResponseBand::Expanded)
    {
        return words < (turn.min_words as usize / 2).max(24);
    }
    if turn.meeting_type == MeetingType::Presentation
        && turn.utterance_intent == UtteranceIntent::Instruction
        && !matches!(
            turn.question_category,
            QuestionCategory::Unknown | QuestionCategory::SmallTalk
        )
    {
        return words < 20;
    }
    false
}

/// Words that turn a question into a different one however alike the rest is.
const MEANING_WORDS: &[&str] = &[
    "not", "no", "never", "none", "without", "except", "unless", "neither", "nor", "more",
    "less", "fewer", "before", "after", "above", "below", "under", "over", "first", "last",
    "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
    "hundred", "thousand", "million", "billion",
];

/// True when the two versions of a question differ in a number or a negation.
/// Word overlap cannot see this: "cut costs by 10%" and "cut costs by 20%" are
/// almost the same words, and an answer to one is wrong for the other.
#[uniffi::export]
pub fn questions_differ_in_meaning(a: &str, b: &str) -> bool {
    let words = |text: &str| -> HashSet<String> {
        text.chars()
            .flat_map(char::to_lowercase)
            .collect::<String>()
            .split_whitespace()
            .map(|word| {
                word.trim_matches(|c: char| !c.is_alphanumeric() && c != '%')
                    .to_string()
            })
            .filter(|word| !word.is_empty())
            .collect()
    };
    let (words_a, words_b) = (words(a), words(b));
    words_a.symmetric_difference(&words_b).any(|word| {
        word.chars().any(char::is_numeric)
            || word.ends_with("n't")
            || word.ends_with("n’t")
            || MEANING_WORDS.contains(&word.as_str())
    })
}

/// Jaccard similarity between the word sets of two strings. Letters lowercase
/// one at a time, as Swift's do, so a Greek final sigma stays a sigma.
#[uniffi::export]
pub fn jaccard_word_similarity(a: &str, b: &str) -> f64 {
    let words = |text: &str| -> HashSet<String> {
        let lowered: String = text.chars().flat_map(char::to_lowercase).collect();
        lowered.split_whitespace().map(str::to_string).collect()
    };
    let (words_a, words_b) = (words(a), words(b));
    if words_a.is_empty() && words_b.is_empty() {
        return 0.0;
    }
    let intersection = words_a.intersection(&words_b).count();
    let union = words_a.union(&words_b).count();
    intersection as f64 / union as f64
}

#[cfg(test)]
#[path = "response_refinement_tests.rs"]
mod tests;
