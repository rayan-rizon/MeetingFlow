//! Response text post-processing — finalization, policy fitting, meeting-type
//! footprints, and client-call plain-language rewriting.
//!
//! Port of `ResponseTextProcessor.swift`. Consumes the shared sanitizer and
//! fallback builder; platforms call `finalize_response_text` /
//! `fit_response_to_policy` instead of carrying this logic.

use crate::adaptive_response_policy::{meeting_group, AdaptiveResponsePolicy, MeetingGroup};
use crate::models::{ConversationTurn, QuestionCategory, ResponseLength, UserProfile, UtteranceIntent};
use crate::response_sanitizer::sanitize_response_output;
use once_cell::sync::Lazy;
use regex::Regex;

// ─────────────────────────────────────────────
// MARK: - Public API
// ─────────────────────────────────────────────

/// Sanitize + validate + apply meeting/profile footprints to generated text.
#[uniffi::export]
pub fn finalize_response_text(
    generated_text: String,
    turn: ConversationTurn,
    profile: UserProfile,
    prior_response: Option<String>,
) -> String {
    let policy = crate::resolve_adaptive_policy(turn.clone(), profile.clone(), turn.detected_language.clone());
    let list = profile.talking_points() || (policy.prefers_bullets && meeting_group(profile.meeting_type) != MeetingGroup::ClientCall);
    // A closing diagram is carried through untouched; the rules below are for prose.
    crate::answer_diagram::with_prose(&generated_text, |prose| {
        crate::answer_format::bullet_prose(finalize_prose(prose, turn, profile, prior_response), list)
    })
}

fn finalize_prose(
    generated_text: String,
    turn: ConversationTurn,
    profile: UserProfile,
    prior_response: Option<String>,
) -> String {
    let raw_invalid = is_invalid_generated_output(generated_text.clone());
    let mut output = sanitize_response_output(generated_text.clone()).trim().to_string();

    if raw_invalid || is_invalid_generated_output(output.clone()) {
        // A transport/provider error is not an answer. Returning an empty value lets
        // each UI surface display an explicit retry state instead of invented prose.
        return String::new();
    }

    if let Some(cue) = personal_detail_reply(&output, &turn, &profile) {
        return cue;
    }

    // A mark that addresses the user instead of speaking as the user is repaired in every meeting type.
    output = crate::assumed_parts::repair_addressed_marks(&output);

    // A drafted interview answer marks what it assumed inside «…». The prompt
    // keeps the marks modest; this makes it hold whichever model answered.
    if crate::assumed_parts::assumed_parts_allowed(&profile) {
        let language = match turn.detected_language.as_str() {
            "" | "auto" => profile.interview_language.as_str(),
            detected => detected,
        };
        output = crate::assumed_parts::guard_assumed_parts(&output, &profile, language);
    }

    let group = meeting_group(profile.meeting_type);
    // A request to promise something to the other party is never answered with a
    // fill-in cue (see `commitment_requests`); interviews keep their own rules.
    if group != MeetingGroup::Interview {
        let language = match turn.detected_language.as_str() {
            "" | "auto" => profile.interview_language.as_str(),
            detected => detected,
        };
        let english = language.is_empty() || language == "auto" || language.starts_with("en");
        if let Some(safe) = crate::commitment_requests::without_commitment_cues(&output, &turn.text, english) {
            output = safe;
        }
    }
    if matches!(group, MeetingGroup::Interview | MeetingGroup::Unknown) {
        // Interview depth comes from verified model output and its resolved
        // policy. Do not append canned prose or replace a thin follow-up with
        // an invented answer. All delivery paths validate the generated text.
        return output;
    }
    // Client calls get plain language only. A first sentence starting "I…" or
    // "My…" used to be replaced by a canned opener, which deleted the answer
    // itself ("I'm opening at $58,000", "I can offer account credit"); the
    // platforms' quality retry asks for a client-first opening instead.
    if group == MeetingGroup::ClientCall {
        output = ensure_client_call_plain_language(&output, &turn.text);
    }
    if is_substantive_question(&turn) {
        output = ensure_profile_length(&output, &turn, &profile);
        output = ensure_meeting_type_footprint(&output, &turn, &profile);
        output = ensure_experience_depth(&output, &turn, &profile);
    }
    // A short answer to "and?" is not replaced: the canned follow-through
    // sentence that used to stand in for it discarded what the model said.
    // `prior_response` stays in the signature for the platforms' callers.
    let _ = prior_response;
    output
}

/// Model-independent backstop for the unknown-facts rule. When the user has chosen
/// nothing (factory role, no CV, notes, job description or company), every fact
/// about them is unknown, so a reply to "what's your name / age / school…" that
/// is not a «your …» cue — or that carries a number — is an invented answer. The
/// prompt rule is followed by the primary model but not reliably by the fallback
/// one, and a wrong name read aloud is worse than a blank the user fills in.
fn personal_detail_reply(output: &str, turn: &ConversationTurn, profile: &UserProfile) -> Option<String> {
    unknown_self_fallback(output, turn, profile)
}

fn unknown_self_fallback(output: &str, turn: &ConversationTurn, profile: &UserProfile) -> Option<String> {
    let factory = UserProfile::default();
    let nothing_known = [profile.role == factory.role, profile.industry == factory.industry,
        profile.experience_level == factory.experience_level, profile.resume_text.trim().is_empty(),
        profile.extra_context.trim().is_empty(), profile.job_description.trim().is_empty(),
        profile.company_name.trim().is_empty()].into_iter().all(|absent| absent);
    if !nothing_known || !matches!(turn.utterance_intent, UtteranceIntent::Question | UtteranceIntent::Unknown) {
        return None;
    }
    // A question that only asks about free time, mood or plans is answered by the
    // prompt's rule for low-stakes topics; there is no checkable fact to protect.
    let asked = crate::adaptive_response_policy::self_question(&turn.text, true);
    asked.checkable.then(|| reduce_self_reply(output, asked.low_stakes))
}

/// The sentence ends the backstop splits on. They include the danda "।" and
/// CJK/Arabic marks, and a cut keeps the answer's own full stop: a Bangla reply
/// ends "«আপনার নাম»।".
fn is_self_reply_sentence_end(c: char) -> bool {
    matches!(c, '.' | '!' | '?' | '\n' | '。' | '！' | '？' | '।' | '؟' | '۔')
}

/// The cue sentences of a reply, each cut right after its last «cue»: "I'm «your
/// name», and I don't need a visa. I have been…" becomes "I'm «your name»."
/// Whatever follows a cue is a claim about the user the prompt could not have
/// supported. No cue, or a digit in a cue sentence (an invented age or year),
/// leaves only the blank to fill in.
fn cue_only_reply(output: &str) -> String {
    reduce_self_reply(output, false)
}

/// Reduce a reply to a question that asks for a checkable fact about an unknown
/// user. Cue sentences stay. With `keep_generic` (the question also asked about a
/// low-stakes topic) a sentence with no cue stays too, if it is generic: nothing
/// in it can be checked. Everything else is a claim the user never gave.
fn reduce_self_reply(output: &str, keep_generic: bool) -> String {
    const BLANK: &str = "«your answer»";
    let mut kept: Vec<String> = Vec::new();
    let mut has_cue = false;
    for sentence in output.split_inclusive(is_self_reply_sentence_end) {
        let sentence = sentence.trim();
        if sentence.is_empty() {
            continue;
        }
        if let Some(end) = sentence.rfind('»') {
            if sentence.chars().any(|c| c.is_ascii_digit()) {
                return BLANK.to_string();
            }
            let stop = match sentence.chars().last() {
                Some(c) if matches!(c, '।' | '。' | '۔') => c,
                _ => '.',
            };
            has_cue = true;
            kept.push(format!("{}{}", sentence[..end + '»'.len_utf8()].trim(), stop));
        } else if keep_generic && is_generic_low_stakes_sentence(sentence) {
            kept.push(sentence.to_string());
        }
    }
    // The checkable fact was asked for and never cued: whatever else the reply
    // says, it did not answer with a blank.
    if has_cue { kept.join(" ") } else { BLANK.to_string() }
}

/// Words that make a sentence about the user's checkable history, however it is
/// phrased.
const CHECKABLE_WORDS: &[&str] = &[
    "work at", "work for", "worked", "employer", "company", "university", "college",
    "school", "degree", "studied", "graduated", "live in", "lived", "born", "years",
    "certif", "salary", "visa", "my job", "my role", "my team",
];

/// A sentence the user could say about an unknown self without claiming anything
/// specific: no digits, no proper noun beyond "I", no checkable-history wording.
fn is_generic_low_stakes_sentence(sentence: &str) -> bool {
    if sentence.chars().any(|c| c.is_ascii_digit()) {
        return false;
    }
    let lowered = sentence.to_lowercase();
    if CHECKABLE_WORDS.iter().any(|word| lowered.contains(word)) {
        return false;
    }
    let is_i_form = |w: &str| w == "I" || w.starts_with("I'") || w.starts_with("I\u{2019}");
    !sentence.split_whitespace().skip(1).any(|word| {
        let word = word.trim_matches(|c: char| !c.is_alphanumeric() && c != '\'' && c != '\u{2019}');
        word.chars().next().is_some_and(char::is_uppercase) && !is_i_form(word)
    })
}

/// A real question (not small talk) — the only turns that get depth,
/// length, and footprint enforcement.
fn is_substantive_question(turn: &ConversationTurn) -> bool {
    turn.utterance_intent == UtteranceIntent::Question
        && turn.question_category != QuestionCategory::SmallTalk
}

/// Fit text into the policy's word window, then apply the post-policy footprint.
#[uniffi::export]
pub fn fit_response_to_policy(
    text: String,
    // Kept for FFI stability and because the padding that used it may return in
    // a form that can actually use the question — see the "Length floors" note.
    _turn: ConversationTurn,
    profile: UserProfile,
    policy: AdaptiveResponsePolicy,
) -> String {
    // The code and its requested explanation already have their own token budget.
    // A spoken sentence boundary can land inside an identifier or a code fence.
    if policy.requires_code {
        return text.trim().to_string();
    }
    crate::answer_diagram::with_prose(&text, |prose| fit_prose_to_policy(prose, profile, policy))
}

fn fit_prose_to_policy(text: String, profile: UserProfile, policy: AdaptiveResponsePolicy) -> String {
    let trimmed = text.trim().to_string();
    let words = word_count(&trimmed);
    let max_words = policy.max_words as usize;
    let min_words = policy.min_words as usize;

    // Over-length answers are trimmed to a sentence boundary, which is safe.
    // Under-length answers are returned untouched: the floor used to be met by
    // appending canned text the user could not say out loud.
    let fitted = if words > max_words {
        compact_to_target(&trimmed, max_words.max(min_words), min_words)
    } else {
        trimmed
    };

    ensure_post_policy_footprint(&fitted, &profile)
}

/// Truncate to the last complete sentence (returns whole text when it already
/// ends on a terminator or contains none).
#[uniffi::export]
pub fn truncate_to_last_complete_sentence(text: String) -> String {
    crate::answer_diagram::with_prose(&text, truncate_prose_to_last_complete_sentence)
}

fn truncate_prose_to_last_complete_sentence(text: String) -> String {
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return String::new();
    }

    // Non-ASCII terminators (。！？।؟۔) count too, or an answer in those
    // languages could never be recognised as ending on a complete sentence.
    // The cut is a sentence end outside every mark (a closing » belongs to the
    // sentence before it), so it never lands inside a mark or leaves an unclosed «.
    match crate::assumed_parts::safe_sentence_ends(trimmed).last() {
        Some(&end) => {
            let subset = trimmed[..end].trim();
            if subset.is_empty() { trimmed.to_string() } else { subset.to_string() }
        }
        None => crate::assumed_parts::flatten_marks(trimmed),
    }
}

static INVALID_OUTPUT_PATTERNS: Lazy<Vec<Regex>> = Lazy::new(|| {
    [
        r"(?i)^\s*error:",
        r"(?i)^\s*\[[A-Z0-9_ -]*(ERROR|FAILED|FAILURE|TIMEOUT|RATE_LIMIT)[A-Z0-9_ -]*\]\s*:",
        r"(?i)^\s*:?\s*No response from .*API",
        r"(?i)^\s*:?\s*Request failed:",
        r"(?i)^\s*:?\s*API Error:",
        r"(?i)^\s*:?\s*Gemini API Error:",
    ]
    .iter()
    .map(|p| Regex::new(p).expect("static invalid-output regex"))
    .collect()
});

/// True when the generated output is an error/refusal artifact, not an answer.
#[uniffi::export]
pub fn is_invalid_generated_output(text: String) -> bool {
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return true;
    }
    INVALID_OUTPUT_PATTERNS.iter().any(|re| re.is_match(trimmed))
}

const AMBIGUOUS_FOLLOW_UP_PHRASES: [&str; 7] = [
    "other thing",
    "what about the other",
    "elaborate",
    "what specifically",
    "what metrics",
    "measure success",
    "do differently",
];

const EXACT_AMBIGUOUS_FOLLOW_UPS: [&str; 3] = ["and?", "so?", "what about that?"];

/// True for vague follow-ups that need grounding in the prior response.
#[uniffi::export]
pub fn is_ambiguous_follow_up_question(text: String) -> bool {
    let lowered = text.trim().to_lowercase();
    AMBIGUOUS_FOLLOW_UP_PHRASES.iter().any(|p| lowered.contains(p))
        || EXACT_AMBIGUOUS_FOLLOW_UPS.contains(&lowered.as_str())
}

/// True for interview-closing questions ("questions for us?", …).
#[uniffi::export]
pub fn is_closing_question(text: String) -> bool {
    let lowered = text.trim().to_lowercase();
    lowered.contains("questions for us")
        || lowered.contains("anything else")
        || lowered.contains("haven't covered")
        || lowered.contains("have not covered")
}


/// Exported wrappers for platform call sites that apply individual steps.
#[uniffi::export]
pub fn ensure_interview_minimum_depth_text(text: String, question: String, min_words: u32) -> String {
    ensure_interview_minimum_depth(&text, &question, min_words as usize)
}

#[uniffi::export]
pub fn ensure_client_call_plain_language_text(text: String, question: String) -> String {
    ensure_client_call_plain_language(&text, &question)
}

// ─────────────────────────────────────────────
// MARK: - Depth / length adjustments
// ─────────────────────────────────────────────

// Retained as an ABI-compatible identity helper for platform callers. Model
// retries provide missing depth; deterministic processing cannot invent it.
fn ensure_interview_minimum_depth(text: &str, _question: &str, _min_words: usize) -> String {
    text.trim().to_string()
}

fn ensure_profile_length(text: &str, turn: &ConversationTurn, profile: &UserProfile) -> String {
    let trimmed = text.trim().to_string();
    if is_closing_question(turn.text.clone()) {
        return trimmed;
    }
    let words = word_count(&trimmed);

    match profile.length {
        ResponseLength::Concise => {
            if words > 115 {
                compact_to_target(&trimmed, 105, 55)
            } else {
                trimmed
            }
        }
        ResponseLength::Detailed => {
            if words < 100 {
                trimmed.clone()
            } else {
                trimmed
            }
        }
        ResponseLength::Comprehensive => {
            if words < 230 {
                trimmed.clone()
            } else {
                trimmed
            }
        }
    }
}

fn ensure_meeting_type_footprint(
    text: &str,
    turn: &ConversationTurn,
    profile: &UserProfile,
) -> String {
    let trimmed = text.trim().to_string();
    if is_closing_question(turn.text.clone()) {
        return trimmed;
    }

    match meeting_group(profile.meeting_type) {
        MeetingGroup::Meeting => {
            if word_count(&trimmed) > 90 {
                compact_to_target(&trimmed, 82, 55)
            } else {
                trimmed
            }
        }
        MeetingGroup::Casual => {
            if word_count(&trimmed) > 80 {
                compact_to_target(&trimmed, 72, 55)
            } else {
                trimmed
            }
        }
        MeetingGroup::Presentation => {
            if word_count(&trimmed) < 100 {
                trimmed.clone()
            } else {
                trimmed
            }
        }
        MeetingGroup::Brainstorming => trimmed,
        MeetingGroup::Interview | MeetingGroup::ClientCall | MeetingGroup::Unknown => trimmed,
    }
}

fn ensure_experience_depth(text: &str, turn: &ConversationTurn, profile: &UserProfile) -> String {
    if meeting_group(profile.meeting_type) != MeetingGroup::Interview {
        return text.to_string();
    }
    if is_closing_question(turn.text.clone()) {
        return text.to_string();
    }
    let trimmed = text.trim().to_string();

    match profile.experience_level.as_str() {
        "Junior" => {
            if word_count(&trimmed) > 105 {
                compact_to_target(&trimmed, 92, 55)
            } else {
                trimmed
            }
        }
        "Mid-Level" => {
            if word_count(&trimmed) < 105 {
                trimmed.clone()
            } else {
                trimmed
            }
        }
        "Senior" => {
            if word_count(&trimmed) < 155 {
                trimmed.clone()
            } else {
                trimmed
            }
        }
        _ => trimmed,
    }
}

/// The same compaction for text that holds marks: whole sentences (a stop inside a
/// mark belongs to the mark), original punctuation kept, never a cut inside a mark.
fn compact_marked_to_target(text: &str, max_words: usize, minimum_words: usize) -> String {
    let mut selected_end = 0usize;
    for end in crate::assumed_parts::safe_sentence_ends(text) {
        if word_count(text[..end].trim()) > max_words && selected_end > 0 {
            break;
        }
        selected_end = end;
    }
    let compacted = text[..selected_end].trim();
    if selected_end == 0 || word_count(compacted) < minimum_words { text.to_string() } else { compacted.to_string() }
}

fn compact_to_target(text: &str, max_words: usize, minimum_words: usize) -> String {
    if text.contains('«') {
        return compact_marked_to_target(text, max_words, minimum_words);
    }
    let sentences: Vec<&str> = text
        .split(['.', '!', '?'])
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .collect();

    let mut selected: Vec<&str> = Vec::new();
    for sentence in sentences {
        let candidate = format!("{}.", {
            let mut joined = selected.clone();
            joined.push(sentence);
            joined.join(". ")
        });
        if word_count(&candidate) > max_words && !selected.is_empty() {
            break;
        }
        selected.push(sentence);
    }

    let compacted = if selected.is_empty() {
        text.to_string()
    } else {
        format!("{}.", selected.join(". "))
    };

    if word_count(&compacted) >= minimum_words {
        compacted
    } else {
        text.to_string()
    }
}



fn ensure_post_policy_footprint(text: &str, _profile: &UserProfile) -> String {
    text.trim().to_string()
}

// ─────────────────────────────────────────────
// MARK: - Client-call adjustments
// ─────────────────────────────────────────────

/// Jargon → plain-language replacements, skipped when the prompt itself uses
/// the term. Order matters (multi-word patterns first) — Swift parity.
const PLAIN_LANGUAGE_RULES: [(&str, &str, &str); 20] = [
    (r"(?i)\blow[- ]latency\b", "fast", "latency"),
    (r"(?i)\bhigh[- ]throughput\b", "high-capacity", "throughput"),
    (r"(?i)\bmicroservices architecture\b", "a set of smaller services", "microservices"),
    (r"(?i)\bdistributed tracing\b", "request tracking", "distributed tracing"),
    (r"(?i)\bevent[- ]driven\b", "event-based", "event-driven"),
    (r"(?i)\bmicroservices\b", "smaller services", "microservices"),
    (r"(?i)\bkafka\b", "the message system", "kafka"),
    (r"(?i)\bkubernetes\b", "the hosting setup", "kubernetes"),
    (r"(?i)\bredis\b", "the fast cache", "redis"),
    (r"(?i)\bcassandra\b", "the data store", "cassandra"),
    (r"(?i)\bgraphql\b", "the query layer", "graphql"),
    (r"(?i)\blatency\b", "response time", "latency"),
    (r"(?i)\bthroughput\b", "traffic capacity", "throughput"),
    (r"(?i)\bsharding\b", "data splitting", "sharding"),
    (r"(?i)\bcqrs\b", "separate read and write paths", "cqrs"),
    (r"(?i)\bsaga\b", "multi-step recovery plan", "saga"),
    (r"(?i)\bgrpc\b", "service-to-service calls", "grpc"),
    (r"(?i)\bterraform\b", "the infrastructure setup", "terraform"),
    (r"(?i)\bhelm\b", "deployment packaging", "helm"),
    (r"(?i)\bistio\b", "service traffic controls", "istio"),
];

static PLAIN_LANGUAGE_REGEXES: Lazy<Vec<(Regex, &'static str, &'static str)>> = Lazy::new(|| {
    PLAIN_LANGUAGE_RULES
        .iter()
        .map(|(pattern, replacement, allowed)| {
            (Regex::new(pattern).expect("static plain-language regex"), *replacement, *allowed)
        })
        .collect()
});

fn ensure_client_call_plain_language(text: &str, question: &str) -> String {
    let mut output = text.trim().to_string();
    if output.is_empty() {
        return output;
    }

    let prompt = question.to_lowercase();
    for (regex, replacement, allowed_term) in PLAIN_LANGUAGE_REGEXES.iter() {
        if prompt.contains(allowed_term) {
            continue;
        }
        output = regex.replace_all(&output, *replacement).to_string();
    }
    output
}

fn word_count(text: &str) -> usize {
    text.split_whitespace().count()
}

// ─────────────────────────────────────────────
// MARK: - Length floors (padding removed)
// ─────────────────────────────────────────────
//
// `LengthSupportMode` used to append canned sentences whenever a generated
// answer came in under a word floor. It is gone, and the floors are no longer
// enforced by concatenation, because what it appended was not an answer:
//
//     "I would also explain the trade-off I chose, the risk I was managing, and
//      the signal I used to know the work was successful. In a Product Manager
//      context, that keeps the answer practical instead of sounding abstract."
//
// These are words the user is meant to *say out loud* in a live meeting. The
// first sentence is meta-commentary about answering rather than an answer; the
// second is coaching addressed to the user, rendered as if it were part of their
// reply. Neither is speakable. A concise answer padded with unspeakable text is
// strictly worse than a concise answer.
//
// An earlier pass fixed only the visible half of this: the padding interpolated
// a keyword-soup "topic phrase" and produced "For debug really difficult
// production issue, I would also explain…". Repairing that grammar left the real
// defect untouched.
//
// If short answers are a genuine problem, the lever is the prompt — ask the model
// for more depth, since it has the actual context. Post-hoc concatenation cannot
// know what the answer was about.

// ─────────────────────────────────────────────
// MARK: - Tests
// ─────────────────────────────────────────────

#[cfg(test)]
mod tests {
    use super::*;
    use crate::adaptive_response_policy::resolve_adaptive_policy;
    use crate::models::{MeetingType, SpeakerLabel};

    fn turn(text: &str, category: QuestionCategory) -> ConversationTurn {
        let mut t = ConversationTurn::new(SpeakerLabel::Interviewer, text.to_string(), 1.0);
        t.utterance_intent = UtteranceIntent::Question;
        t.question_category = category;
        t
    }

    /// A short answer must come back exactly as written.
    ///
    /// Regression for the length-support padding, which appended unspeakable
    /// meta-commentary ("I would also explain the trade-off I chose…", "In a
    /// Product Manager context, that keeps the answer practical…") to any answer
    /// under the word floor.
    #[test]
    fn short_answers_are_not_padded() {
        let t = turn(
            "Tell me about a time you had to debug a really difficult production issue.",
            QuestionCategory::Behavioral,
        );
        let mut profile = UserProfile::default();
        profile.role = "Product Manager".to_string();
        profile.length = ResponseLength::Detailed;

        let short = "We had a memory leak in the payment service. I traced it to a cache \
holding the whole request context and scoped the entries down.";
        let policy = resolve_adaptive_policy(t.clone(), profile.clone(), "en-US".to_string());
        assert!(
            word_count(short) < policy.min_words as usize,
            "test needs an answer below the floor"
        );

        let out = fit_response_to_policy(short.to_string(), t, profile, policy);
        assert_eq!(out.trim(), short.trim(), "answer was padded");
        for banned in [
            "I would also explain",
            "keeps the answer practical",
            "That makes the answer specific enough",
        ] {
            assert!(!out.contains(banned), "padding leaked in: {out}");
        }
    }

    #[test]
    fn invalid_output_detection() {
        assert!(is_invalid_generated_output("".to_string()));
        assert!(is_invalid_generated_output("Error: connection reset".to_string()));
        assert!(is_invalid_generated_output("[RATE_LIMIT]: try again later".to_string()));
        assert!(is_invalid_generated_output("Gemini API Error: 500".to_string()));
        assert!(!is_invalid_generated_output("A normal answer about errors in code.".to_string()));
    }

    #[test]
    fn invalid_output_is_withheld() {
        let output = finalize_response_text(
            "Error: upstream timeout".to_string(),
            turn("Tell me about your caching strategy for the platform", QuestionCategory::Technical),
            UserProfile::default(),
            None,
        );
        assert!(output.is_empty());
    }

    #[test]
    fn truncates_to_last_sentence() {
        assert_eq!(
            truncate_to_last_complete_sentence("First point. Second trailing fragm".to_string()),
            "First point."
        );
        assert_eq!(
            truncate_to_last_complete_sentence("No terminator here".to_string()),
            "No terminator here"
        );
    }

    #[test]
    fn ambiguous_follow_ups_detected() {
        assert!(is_ambiguous_follow_up_question("Could you elaborate?".to_string()));
        assert!(is_ambiguous_follow_up_question("and?".to_string()));
        assert!(!is_ambiguous_follow_up_question("How do you deploy code?".to_string()));
    }

    #[test]
    fn thin_interview_follow_up_is_not_replaced_with_canned_prose() {
        // The model's thin reply remains visible to the shared validator,
        // which can request a repair instead of presenting invented prose.
        let output = finalize_response_text(
            "Sure.".to_string(),
            turn("Can you elaborate on that?", QuestionCategory::SmallTalk),
            UserProfile::default(),
            Some("The rollout plan cut deployment time in half. It also reduced errors.".to_string()),
        );
        assert_eq!(output, "Sure.");
    }

    const LIVE_RESUME: &str = "Marketing analyst, 4 years at Brightleaf Foods (fictional). Built the weekly sales dashboard in Excel and SQL used by the regional managers. Ran the email campaign analysis for the spring product launch. Works with a team of three analysts. BSc in Statistics.";

    #[test]
    fn live_interview_reply_addressing_the_user_is_rebuilt_as_speech() {
        let profile = UserProfile { meeting_type: MeetingType::Interview, resume_text: LIVE_RESUME.to_string(), ..UserProfile::default() };
        let output = finalize_response_text(
            "I've worked at Brightleaf Foods for four years. «Your previous employer before Brightleaf Foods was …».".to_string(),
            turn("How many years have you worked at Brightleaf, and where did you work before that?", QuestionCategory::Behavioral),
            profile,
            None,
        );
        assert_eq!(output, "I've worked at Brightleaf Foods for four years. Before that, I worked at «your previous employer».");
    }

    #[test]
    fn live_client_reply_with_told_talk_and_a_cue_as_subject_keeps_the_real_experience() {
        let profile = UserProfile { meeting_type: MeetingType::SalesCall, resume_text: LIVE_RESUME.to_string(), ..UserProfile::default() };
        let output = finalize_response_text(
            "I haven't been told whether I've worked with another client on the same kind of problem. I have analyzed campaign performance for a spring product launch and built sales reporting for regional managers. «Your specific challenge» would help me say whether that experience is relevant.".to_string(),
            turn("Have you run into a problem like ours with another client before?", QuestionCategory::Behavioral),
            profile,
            None,
        );
        assert!(output.contains("I have analyzed campaign performance for a spring product launch and built sales reporting for regional managers."), "{output}");
        assert!(!output.contains("been told") && !output.contains("Your specific challenge") && !output.contains('«'), "{output}");
    }

    #[test]
    fn client_call_keeps_the_answer_and_plain_languages_jargon() {
        let profile = UserProfile {
            meeting_type: MeetingType::SalesCall,
            ..UserProfile::default()
        };
        let output = finalize_response_text(
            "In my experience, this is the right call. We would run kubernetes with low-latency microservices, and it scales well while staying cheap to run over the long term because the team can operate it with simple tooling and clear runbooks that reduce operational risk substantially over time for the business and its customers overall each quarter.".to_string(),
            turn("How would you host our workloads?", QuestionCategory::Technical),
            profile,
            None,
        );
        assert!(output.starts_with("In my experience, this is the right call."));
        assert!(!output.contains("Absolutely"));
        assert!(!output.contains("kubernetes"));
        assert!(!output.to_lowercase().contains("low-latency"));
        assert!(output.contains("the hosting setup"));
    }

    #[test]
    fn a_self_first_answer_on_a_client_call_is_never_replaced() {
        // qa-eval rc-06 / pc-13: the first sentence was the answer itself.
        for meeting_type in [MeetingType::SalesCall, MeetingType::CustomerSupport] {
            let profile = UserProfile { meeting_type, ..UserProfile::default() };
            for answer in [
                "I'm opening at $58,000 for the deal.",
                "I can offer account credit instead, since the purchase is past our 30-day window.",
            ] {
                let output = finalize_response_text(
                    answer.to_string(),
                    turn("Give me the number.", QuestionCategory::Situational),
                    profile.clone(),
                    None,
                );
                assert_eq!(output, answer);
            }
        }
    }

    #[test]
    fn a_short_answer_to_a_vague_follow_up_is_kept() {
        // qa-eval eh-02: "And?" got a canned follow-through sentence instead.
        let profile = UserProfile {
            meeting_type: MeetingType::BusinessMeeting,
            ..UserProfile::default()
        };
        let output = finalize_response_text(
            "Add a circuit breaker in front of the webhook client.".to_string(),
            turn("And?", QuestionCategory::Situational),
            profile,
            Some("The pool ran dry during the outage.".to_string()),
        );
        assert_eq!(output, "Add a circuit breaker in front of the webhook client.");
    }

    #[test]
    fn client_call_keeps_jargon_the_client_used() {
        let profile = UserProfile {
            meeting_type: MeetingType::SalesCall,
            ..UserProfile::default()
        };
        let output = finalize_response_text(
            "The kubernetes cluster handles the scaling automatically for the services you asked about, and it keeps the operational cost predictable for the team while making rollouts and rollbacks safe and observable in day-to-day operations across all environments and regions the business currently supports without extra staffing needs.".to_string(),
            turn("Can you explain how kubernetes would help us?", QuestionCategory::Technical),
            profile,
            None,
        );
        assert!(output.contains("kubernetes"));
    }

    /// Missing interview depth must be repaired by the model, never by adding
    /// a generic sentence during deterministic text processing.
    #[test]
    fn interview_answer_is_preserved_without_invented_depth() {
        let input = "I would use a cache.";
        let output = finalize_response_text(
            input.to_string(),
            turn("How would you speed up the dashboard queries for analysts?", QuestionCategory::Technical),
            UserProfile::default(),
            None,
        );

        assert_eq!(output, input);
        for banned in [
            "I would also explain",
            "keeps the answer practical",
            "That makes the answer specific enough",
            "for an interviewer or meeting participant to evaluate",
        ] {
            assert!(
                !output.contains(banned),
                "unspeakable padding leaked in: {output}"
            );
        }
    }

    #[test]
    fn concise_interview_answer_is_not_padded_to_a_fixed_word_floor() {
        let input = "I would cache frequently requested results and invalidate them when the underlying data changes. That reduces repeated database work while keeping the dashboard current.";
        let mut profile = UserProfile::default();
        profile.length = ResponseLength::Concise;
        let output = finalize_response_text(input.to_string(),
            turn("How would you speed up dashboard queries?", QuestionCategory::Technical),
            profile, None);
        assert_eq!(output, input);
    }

    #[test]
    fn fit_to_policy_compacts_overlong_text() {
        let policy = resolve_adaptive_policy(
            turn("thanks", QuestionCategory::SmallTalk),
            UserProfile::default(),
            "en".to_string(),
        );
        let long_text = vec!["This is a sentence with exactly eight words total."; 30].join(" ");
        let fitted = fit_response_to_policy(
            long_text.clone(),
            turn("thanks", QuestionCategory::SmallTalk),
            UserProfile::default(),
            policy,
        );
        assert!(word_count(&fitted) < word_count(&long_text));
    }

    #[test]
    fn fit_to_policy_preserves_an_implementation_and_its_complexity() {
        let profile = UserProfile { length: ResponseLength::Concise, ..UserProfile::default() };
        let request = turn("Write a Python class for caching.", QuestionCategory::Technical);
        let policy = resolve_adaptive_policy(request.clone(), profile.clone(), "en".into());
        let fields = (0..40)
            .map(|i| format!("        self.cache[{i}] = {i}\n"))
            .collect::<String>();
        let answer = format!("```python\nclass Cache:\n    def __init__(self):\n        self.cache = {{}}\n{fields}```\n\nInitialization takes linear time.");

        assert_eq!(fit_response_to_policy(answer.clone(), request, profile, policy), answer);
    }

    #[test]
    fn brainstorming_policy_preserves_supplied_content() {
        let profile = UserProfile {
            meeting_type: MeetingType::Brainstorming,
            ..UserProfile::default()
        };
        let policy = resolve_adaptive_policy(
            turn("What direction should we explore for onboarding improvements this quarter", QuestionCategory::Unknown),
            profile.clone(),
            "en".to_string(),
        );
        let fitted = fit_response_to_policy(
            "We could try progressive profiling, shorter forms, or contextual tips during first use, and each option trades acquisition speed against data quality in a different way for the team to weigh together carefully now.".to_string(),
            turn("What direction should we explore for onboarding improvements this quarter", QuestionCategory::Unknown),
            profile,
            policy,
        );
        assert!(!fitted.contains("Which option should we test first?"));
    }
}

#[cfg(test)]
mod unknown_self_guard_tests {
    use super::*;
    use crate::models::SpeakerLabel;

    fn question(text: &str) -> ConversationTurn {
        let mut t = ConversationTurn::new(SpeakerLabel::Interviewer, text.to_string(), 0.95);
        t.utterance_intent = UtteranceIntent::Question;
        t
    }

    fn finalize(answer: &str, q: &str, profile: UserProfile) -> String {
        finalize_response_text(answer.to_string(), question(q), profile, None)
    }

    /// A story or motivation question is not a closed fact lookup, so the backstop
    /// leaves a question-shaped, several-sentence cue answer exactly as written.
    #[test]
    fn a_question_shaped_cue_answer_to_an_open_question_is_left_whole() {
        let p = UserProfile::default();
        let story = "The project I'm proudest of is «your project». My part in it was «your part in it». What made it hard was «your hardest problem», and in the end «your result».";
        assert_eq!(finalize(story, "Tell me about the project you're proud of.", p.clone()), story);
        let why = "What draws me to this role is «your reason». I would bring that to the team.";
        assert_eq!(finalize(why, "Why do you want this role?", p), why);
    }

    #[test]
    fn an_invented_name_or_age_becomes_a_blank_to_fill_in() {
        let p = UserProfile::default();
        assert_eq!(finalize("I'm Alex, nice to meet you.", "what's your name", p.clone()), "«your answer»");
        assert_eq!(finalize("I'm 34 years old.", "how old are you", p.clone()), "«your answer»");
        assert_eq!(finalize("I'm «your age», about 34.", "how old are you", p), "«your answer»");
    }

    #[test]
    fn a_cue_reply_keeps_only_the_cue_sentence() {
        let p = UserProfile::default();
        assert_eq!(
            finalize("I'm «your name», and I don't need a visa. Happy to start.", "what's your name", p.clone()),
            "I'm «your name»."
        );
        assert_eq!(finalize("I studied at «your university».", "which university did you attend", p), "I studied at «your university».");
        assert_eq!(
            cue_only_reply("আমার নাম «আপনার নাম»। আমি ঢাকায় থাকি।"),
            "আমার নাম «আপনার নাম»।"
        );
    }

    #[test]
    fn real_profile_data_is_never_overridden() {
        let with_notes = UserProfile {
            extra_context: "My name is Rafi Chowdhury.".to_string(),
            ..UserProfile::default()
        };
        assert_eq!(finalize("I'm Rafi Chowdhury.", "what's your name", with_notes), "I'm Rafi Chowdhury.");
        let chosen_role = UserProfile {
            role: "Product Manager".to_string(),
            ..UserProfile::default()
        };
        assert_eq!(finalize("I'm a product manager.", "what do you do for a living", chosen_role), "I'm a product manager.");
    }

    #[test]
    fn a_stance_question_is_not_a_fact_lookup() {
        // qa-eval sa-02: "your position on X" read as a job title wiped a
        // correct answer the user had given earlier in the meeting.
        let p = UserProfile::default();
        let answer = "I'd keep a read-only offline cache in v1.";
        assert_eq!(
            finalize(answer, "just so i have it straight — what's your position on offline mode?", p.clone()),
            answer
        );
        assert_eq!(finalize("I'm a staff engineer.", "what's your position at the company", p), "«your answer»");
    }

    #[test]
    fn a_generic_free_time_sentence_survives_next_to_a_name_cue() {
        let p = UserProfile::default();
        let reply = "I'm «your name». In my free time I mostly unwind and keep it simple.";
        assert_eq!(finalize(reply, "What's your name and what do you do in your spare time?", p.clone()), reply);
        // The name is still a blank, and the cue sentence is still cut at its cue.
        assert_eq!(
            finalize(
                "I'm «your name», and I don't need a visa. I mostly unwind and keep it simple.",
                "What's your name and what do you do in your spare time?",
                p,
            ),
            "I'm «your name». I mostly unwind and keep it simple."
        );
    }

    #[test]
    fn an_invented_name_is_still_reduced_when_the_question_also_asks_about_free_time() {
        let p = UserProfile::default();
        let q = "What's your name and what do you do in your spare time?";
        assert_eq!(finalize("I'm Alex. In my free time I mostly unwind.", q, p.clone()), "«your answer»");
        // A specific invented claim next to the cue does not ride along.
        assert_eq!(
            finalize("I'm «your name». I run marathons with the Boston Athletic Club.", q, p.clone()),
            "I'm «your name»."
        );
        assert_eq!(finalize("I'm «your name». I trained for 3 marathons.", q, p.clone()), "I'm «your name».");
        assert_eq!(finalize("I'm «your name». I studied at a university downtown.", q, p), "I'm «your name».");
    }

    #[test]
    fn a_pure_free_time_question_is_not_a_fact_lookup() {
        let p = UserProfile::default();
        for q in [
            "What do you do in your free time?",
            "What do you do for fun?",
            "Do you have any hobbies?",
            "What do you like to do outside of work?",
        ] {
            assert_eq!(finalize("I mostly unwind and keep it simple.", q, p.clone()), "I mostly unwind and keep it simple.", "{q}");
        }
        // The same words still ask for a job when no free-time phrase is there.
        assert_eq!(finalize("I'm a staff engineer.", "What do you do for a living?", p), "«your answer»");
    }

    #[test]
    fn generic_sentences_do_not_survive_a_question_with_nothing_low_stakes_in_it() {
        let p = UserProfile::default();
        assert_eq!(
            finalize("I'm «your name». Nice to meet you, I mostly unwind.", "what's your name", p),
            "I'm «your name»."
        );
    }

    #[test]
    fn ordinary_questions_are_untouched() {
        let p = UserProfile::default();
        let answer = "An index is a lookup structure that speeds up reads but slows writes.";
        assert_eq!(finalize(answer, "what is a database index", p), answer);
    }
}
