use once_cell::sync::Lazy;
use regex::Regex;
use std::collections::HashSet;

pub(super) static VERBATIM_BLOCKLIST: &[&str] = &[
    "In practice, I make the trade-offs explicit early, validate with measurable outcomes, and align the team on execution details",
];

pub(super) static FILLER_PHRASES: &[&str] = &[
    "Certainly!",
    "Certainly,",
    "Absolutely!",
    "Absolutely,",
    "Sure!",
    "Sure,",
    "Of course!",
    "Of course,",
    "That's an excellent question",
    "What a great question",
    "I'm glad you asked",
    "Thanks for asking",
    "Thank you for asking",
    "Well, that's a really good question",
    "So, great question",
];

pub(super) static TRAILING_CONNECTOR_WORDS: Lazy<HashSet<&'static str>> = Lazy::new(|| {
    [
        "a",
        "an",
        "the",
        "and",
        "or",
        "but",
        "so",
        "because",
        "if",
        "when",
        "while",
        "with",
        "for",
        "from",
        "to",
        "of",
        "in",
        "on",
        "at",
        "by",
        "into",
        "onto",
        "about",
        "through",
        "using",
        "via",
        "as",
        "that",
        "which",
        "who",
        "where",
        "than",
        "had",
        "was",
        "were",
        "have",
        "has",
        "is",
        "are",
        "been",
        "being",
        "i",
        "we",
        "my",
        "our",
        "they",
        "their",
        "its",
        "he",
        "she",
        "it",
        "also",
        "then",
        "especially",
        "particularly",
        "specifically",
        "just",
        "really",
        "very",
        "not",
        "even",
        "still",
        "already",
        "this",
        "these",
        "those",
        "such",
        "each",
        "every",
        "both",
        "either",
        "neither",
        "another",
        "other",
    ]
    .into_iter()
    .collect()
});

pub(super) static PLACEHOLDER_PATTERN: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)\[(?:Company|Insert|Your|X|Role|Position|Team|Project|Name|Placeholder|Previous|Specific|mention).*?\]").unwrap()
});

/// What `auto_fix` removes. Narrower than `PLACEHOLDER_PATTERN` and case
/// sensitive, so a real bracketed "[team]" survives the fix. `.` is spelled out
/// because the Swift original stopped at every ICU line terminator.
pub(super) static AUTO_FIX_PLACEHOLDER: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"\[(?:Company Name|Insert|Your|X|Company|Role|Position|Team|Project|Name|Placeholder)[^\n\x0B\x0C\r\x{85}\x{2028}\x{2029}]*?\]").unwrap()
});

pub(super) static NUMBERED_LIST_PREFIX: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"^[0-9]+\.\s").unwrap());
