//! One output contract for every live control (chip) on both desktop apps.
//!
//! A control's result is read aloud as the user's own words, so it is one of:
//! words to say, one question to ask, a fixed extraction record, or "keep the
//! answer you have". It is never a note about the task, the evidence or what the
//! model cannot do. The prompt gives every control a legal way to say "nothing
//! to change" ([`KEEP_SENTINEL`]); this module turns the model's text into what
//! the platform shows, and keeps the previous answer whenever the text breaks
//! the contract. A kept answer never shows an error: tapping again would only
//! give the same result.
use once_cell::sync::Lazy;
use regex::Regex;

use crate::focused_answer::FocusedAnswerResult;

/// What a control returns when it cannot improve the answer without inventing.
pub const KEEP_SENTINEL: &str = "[[KEEP]]";

/// What the platform does with a control's result.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum FocusedDelivery {
    /// Replace the answer card with this text.
    Deliver { text: String },
    /// Leave the answer on screen as it is. `reason` is one of `not_applicable`,
    /// `no_question_needed`, `unchanged`, `commentary`, `unsupported`.
    Keep { reason: String },
    /// Nothing usable came back (empty or cut off): the user may try again.
    Reject { reason: String },
}

/// The single delivery decision for a control's result, shared by both apps.
#[uniffi::export]
pub fn finalize_focused_answer(result: FocusedAnswerResult, previous_response: String) -> FocusedDelivery {
    let keep = |reason: &str| FocusedDelivery::Keep { reason: reason.into() };
    if result.text.contains(KEEP_SENTINEL) {
        return keep("not_applicable");
    }
    let text = crate::response_sanitizer::sanitize_response_output(result.text.clone()).trim().to_string();
    if result.plan.task == "clarify" && words(&text) == " no question needed " {
        return keep("no_question_needed");
    }
    if !crate::focused_answer_validation::focused_response_is_usable(text.clone()) {
        return FocusedDelivery::Reject { reason: "incomplete".into() };
    }
    if words(&text) == words(&previous_response) {
        return keep("unchanged");
    }
    if talks_about_the_prompt(&text, &result, &previous_response) {
        return keep("commentary");
    }
    if has_cue_only_sentence(&text) {
        return keep("unsupported");
    }
    let checked = FocusedAnswerResult { text: text.clone(), ..result };
    if !crate::focused_answer_validation::validate(&checked) {
        return keep("unsupported");
    }
    FocusedDelivery::Deliver { text }
}

static CUE_ONLY: Lazy<Regex> = Lazy::new(|| Regex::new(r"^[^\p{L}\p{N}«»]*«[^»\n]+»[^\p{L}\p{N}«»]*$").unwrap());

/// A cue is a slot inside a spoken sentence. A sentence (or line) that is nothing but a
/// cue cannot be said: the model put the missing fact where a whole sentence belongs.
/// Structure only, no wording: the sentence is split at line ends and sentence-final
/// punctuation that is not inside a cue.
fn has_cue_only_sentence(text: &str) -> bool {
    let mut sentences = Vec::new();
    let mut current = String::new();
    let mut inside = false;
    for c in text.chars() {
        match c {
            '«' => inside = true,
            '»' => inside = false,
            _ => {}
        }
        current.push(c);
        if !inside && matches!(c, '.' | '!' | '?' | ';' | '\n' | '。' | '।') {
            sentences.push(std::mem::take(&mut current));
        }
    }
    sentences.push(current);
    sentences.iter().any(|s| CUE_ONLY.is_match(s.trim()))
}

/// The one line both apps show beside the chips when a control kept the answer.
#[uniffi::export]
pub fn focused_keep_notice(reason: String) -> String {
    match reason.as_str() {
        "no_question_needed" => "No question needed — kept your answer",
        "unchanged" => "No change needed — kept your answer",
        _ => "Nothing to add — kept your answer",
    }
    .into()
}

/// Lower-case words separated by single spaces, padded so a phrase can be
/// matched on whole words in any script.
fn words(text: &str) -> String {
    let joined = text
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .map(str::to_lowercase)
        .collect::<Vec<_>>()
        .join(" ");
    format!(" {joined} ")
}

static TAG: Lazy<Regex> = Lazy::new(|| Regex::new(r"<([a-z]+(?:_[a-z]+)+)>").unwrap());
static HEADING: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"([A-Z][A-Z]+(?:[ &]+[A-Z][A-Z]+)+)\s*[:(]").unwrap());

/// The names the prompt gives its own parts: tags (`<previous_response>`) and
/// multi-word headings (`CONVERSATION EVIDENCE`, `PERSONAL DETAILS POLICY`).
/// Headings in the user's own voice (`YOUR BACKGROUND`) are left out: they name
/// the user's facts, which the user may well talk about.
fn prompt_part_names(prompt: &str) -> Vec<String> {
    let tags = TAG.captures_iter(prompt).map(|c| c[1].replace('_', " "));
    let headings = HEADING
        .captures_iter(prompt)
        .map(|c| c[1].to_string())
        .filter(|h| !h.starts_with("YOUR ") && !h.starts_with("MY "));
    tags.chain(headings).map(|name| words(&name)).collect()
}

/// The result uses a name that exists only inside the prompt, and the
/// conversation itself never used it: it is talking about the prompt.
fn talks_about_the_prompt(text: &str, result: &FocusedAnswerResult, previous: &str) -> bool {
    let plan = &result.plan;
    let spoken = words(text);
    let evidence = words(&format!("{}\n{}\n{}", plan.fact_context, result.question, previous));
    prompt_part_names(&format!("{}\n{}", plan.system_instruction, plan.prompt))
        .iter()
        .any(|name| spoken.contains(name.as_str()) && !evidence.contains(name.as_str()))
}

#[cfg(test)]
#[path = "output_contract_tests.rs"]
mod tests;
