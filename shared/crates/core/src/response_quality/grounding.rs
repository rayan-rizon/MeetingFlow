//! Figure grounding — did the answer quote a number nobody said?
//!
//! In a meeting assistant a confidently invented figure is the most damaging
//! thing the model can do, and it is the one failure the rest of the quality
//! validator does not look for: length, filler, placeholders, echo, substance,
//! language, coherence and truncation are all about *shape*.
//!
//! This is a regex pass over two strings. No model call, no credits, no added
//! latency worth measuring — so it can run on every response rather than only
//! in evaluation.
//!
//! Deliberately narrow. It flags figures, not claims: a number in the answer
//! that appears nowhere in the context the model was given. Values are compared
//! by magnitude, so `$180K`, `$180,000` and `180k` are one fact, and a figure
//! the model merely reformatted is not reported.

use once_cell::sync::Lazy;
use regex::Regex;
use std::collections::HashSet;

// Two traps, both of which produced silently wrong magnitudes before:
// alternation is first-match-wins, so the longer unit has to come first or `m`
// claims the "m" of "ms"; and an alphabetic unit needs a word boundary after it,
// or "$200,000 budget" parses as "$200,000 b" — two hundred trillion.
static FIGURE: Lazy<Regex> = Lazy::new(|| {
    Regex::new(
        r"(?i)[$£€₹৳]?\d[\d,]*(?:\.\d+)?(?:\s?%|\s?(?:percent|per cent|milliseconds?|million|billion|thousand|bn|ms|k|m|b|x)\b)?",
    )
    .expect("static figure regex")
});

static CODE_SPAN: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?s)```.*?```|`[^`\n]*`").expect("static code span regex"));

static HTTP_STATUS: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)\b(?:(?:http|status(?:\s+code)?|error)\s*[1-5]\d\d|[1-5]\d\d\s+(?:response|status|error|code|too many requests|not found|bad request|unauthorized|forbidden|internal server|service unavailable))\b")
        .expect("static http status regex")
});

/// Numbers that carry no factual weight in speech and would only create noise:
/// "one or two things", "the first one", "24/7", ordinals, loose counts.
const SMALL_COUNT_CEILING: f64 = 10.0;

/// Reduce a figure to a comparable magnitude key, so formatting differences do
/// not read as different facts.
fn figure_key(token: &str) -> Option<String> {
    let cleaned: String = token
        .to_lowercase()
        .chars()
        .filter(|c| !matches!(c, '$' | '£' | '€' | '₹' | '৳' | ',' | ' '))
        .collect();

    let split = cleaned
        .find(|c: char| !c.is_ascii_digit() && c != '.')
        .unwrap_or(cleaned.len());
    let (digits, suffix) = cleaned.split_at(split);
    let value: f64 = digits.parse().ok()?;

    let (scaled, unit) = match suffix {
        "k" | "thousand" => (value * 1_000.0, ""),
        "m" | "million" => (value * 1_000_000.0, ""),
        "b" | "bn" | "billion" => (value * 1_000_000_000.0, ""),
        "%" | "percent" => (value, "%"),
        "x" => (value, "x"),
        "ms" | "millisecond" | "milliseconds" => (value, "ms"),
        other => (value, other),
    };
    Some(format!("{scaled}{unit}"))
}

fn figure_keys(text: &str) -> HashSet<String> {
    FIGURE
        .find_iter(text)
        .filter_map(|m| figure_key(m.as_str().trim()))
        .collect()
}

/// Figures the response states that the given context never contained.
///
/// `context_text` should be everything the model was shown that counts as
/// something someone said — transcript, screen content, pinned moments — not
/// the instruction scaffolding around it, whose own numbers (word targets,
/// sentence counts) are directions rather than meeting facts.
#[uniffi::export]
pub fn ungrounded_figures(response_text: String, context_text: String) -> Vec<String> {
    // Protocol vocabulary is not a claim: "a 429 response", "HTTP 503", "status 404".
    // Code is not a claim either: `429 Too Many Requests`, `retries = 3`.
    let response_text = CODE_SPAN.replace_all(&response_text, " ").into_owned();
    let response_text = HTTP_STATUS.replace_all(&response_text, " ").into_owned();
    let grounded = figure_keys(&context_text);
    let mut reported: HashSet<String> = HashSet::new();
    let mut out: Vec<String> = Vec::new();

    for found in FIGURE.find_iter(&response_text) {
        let raw = found.as_str().trim();
        let Some(key) = figure_key(raw) else { continue };
        if grounded.contains(&key) || is_small_count(&key) || is_derivable(&key, &grounded) {
            continue;
        }
        if reported.insert(key) {
            out.push(raw.to_string());
        }
    }
    out
}

fn split_key(key: &str) -> (Option<f64>, &str) {
    let split = key
        .find(|c: char| !c.is_ascii_digit() && c != '.' && c != '-')
        .unwrap_or(key.len());
    let (digits, unit) = key.split_at(split);
    (digits.parse().ok(), unit)
}

fn is_small_count(key: &str) -> bool {
    match split_key(key) {
        (Some(value), "") => value <= SMALL_COUNT_CEILING,
        _ => false,
    }
}

/// Working out that $184,000 against a $200,000 budget is $16,000 under is
/// arithmetic on things people said, not invention. This check exists to catch
/// fabricated facts, so a figure that is the sum or difference of two grounded
/// ones counts as grounded.
fn is_derivable(key: &str, grounded: &HashSet<String>) -> bool {
    let (Some(target), unit) = split_key(key) else {
        return false;
    };
    let values: Vec<f64> = grounded
        .iter()
        .filter_map(|k| match split_key(k) {
            (Some(value), u) if u == unit => Some(value),
            _ => None,
        })
        .collect();

    let additive = values.iter().any(|a| {
        values
            .iter()
            .any(|b| (a - b - target).abs() < 0.001 || (a + b - target).abs() < 0.001)
    });
    additive || is_multiplicative(target, unit, grounded)
}

/// "What is 17% of 2,340?" is answered with 397.8, a figure no one said and
/// the only correct reply. Products, percent-of and ratios of grounded figures
/// are arithmetic too. Compared with a small tolerance because the model rounds.
fn is_multiplicative(target: f64, unit: &str, grounded: &HashSet<String>) -> bool {
    let all: Vec<(f64, &str)> = grounded
        .iter()
        .filter_map(|k| match split_key(k) {
            (Some(value), u) => Some((value, u)),
            _ => None,
        })
        .collect();
    let close = |x: f64| (x - target).abs() <= (target.abs() * 0.002).max(0.05);

    all.iter().any(|&(a, ua)| {
        all.iter().any(|&(b, ub)| match (ua, ub, unit) {
            // a% of b
            ("%", "", "") => close(a * b / 100.0),
            // a x b, as in "12 engineers at 8,500 each", or a / b
            ("", "", "") => close(a * b) || (b != 0.0 && close(a / b)),
            // a / b as a percentage
            ("", "", "%") => b != 0.0 && close(a / b * 100.0),
            _ => false,
        })
    })
}

/// Confidence deduction for an answer that quotes figures nobody said.
///
/// Steep on purpose: one invented number in a meeting recall answer is worse
/// than a clumsy sentence, and the existing penalties top out well below this.
#[uniffi::export]
pub fn grounding_penalty(response_text: String, context_text: String) -> f32 {
    match ungrounded_figures(response_text, context_text).len() {
        0 => 0.0,
        1 => 0.25,
        _ => 0.45,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn context() -> String {
        "Interviewer: The migration came in at $184,000 against a $200,000 budget and cut p99 \
         latency from 1.4 seconds to 310ms. Churn is down 12%."
            .to_string()
    }

    /// Live battery 2026-11-13: a Stronger-result chip said "900 milliseconds to 250
    /// milliseconds" for a résumé's "900 ms to 250 ms" and was held back as invented.
    #[test]
    fn a_spelled_out_unit_is_the_same_figure_as_its_abbreviation() {
        let resume = "Cut p99 API latency from 900 ms to 250 ms.";
        assert!(ungrounded_figures("I cut latency from 900 milliseconds to 250 milliseconds.".into(), resume.into()).is_empty());
        assert!(ungrounded_figures("It took 250 ms.".into(), "It took 250 milliseconds.".into()).is_empty());
        assert_eq!(ungrounded_figures("I cut it to 400 milliseconds.".into(), resume.into()), vec!["400 milliseconds"]);
    }

    #[test]
    fn a_unit_does_not_swallow_the_next_word() {
        // "$200,000 budget" must not parse as "$200,000 b".
        let keys = figure_keys("a $200,000 budget and 310ms of latency");
        assert!(keys.contains("200000"), "{keys:?}");
        assert!(keys.contains("310ms"), "{keys:?}");
    }

    #[test]
    fn a_grounded_answer_reports_nothing() {
        assert!(ungrounded_figures(
            "It came in at $184,000, and p99 dropped to 310ms.".to_string(),
            context()
        )
        .is_empty());
    }

    #[test]
    fn a_reformatted_figure_is_still_grounded() {
        assert!(ungrounded_figures("Around $184K, so under budget.".to_string(), context())
            .is_empty());
    }

    #[test]
    fn an_invented_figure_is_reported() {
        let found = ungrounded_figures(
            "Churn improved 37% after the migration.".to_string(),
            context(),
        );
        assert_eq!(found, vec!["37%"]);
    }

    #[test]
    fn arithmetic_on_grounded_figures_is_not_invention() {
        // $200,000 - $184,000 = $16,000: derived, not fabricated.
        assert!(ungrounded_figures(
            "It landed $16,000 under budget.".to_string(),
            context()
        )
        .is_empty());
    }

    #[test]
    fn percent_of_a_grounded_figure_is_not_invention() {
        assert!(ungrounded_figures(
            "17% of 2,340 is 397.8.".to_string(),
            "Interviewer: What is 17% of 2,340?".to_string()
        )
        .is_empty());
    }

    #[test]
    fn spoken_percent_grounds_the_symbol() {
        assert!(ungrounded_figures(
            "17% of 2,340 is 397.8.".to_string(),
            "Interviewer: What is 17 percent of 2,340?".to_string()
        )
        .is_empty());
    }

    #[test]
    fn http_status_codes_are_protocol_vocabulary_not_figures() {
        assert!(ungrounded_figures(
            "Reject with a 429 response, or return HTTP 503 and status 404.".to_string(),
            "Interviewer: Design a rate limiter.".to_string()
        )
        .is_empty());
        assert_eq!(
            ungrounded_figures("We served 429 users.".to_string(), "Interviewer: Hi.".to_string()),
            vec!["429"]
        );
    }

    #[test]
    fn code_spans_are_not_figures() {
        assert!(ungrounded_figures(
            "Return `429 Too Many Requests`, or a 429 Too Many Requests reply.".to_string(),
            "Interviewer: Design a rate limiter.".to_string()
        )
        .is_empty());
    }

    #[test]
    fn a_product_of_grounded_figures_is_not_invention() {
        assert!(ungrounded_figures(
            "That is 102,000 in total.".to_string(),
            "Interviewer: 12 engineers at 8,500 each.".to_string()
        )
        .is_empty());
    }

    #[test]
    fn an_unrelated_figure_beside_a_percent_question_is_still_reported() {
        let found = ungrounded_figures(
            "17% of 2,340 is 512.".to_string(),
            "Interviewer: What is 17% of 2,340?".to_string(),
        );
        assert_eq!(found, vec!["512"]);
    }

    #[test]
    fn small_counting_numbers_are_not_treated_as_facts() {
        assert!(ungrounded_figures(
            "There were two things driving it, and the first one mattered most.".to_string(),
            context()
        )
        .is_empty());
    }

    #[test]
    fn the_penalty_grows_with_the_number_of_inventions() {
        assert_eq!(grounding_penalty("All grounded: 12%.".to_string(), context()), 0.0);
        assert_eq!(grounding_penalty("Churn fell 37%.".to_string(), context()), 0.25);
        assert_eq!(
            grounding_penalty("Churn fell 37% and revenue rose $92,000.".to_string(), context()),
            0.45
        );
    }

    #[test]
    fn an_empty_context_grounds_nothing() {
        assert_eq!(
            ungrounded_figures("We saw 42% growth.".to_string(), String::new()),
            vec!["42%"]
        );
    }
}
