//! Exact-profile metric guard: a figure the user claims must be one their
//! profile or resume states.
//!
//! Only claims are judged. An answer may quote any figure when it explains a
//! topic or does a sum: "A payment API should target 99.99%" says nothing about
//! the user, and withholding it left them with no answer at all.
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

/// A question about the user's own work, as opposed to a topic.
const OWN_WORK_CUES: &[&str] = &[
    "tell me about",
    "walk me through",
    "describe a time",
    "give me an example",
    "quantify",
    "what was",
    "what were",
    "how much did",
    "how many did",
    "did you",
    "have you",
    "you've",
    "your project",
    "your work",
    "your role",
    "your team",
    "your last",
    "your previous",
];
/// Words after "I" or "we" that give advice or a habit, not something done.
const ADVICE_WORDS: &[&str] = &[
    "would",
    "should",
    "could",
    "might",
    "may",
    "can",
    "will",
    "recommend",
    "suggest",
    "aim",
    "target",
    "usually",
    "typically",
    "generally",
    "often",
    "tend",
    "want",
    "need",
    "think",
    "expect",
    "prefer",
];

static SENTENCE_END: Lazy<Regex> = Lazy::new(|| Regex::new(r"[.!?。！？।]\s+|\n+").unwrap());
static FIRST_PERSON: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?i)\b(?:i|we)(?:['’](?:ve|m|re))?\s+(\w+)").unwrap());
static OWN_WORK_SUBJECT: Lazy<Regex> = Lazy::new(|| {
    Regex::new(
        r"(?i)\b(?:my|our|(?:the|that|this)\s+(?:project|migration|rollout|work|change|team))\b",
    )
    .unwrap()
});

fn is_claim_about_the_user(sentence: &str) -> bool {
    let personal_subject = sentence.split(|c: char| !c.is_alphabetic()).any(|word| {
        matches!(
            word.to_lowercase().as_str(),
            "আমি"
                | "আমরা"
                | "আমার"
                | "আমাদের"
                | "मैं"
                | "हम"
                | "मेरा"
                | "हमारा"
                | "yo"
                | "nosotros"
                | "je"
                | "nous"
                | "ich"
                | "wir"
                | "私"
                | "저는"
                | "제가"
                | "我"
                | "我们"
                | "أنا"
                | "نحن"
                | "я"
                | "мы"
        )
    });
    personal_subject
        || OWN_WORK_SUBJECT.is_match(sentence)
        || FIRST_PERSON
            .captures_iter(sentence)
            .any(|capture| !ADVICE_WORDS.contains(&capture[1].to_lowercase().as_str()))
}

/// The sentences of `text` that claim something about the user.
fn claims_about_the_user(text: &str) -> String {
    SENTENCE_END
        .split(text)
        .filter(|sentence| is_claim_about_the_user(sentence))
        .collect::<Vec<_>>()
        .join("\n")
}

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
    has_profile_fact_conflict_in_meeting(
        response_text,
        question,
        resume_text,
        extra_context,
        String::new(),
    )
}

/// The same check, for an answer given in a meeting. `meeting_text` is what people
/// said and showed there. A figure from it is not the user inventing a result,
/// unless the question asks for their own result: then only the profile counts,
/// so a speaker's wrong guess cannot vouch for it.
#[uniffi::export]
pub fn has_profile_fact_conflict_in_meeting(
    response_text: String,
    question: String,
    resume_text: String,
    extra_context: String,
    meeting_text: String,
) -> bool {
    let response_text = super::fact_numbers::normalize_digits(&response_text);
    let question = super::fact_numbers::normalize_digits(&question);
    let meeting_text = super::fact_numbers::normalize_digits(&meeting_text);
    let context = super::fact_numbers::normalize_digits(&format!("{resume_text}\n{extra_context}"));
    let context_percentages = values(&PERCENT, &context);
    let context_multipliers = values(&MULTIPLIER, &context);
    let context_facts = facts(&context, &context_percentages, &context_multipliers);
    let question = question.to_lowercase();
    let asks_for_own_metric = METRIC_CUES.iter().any(|cue| question.contains(cue))
        && OWN_WORK_CUES.iter().any(|cue| question.contains(cue));
    let judged_text = if asks_for_own_metric {
        response_text
    } else {
        claims_about_the_user(&response_text)
    };
    let factual_context = if asks_for_own_metric {
        context.clone()
    } else {
        format!("{context}\n{meeting_text}")
    };
    if unsupported_personal_claim(&judged_text, &factual_context) {
        return true;
    }
    let response_percentages = values(&PERCENT, &judged_text);
    let response_multipliers = values(&MULTIPLIER, &judged_text);
    let mut known_percentages = context_percentages.clone();
    let mut known_multipliers = context_multipliers.clone();
    if !asks_for_own_metric {
        known_percentages.extend(values(&PERCENT, &meeting_text));
        known_multipliers.extend(values(&MULTIPLIER, &meeting_text));
    }
    if !response_percentages.is_subset(&known_percentages)
        || !response_multipliers.is_subset(&known_multipliers)
    {
        return true;
    }
    if !asks_for_own_metric {
        return false;
    }
    let response_facts = facts(&judged_text, &response_percentages, &response_multipliers);
    contradicts_known_facts(&response_facts, &context_facts)
}

fn contradicts_known_facts(response: &HashSet<String>, context: &HashSet<String>) -> bool {
    !response.is_subset(context) || (!context.is_empty() && response.is_disjoint(context))
}

// Name recall is not a biography parser: weekdays and sentence openings can
// also be capitalised. Inspect names only inside an explicit personal-history
// claim; a proposed approach must remain usable without an invented resume.
static PERSONAL_HISTORY: Lazy<Regex> = Lazy::new(|| {
    Regex::new(
        r"(?i)\b(?:i|we)\s+(?:work(?:ed)?|joined|founded|studied|graduated|led|managed)\b[^.!?\n]*",
    )
    .unwrap()
});

fn unsupported_personal_claim(claims: &str, context: &str) -> bool {
    use crate::live_facts::{extract_live_facts, LiveFactKind};
    let known = context.to_lowercase();
    let missing_name = PERSONAL_HISTORY.find_iter(claims).any(|claim| {
        extract_live_facts(claim.as_str().into(), 100)
            .iter()
            .any(|fact| {
                fact.kind == LiveFactKind::Name && !known.contains(&fact.text.to_lowercase())
            })
    });
    let calculations = super::grounded_currency_calculations(claims, context);
    let grounded = format!("{context}\n{}", calculations.join("\n"));
    let invented_money = extract_live_facts(claims.into(), 100).iter().any(|fact| {
        fact.text.starts_with(['$', '£', '€', '₹', '৳'])
            && !super::ungrounded_figures(fact.text.clone(), grounded.clone()).is_empty()
    });
    missing_name || invented_money
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn a_figure_from_the_meeting_is_not_an_invented_claim() {
        let meeting_conflict = |answer: &str, question: &str, meeting: &str| {
            has_profile_fact_conflict_in_meeting(
                answer.into(),
                question.into(),
                String::new(),
                "A caching project reduced p95 latency by exactly 35%.".into(),
                meeting.into(),
            )
        };
        let slide = "Slide: churn was 3.1%.";

        assert!(!meeting_conflict(
            "We lost 3.1% of customers in Q3.",
            "And the churn there?",
            slide
        ));
        assert!(meeting_conflict(
            "We lost 4.8% of customers in Q3.",
            "And the churn there?",
            slide
        ));
        // The speaker's figure does not vouch for the user's own result.
        assert!(meeting_conflict(
            "I reduced latency by 60%.",
            "Did you get a 60% latency improvement?",
            "Did you get a 60% latency improvement?",
        ));
    }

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

    const PROFILE: &str = "Cut p95 latency by exactly 35%.";

    #[test]
    fn a_figure_that_is_not_a_claim_about_the_user_is_left_alone() {
        let cases = [
            (
                "10% is 234 and 7% is 163.8, so 17% of 2,340 is 397.8.",
                "What is 17% of 2,340?",
            ),
            (
                "A payment API should target 99.99% uptime.",
                "What uptime should a payment API target, as a percentage?",
            ),
            (
                "I'd aim for a 90% hit rate.",
                "What is a good cache hit rate?",
            ),
            (
                "We would target 95% for reads.",
                "What is a good cache hit rate?",
            ),
            (
                "Add a cache and measure it.",
                "How would you improve API performance?",
            ),
        ];
        for (answer, question) in cases {
            assert!(!conflict(answer, question, PROFILE, ""), "{answer}");
        }
    }

    #[test]
    fn a_claim_about_the_user_is_judged_whatever_the_question() {
        let cases = [
            "We cut costs by 59%.",
            "I've reduced latency by 59%.",
            "We've made it 4x faster.",
            "My caching work saved 59%.",
            "The project reduced latency by 59%.",
            "A 99% hit rate is typical. We reached 59%.",
        ];
        for answer in cases {
            assert!(
                conflict(answer, "How did that go?", PROFILE, ""),
                "{answer}"
            );
        }
        assert!(!conflict(
            "We cut latency by 35%.",
            "How did that go?",
            PROFILE,
            ""
        ));
    }

    #[test]
    fn a_question_about_the_users_own_result_judges_every_figure() {
        assert!(conflict(
            "The result was a 59% improvement.",
            "Tell me about a performance improvement and quantify the result.",
            PROFILE,
            ""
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
        assert!(conflict(
            "I improved it by 50%.",
            "What were the results?",
            "",
            ""
        ));
    }
}
