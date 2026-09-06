//! Deterministic coaching ported from macOS LiveAnswerCoaching.swift.
//! The host supplies committed candidate speech plus its current draft. No AI call.
use crate::models::QuestionCategory;

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct AnswerCoverageItem {
    pub id: String,
    pub text: String,
    pub is_covered: bool,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct LiveAnswerCoaching {
    pub coverage_label: String,
    pub coverage_items: Vec<AnswerCoverageItem>,
    pub clarification_label: String,
    pub clarification_prompt: String,
    pub delivery_prompt: String,
}

type Component = (&'static str, &'static str, &'static [&'static str]);

fn framework(category: QuestionCategory) -> (&'static str, &'static [Component]) {
    use QuestionCategory::*;
    match category {
        Behavioral | Competency | CultureFit => (
            "ANSWER",
            &[
                (
                    "context",
                    "Context",
                    &["situation", "when ", "at my", "on my team"],
                ),
                (
                    "action",
                    "Action",
                    &[
                        "i led",
                        "i built",
                        "i worked",
                        "i decided",
                        "i created",
                        "i coordinated",
                    ],
                ),
                (
                    "result",
                    "Result",
                    &[
                        "result",
                        "impact",
                        "improved",
                        "reduced",
                        "increased",
                        "outcome",
                        "delivered",
                    ],
                ),
            ],
        ),
        Technical => (
            "TECHNICAL",
            &[
                (
                    "approach",
                    "Approach",
                    &["approach", "i would", "first", "use "],
                ),
                (
                    "example",
                    "Example",
                    &["for example", "for instance", "such as"],
                ),
                (
                    "tradeoff",
                    "Trade-off",
                    &[
                        "trade-off",
                        "tradeoff",
                        "however",
                        "cost",
                        "latency",
                        "consistency",
                    ],
                ),
            ],
        ),
        SystemDesign => (
            "SYSTEM DESIGN",
            &[
                (
                    "requirements",
                    "Requirements",
                    &["requirement", "assume", "users", "traffic", "scale"],
                ),
                (
                    "architecture",
                    "Architecture",
                    &[
                        "architecture",
                        "service",
                        "component",
                        "load balancer",
                        "queue",
                    ],
                ),
                ("data", "Data", &["database", "storage", "cache", "schema"]),
                (
                    "reliability",
                    "Reliability",
                    &["failure", "retry", "monitor", "availability", "reliable"],
                ),
                (
                    "tradeoffs",
                    "Trade-offs",
                    &["trade-off", "tradeoff", "versus", "cost", "consistency"],
                ),
            ],
        ),
        CaseStudy => (
            "CASE",
            &[
                (
                    "objective",
                    "Objective",
                    &["goal", "objective", "metric", "success"],
                ),
                (
                    "analysis",
                    "Analysis",
                    &["analyze", "data", "segment", "hypothesis"],
                ),
                (
                    "recommendation",
                    "Recommendation",
                    &["recommend", "i would", "priority", "choose"],
                ),
                (
                    "risk",
                    "Risks",
                    &["risk", "mitigate", "downside", "experiment"],
                ),
            ],
        ),
        Situational | Roleplay => (
            "RESPONSE",
            &[
                ("context", "Context", &["situation", "team", "context"]),
                ("decision", "Decision", &["decided", "priority", "approach"]),
                (
                    "people",
                    "People",
                    &["stakeholder", "team", "customer", "partner"],
                ),
                (
                    "outcome",
                    "Outcome",
                    &["result", "impact", "outcome", "improved"],
                ),
            ],
        ),
        SmallTalk | Unknown => ("", &[]),
    }
}

#[uniffi::export]
pub fn live_answer_coaching(
    question: String,
    category: QuestionCategory,
    candidate_speech: String,
) -> LiveAnswerCoaching {
    let speech = candidate_speech.trim().to_lowercase();
    let (label, components) = framework(category);
    let coverage_items: Vec<_> = if speech.is_empty() {
        vec![]
    } else {
        components
            .iter()
            .map(|(id, text, keywords)| AnswerCoverageItem {
                id: (*id).into(),
                text: (*text).into(),
                is_covered: keywords.iter().any(|word| speech.contains(word)),
            })
            .collect()
    };
    let (clarification_label, clarification_prompt) = if speech.is_empty() {
        clarification(&question.to_lowercase(), category)
    } else {
        ("", "")
    };
    let delivery_prompt = delivery(category, &speech, &coverage_items);
    LiveAnswerCoaching {
        coverage_label: if coverage_items.is_empty() { "" } else { label }.into(),
        coverage_items,
        clarification_label: clarification_label.into(),
        clarification_prompt: clarification_prompt.into(),
        delivery_prompt,
    }
}

fn clarification(question: &str, category: QuestionCategory) -> (&'static str, &'static str) {
    let is_design = category == QuestionCategory::SystemDesign
        || (question.contains("design")
            && [
                "system",
                "service",
                "platform",
                "architecture",
                "api",
                "database",
            ]
            .iter()
            .any(|s| question.contains(s)));
    if is_design {
        let has_scale = ["user", "request", "traffic"]
            .iter()
            .any(|s| question.contains(s))
            || regex::Regex::new(r"\b\d+[km]?\b")
                .expect("constant regex")
                .is_match(question);
        if !has_scale {
            return ("STATE ASSUMPTION", "State scale before the design");
        }
        if !question.contains("requirement") {
            return ("CLARIFY FIRST", "Clarify the key requirement");
        }
    } else if category == QuestionCategory::CaseStudy
        || ["improve", "better", "optimize", "strategy", "approach"]
            .iter()
            .any(|s| question.contains(s))
    {
        return ("CLARIFY FIRST", "Clarify the success metric");
    }
    ("", "")
}

fn delivery(category: QuestionCategory, speech: &str, coverage: &[AnswerCoverageItem]) -> String {
    use QuestionCategory::*;
    let (minimum, maximum) = match category {
        Behavioral | CultureFit | Competency => (55, 190),
        SystemDesign | CaseStudy => (85, 380),
        Technical | Situational | Roleplay => (45, 140),
        SmallTalk | Unknown => (70, 160),
    };
    let words: Vec<_> = speech
        .split(|c: char| !c.is_alphabetic())
        .filter(|s| !s.is_empty())
        .collect();
    if words.len() < minimum {
        return String::new();
    }
    let ignored = [
        "that", "this", "with", "from", "have", "would", "about", "because", "there", "their",
        "they", "were", "then", "when", "what", "into", "also", "really",
    ];
    // Stable first-occurrence ordering; Swift's dictionary choice is unspecified
    // when multiple words cross the same repetition threshold.
    if let Some(word) = words.iter().find(|word| {
        word.chars().count() >= 5
            && !ignored.contains(word)
            && words.iter().filter(|other| *other == *word).count() >= 3
    }) {
        return format!("Move past {word}");
    }
    let next = coverage.iter().find(|item| !item.is_covered);
    if words.len() >= maximum {
        return next
            .map(|item| format!("Get to {}", item.text.to_lowercase()))
            .unwrap_or("Wrap up".into());
    }
    if coverage.iter().any(|item| item.is_covered) {
        if let Some(item) = next {
            return format!("Get to {}", item.text.to_lowercase());
        }
    }
    String::new()
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn clarification_disappears_when_candidate_starts() {
        let empty = live_answer_coaching(
            "Design a notification system".into(),
            QuestionCategory::Unknown,
            "".into(),
        );
        assert_eq!(empty.clarification_prompt, "State scale before the design");
        let speaking = live_answer_coaching(
            "Design a notification system".into(),
            QuestionCategory::SystemDesign,
            "Assume a million users".into(),
        );
        assert!(speaking.clarification_prompt.is_empty());
        assert_eq!(speaking.coverage_items.len(), 5);
        assert!(speaking.coverage_items[0].is_covered);
        assert!(!speaking.coverage_items[1].is_covered);
    }
    #[test]
    fn behavioral_framework_tracks_actual_speech() {
        let value = live_answer_coaching(
            "Tell me about a time".into(),
            QuestionCategory::Behavioral,
            "At my company I built a tool that reduced errors".into(),
        );
        assert_eq!(value.coverage_label, "ANSWER");
        assert!(value.coverage_items.iter().all(|i| i.is_covered));
        assert!(value.delivery_prompt.is_empty());
    }
    #[test]
    fn scales_and_requirements_control_clarification() {
        for (question, expected) in [
            ("Design for 10k users", "Clarify the key requirement"),
            ("Design for 10k users with a latency requirement", ""),
        ] {
            assert_eq!(
                live_answer_coaching(question.into(), QuestionCategory::SystemDesign, "".into())
                    .clarification_prompt,
                expected
            );
        }
    }
    #[test]
    fn coaching_waits_for_category_specific_word_budget() {
        let speech = "because ".repeat(54) + "situation";
        let value = live_answer_coaching("".into(), QuestionCategory::Behavioral, speech.clone());
        assert_eq!(value.delivery_prompt, "Get to action");
        assert!(
            live_answer_coaching("".into(), QuestionCategory::SystemDesign, speech)
                .delivery_prompt
                .is_empty()
        );
        assert_eq!(
            live_answer_coaching("".into(), QuestionCategory::Unknown, "because ".repeat(160))
                .delivery_prompt,
            "Wrap up"
        );
    }
}
