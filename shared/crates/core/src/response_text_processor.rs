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
    let raw_invalid = is_invalid_generated_output(generated_text.clone());
    let mut output = sanitize_response_output(generated_text.clone()).trim().to_string();

    if raw_invalid || is_invalid_generated_output(output.clone()) {
        // A transport/provider error is not an answer. Returning an empty value lets
        // each UI surface display an explicit retry state instead of invented prose.
        return String::new();
    }

    let group = meeting_group(profile.meeting_type);
    if group == MeetingGroup::ClientCall {
        output = ensure_client_call_client_first(&output);
        output = ensure_client_call_plain_language(&output, &turn.text);
    }
    if is_substantive_question(&turn) {
        if group == MeetingGroup::Interview {
            output = ensure_interview_minimum_depth(&output, &turn.text, 55);
        }
        output = ensure_profile_length(&output, &turn, &profile);
        output = ensure_meeting_type_footprint(&output, &turn, &profile);
        output = ensure_experience_depth(&output, &turn, &profile);
    }
    if is_ambiguous_follow_up_question(turn.text.clone()) {
        output = ensure_ambiguous_follow_up_grounded(&output, prior_response.as_deref());
    }
    output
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
    turn: ConversationTurn,
    profile: UserProfile,
    policy: AdaptiveResponsePolicy,
) -> String {
    let trimmed = text.trim().to_string();
    let words = word_count(&trimmed);
    let max_words = policy.max_words as usize;
    let min_words = policy.min_words as usize;

    let fitted = if words > max_words {
        compact_to_target(&trimmed, max_words.max(min_words), min_words)
    } else if words < min_words {
        let mode = length_support_mode(&profile);
        append_length_support(&trimmed, min_words, mode.sentences(&turn, &profile))
    } else {
        trimmed
    };

    ensure_post_policy_footprint(&fitted, &profile)
}

/// Truncate to the last complete sentence (returns whole text when it already
/// ends on a terminator or contains none).
#[uniffi::export]
pub fn truncate_to_last_complete_sentence(text: String) -> String {
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return String::new();
    }

    match trimmed.rfind(['.', '!', '?']) {
        Some(index) => {
            let subset = trimmed[..=index].trim();
            if subset.is_empty() {
                trimmed.to_string()
            } else {
                subset.to_string()
            }
        }
        None => trimmed.to_string(),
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
pub fn ensure_client_call_client_first_text(text: String) -> String {
    ensure_client_call_client_first(&text)
}

#[uniffi::export]
pub fn reframe_client_call_opening_text(text: String) -> String {
    reframe_client_call_opening(&text)
}

#[uniffi::export]
pub fn ensure_client_call_plain_language_text(text: String, question: String) -> String {
    ensure_client_call_plain_language(&text, &question)
}

#[uniffi::export]
pub fn ensure_ambiguous_follow_up_grounded_text(text: String, prior_response: Option<String>) -> String {
    ensure_ambiguous_follow_up_grounded(&text, prior_response.as_deref())
}

// ─────────────────────────────────────────────
// MARK: - Depth / length adjustments
// ─────────────────────────────────────────────

fn ensure_interview_minimum_depth(text: &str, question: &str, min_words: usize) -> String {
    let trimmed = text.trim();
    if word_count(trimmed) >= min_words {
        return trimmed.to_string();
    }

    let question_hint = if question.to_lowercase().contains("distributed") {
        "In practice, I focus on keeping distributed components observable, failure-tolerant, and easy for the team to operate."
    } else {
        "In practice, I make the trade-offs explicit early, validate with measurable outcomes, and align the team on execution details."
    };
    format!("{trimmed} {question_hint}")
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
                append_length_support(&trimmed, 100, LengthSupportMode::Detailed.sentences(turn, profile))
            } else {
                trimmed
            }
        }
        ResponseLength::Comprehensive => {
            if words < 230 {
                append_length_support(&trimmed, 230, LengthSupportMode::Comprehensive.sentences(turn, profile))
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
                append_length_support(&trimmed, 110, LengthSupportMode::Detailed.sentences(turn, profile))
            } else {
                trimmed
            }
        }
        MeetingGroup::Brainstorming => {
            if trimmed.ends_with('?') {
                trimmed
            } else {
                format!("{trimmed} Which option should we test first?")
            }
        }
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
                append_length_support(&trimmed, 105, LengthSupportMode::Detailed.sentences(turn, profile))
            } else {
                trimmed
            }
        }
        "Senior" => {
            if word_count(&trimmed) < 155 {
                append_length_support(&trimmed, 165, LengthSupportMode::Comprehensive.sentences(turn, profile))
            } else {
                trimmed
            }
        }
        _ => trimmed,
    }
}

fn compact_to_target(text: &str, max_words: usize, minimum_words: usize) -> String {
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

fn append_length_support(text: &str, minimum_words: usize, sentences: Vec<String>) -> String {
    let mut output = text.to_string();
    for sentence in sentences {
        if word_count(&output) >= minimum_words {
            break;
        }
        output.push(' ');
        output.push_str(&sentence);
    }
    output
}

fn length_support_mode(profile: &UserProfile) -> LengthSupportMode {
    if profile.length == ResponseLength::Comprehensive {
        LengthSupportMode::Comprehensive
    } else {
        LengthSupportMode::Detailed
    }
}

fn ensure_post_policy_footprint(text: &str, profile: &UserProfile) -> String {
    if meeting_group(profile.meeting_type) != MeetingGroup::Brainstorming {
        return text.to_string();
    }
    let trimmed = text.trim();
    if trimmed.ends_with('?') {
        trimmed.to_string()
    } else {
        format!("{trimmed} Which option should we test first?")
    }
}

fn ensure_ambiguous_follow_up_grounded(text: &str, prior_response: Option<&str>) -> String {
    let trimmed = text.trim().to_string();
    if word_count(&trimmed) >= 18 {
        return trimmed;
    }

    let prior_snippet = match prior_response {
        Some(prior) if !prior.trim().is_empty() => prior
            .split(['.', '!', '?'])
            .next()
            .unwrap_or(prior)
            .trim()
            .to_string(),
        _ => "the previous point".to_string(),
    };

    format!(
        "The other thing I'd add is a practical follow-through on {}: define the next step, owner, and success signal so it translates into action.",
        prior_snippet.to_lowercase()
    )
}

// ─────────────────────────────────────────────
// MARK: - Client-call adjustments
// ─────────────────────────────────────────────

fn ensure_client_call_client_first(text: &str) -> String {
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return String::new();
    }

    let first_sentence = trimmed
        .split(['.', '!', '?'])
        .next()
        .unwrap_or("")
        .trim()
        .to_lowercase()
        .replace('\u{2019}', "'");

    let starts_self_focused = first_sentence.starts_with("i ")
        || first_sentence.starts_with("i'")
        || first_sentence.starts_with("my ")
        || first_sentence.starts_with("in my experience");

    if !starts_self_focused {
        return trimmed.to_string();
    }
    reframe_client_call_opening(trimmed)
}

fn reframe_client_call_opening(text: &str) -> String {
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return String::new();
    }

    let opener = "Absolutely — the key thing for your situation is keeping the outcome practical and reliable.";
    match trimmed.find(['.', '!', '?']) {
        Some(first_stop) => {
            let remainder = trimmed[first_stop + 1..].trim();
            if remainder.is_empty() {
                opener.to_string()
            } else {
                format!("{opener} {remainder}")
            }
        }
        None => opener.to_string(),
    }
}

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
// MARK: - Length-support sentences
// ─────────────────────────────────────────────

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum LengthSupportMode {
    Detailed,
    Comprehensive,
}

impl LengthSupportMode {
    /// Sentences appended when a generated answer lands under the word floor.
    ///
    /// These used to open with `format!("For {topic}, …")`, where `topic` was
    /// the first five non-stopword tokens of the question joined with spaces —
    /// a bag of keywords, not a noun phrase. It shipped sentences like
    /// "For debug really difficult production issue, I would also explain…"
    /// straight into the answer panel.
    ///
    /// The interpolation is gone rather than repaired. Extracting a noun phrase
    /// needs to know which words are nouns; a stopword list cannot, and every
    /// near-miss is another ungrammatical sentence in front of someone who is
    /// mid-interview. "How do you handle database migration rollbacks?" yields
    /// the contiguous run "handle database migration rollbacks", which is a verb
    /// phrase and reads just as badly. These sentences carry the same meaning
    /// without naming the topic, and are correct for every possible question.
    ///
    /// Worth revisiting: the padding is filler by construction. Asking the model
    /// to extend its own answer — it has the actual context — would beat
    /// concatenating boilerplate, and dropping the floors entirely would let a
    /// good short answer simply be short.
    fn sentences(&self, _turn: &ConversationTurn, profile: &UserProfile) -> Vec<String> {
        let role = if profile.role.is_empty() {
            "this role".to_string()
        } else {
            profile.role.clone()
        };

        match self {
            LengthSupportMode::Detailed => vec![
                "I would also explain the trade-off I chose, the risk I was managing, and the signal I used to know the work was successful.".to_string(),
                format!("In a {role} context, that keeps the answer practical instead of sounding abstract."),
            ],
            LengthSupportMode::Comprehensive => vec![
                "I would start with the immediate decision, then explain the system or team constraint that made the decision important.".to_string(),
                "I would cover the alternative I rejected, because that shows judgment rather than just listing a solution.".to_string(),
                "I would also define the operating metrics, such as reliability, response time, adoption, defect rate, customer impact, cost, or delivery confidence, depending on the situation.".to_string(),
                "At a senior level, I would include how I communicated the decision, how I reduced rollout risk, and how I would revisit the outcome after real usage data came in.".to_string(),
                "That makes the answer specific enough for an interviewer or meeting participant to evaluate the reasoning, not just the final recommendation.".to_string(),
            ],
        }
    }
}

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

    /// Length-support padding must never quote the question back at the user.
    ///
    /// Regression test for the shipped sentence "For debug really difficult
    /// production issue, I would also explain…" — the keyword-soup topic phrase.
    #[test]
    fn length_support_sentences_never_interpolate_the_question() {
        let profile = UserProfile::default();
        let questions = [
            "So tell me about a time when you had to debug a really difficult production issue. \
             Walk me through how you approached it.",
            "How do you handle database migration rollbacks?",
            "What about you?",
            "",
        ];

        for text in questions {
            let t = turn(text, QuestionCategory::Behavioral);
            for mode in [LengthSupportMode::Detailed, LengthSupportMode::Comprehensive] {
                for sentence in mode.sentences(&t, &profile) {
                    let lowered = sentence.to_lowercase();
                    for word in ["debug", "rollbacks", "migration", "production"] {
                        assert!(
                            !lowered.contains(word),
                            "padding echoed the question word {word:?}: {sentence}"
                        );
                    }
                    assert!(!sentence.contains("  "), "double space in: {sentence}");
                    assert!(!sentence.contains(" ,"), "space before comma in: {sentence}");
                    assert!(sentence.ends_with('.'), "unterminated: {sentence}");
                }
            }
        }
    }

    /// The padding is identical whatever the question is, which is precisely
    /// what makes it safe — there is no input that can make it ungrammatical.
    #[test]
    fn length_support_sentences_are_question_independent() {
        let profile = UserProfile::default();
        let a = LengthSupportMode::Detailed
            .sentences(&turn("Tell me about a hard bug.", QuestionCategory::Behavioral), &profile);
        let b = LengthSupportMode::Detailed
            .sentences(&turn("Why microservices?", QuestionCategory::Technical), &profile);
        assert_eq!(a, b);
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
    fn short_ambiguous_answer_gets_grounded_in_prior() {
        // SmallTalk category skips the depth/length padding, so the answer
        // stays under the 18-word grounding threshold — mirrors Swift flow.
        let output = finalize_response_text(
            "Sure.".to_string(),
            turn("Can you elaborate on that?", QuestionCategory::SmallTalk),
            UserProfile::default(),
            Some("The rollout plan cut deployment time in half. It also reduced errors.".to_string()),
        );
        assert!(output.contains("rollout plan"));
    }

    #[test]
    fn client_call_reframes_self_focused_opening_and_jargon() {
        let profile = UserProfile {
            meeting_type: MeetingType::SalesCall,
            ..UserProfile::default()
        };
        // The self-focused first sentence is dropped by the reframe (Swift
        // parity), so the jargon lives in the second sentence.
        let output = finalize_response_text(
            "In my experience, this is the right call. We would run kubernetes with low-latency microservices, and it scales well while staying cheap to run over the long term because the team can operate it with simple tooling and clear runbooks that reduce operational risk substantially over time for the business and its customers overall each quarter.".to_string(),
            turn("How would you host our workloads?", QuestionCategory::Technical),
            profile,
            None,
        );
        assert!(output.starts_with("Absolutely"));
        assert!(!output.contains("kubernetes"));
        assert!(!output.to_lowercase().contains("low-latency"));
        assert!(output.contains("the hosting setup"));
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

    #[test]
    fn interview_short_answer_gains_depth() {
        let output = finalize_response_text(
            "I would use a cache.".to_string(),
            turn("How would you speed up the dashboard queries for analysts?", QuestionCategory::Technical),
            UserProfile::default(),
            None,
        );
        assert!(word_count(&output) >= 55);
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
    fn brainstorming_footprint_appends_question() {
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
        assert!(fitted.ends_with('?'));
    }
}
