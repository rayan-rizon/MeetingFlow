//! Exact-profile metric guard, matching ResponseQualityValidator+FactAccuracy.swift.
use once_cell::sync::Lazy;
use regex::Regex;
use std::collections::HashSet;

static PERCENT: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?:^|[^A-Za-z0-9])([0-9]+(?:\.[0-9]+)?)\s*%").unwrap());
static MULTIPLIER: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?i)(?:^|[^A-Za-z0-9])([0-9]+(?:\.[0-9]+)?)\s*x\b").unwrap());
static DURATION: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)(?:^|[^A-Za-z0-9])([0-9]+(?:\.[0-9]+)?)\s*(milliseconds?|ms|seconds?|minutes?|hours?|days?|weeks?|months?|years?)\b").unwrap()
});
static WORD_DURATION: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)(?:^|[^A-Za-z0-9])(one|two|three|four|five|six|seven|eight|nine|ten)\s+(hours?|days?|weeks?|months?|years?)\b").unwrap()
});
const METRIC_CUES: &[&str] = &[
    "quantify",
    "percentage",
    "percent",
    "metric",
    "metrics",
    "result",
    "results",
    "performance",
    "improvement",
    "improved",
    "latency",
    "impact",
    "outcome",
    "reduced",
    "increase",
    "decrease",
    "revenue",
    "conversion",
];

fn number_key(value: &str) -> String {
    let (integer, fraction) = value.split_once('.').unwrap_or((value, ""));
    let integer = integer.trim_start_matches('0');
    let integer = if integer.is_empty() { "0" } else { integer };
    let fraction = fraction.trim_end_matches('0');
    if fraction.is_empty() {
        integer.to_owned()
    } else {
        format!("{integer}.{fraction}")
    }
}

fn values(pattern: &Regex, text: &str) -> HashSet<String> {
    pattern
        .captures_iter(text)
        .map(|capture| number_key(&capture[1]))
        .collect()
}

fn unit_key(value: &str) -> String {
    let lower = value.to_lowercase();
    match lower.as_str() {
        "ms" | "milliseconds" => "millisecond".to_owned(),
        _ => lower.trim_end_matches('s').to_owned(),
    }
}

fn facts(
    text: &str,
    percentages: &HashSet<String>,
    multipliers: &HashSet<String>,
) -> HashSet<String> {
    let mut result: HashSet<String> = percentages
        .iter()
        .map(|number| format!("{number}%"))
        .chain(multipliers.iter().map(|number| format!("{number}x")))
        .collect();
    for capture in DURATION.captures_iter(text) {
        result.insert(format!(
            "{} {}",
            number_key(&capture[1]),
            unit_key(&capture[2])
        ));
    }
    const WORDS: &[&str] = &[
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
    ];
    for capture in WORD_DURATION.captures_iter(text) {
        if let Some(index) = WORDS
            .iter()
            .position(|word| *word == capture[1].to_lowercase())
        {
            result.insert(format!("{} {}", index + 1, unit_key(&capture[2])));
        }
    }
    result
}

/// Only resume and additional profile context are authoritative; a job posting
/// must never ground a candidate's personal achievement.
#[uniffi::export]
pub fn has_profile_fact_conflict(
    response_text: String,
    question: String,
    resume_text: String,
    extra_context: String,
) -> bool {
    let context = format!("{resume_text}\n{extra_context}");
    let context_percentages = values(&PERCENT, &context);
    let context_multipliers = values(&MULTIPLIER, &context);
    let context_facts = facts(&context, &context_percentages, &context_multipliers);
    if context_facts.is_empty() {
        return false;
    }
    let response_percentages = values(&PERCENT, &response_text);
    let response_multipliers = values(&MULTIPLIER, &response_text);
    if !response_percentages.is_subset(&context_percentages)
        || !response_multipliers.is_subset(&context_multipliers)
    {
        return true;
    }
    let question = question.to_lowercase();
    if !METRIC_CUES.iter().any(|cue| question.contains(cue)) {
        return false;
    }
    let response_facts = facts(&response_text, &response_percentages, &response_multipliers);
    !response_facts.is_subset(&context_facts) || response_facts.is_disjoint(&context_facts)
}

#[cfg(test)]
mod tests {
    use super::*;
    fn conflict(answer: &str, question: &str, resume: &str, extra: &str) -> bool {
        has_profile_fact_conflict(answer.into(), question.into(), resume.into(), extra.into())
    }

    #[test]
    fn authoritative_resume_and_context_reject_invented_metrics() {
        assert!(conflict(
            "I reduced latency by 50%.",
            "What was the impact?",
            "Reduced latency by 30%.",
            ""
        ));
        assert!(conflict(
            "I made it 4x faster.",
            "Tell me about your work",
            "",
            "Made it 2x faster."
        ));
        assert!(!conflict(
            "I reduced it by 30.00%.",
            "Quantify the result",
            "Reduced it by 030%.",
            ""
        ));
        assert!(!conflict(
            "I made it 2X faster.",
            "What was the impact?",
            "",
            "Made it 2x faster."
        ));
    }

    #[test]
    fn duration_units_and_word_numbers_match_mac_policy() {
        assert!(!conflict(
            "It took five years and 20 ms.",
            "What were the results?",
            "It took 5 years and 20 milliseconds.",
            ""
        ));
        assert!(conflict(
            "It took 6 years.",
            "What were the results?",
            "It took five years.",
            ""
        ));
        assert!(!conflict(
            "It took 6 years.",
            "Tell me about your work",
            "It took five years.",
            ""
        ));
    }

    #[test]
    fn metric_questions_require_a_grounded_fact_only_when_context_has_metrics() {
        assert!(conflict(
            "It was much faster.",
            "What were the results?",
            "30% faster.",
            ""
        ));
        assert!(!conflict(
            "It was much faster.",
            "What were the results?",
            "Software engineer.",
            ""
        ));
        assert!(!conflict(
            "I improved it by 50%.",
            "What were the results?",
            "",
            ""
        ));
    }
}
