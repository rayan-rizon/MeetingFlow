//! Live facts — the numbers, names, dates and terms that were just said.
//!
//! The most common failure in a live meeting is not "I don't know what to say".
//! It is "what was that figure they just quoted, and what did they say their
//! PM's name was?" — recall, not reasoning. The transcript already contains the
//! answer, but scrolling back through it mid-conversation is not something
//! anyone can do while talking.
//!
//! This pulls the recall-shaped items out of recent transcript text so they can
//! be pinned somewhere always visible. Extractive and instant: no model call, no
//! credits, and it can only surface something that was actually said.

use once_cell::sync::Lazy;
use regex::Regex;
use std::collections::HashSet;

/// What kind of thing a fact is, so the UI can group and icon them.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum LiveFactKind {
    /// Money, percentages, counts, versions, durations.
    Figure,
    /// A date or a point in time.
    Date,
    /// A capitalised name — person, company, product.
    Name,
    /// An acronym or piece of domain jargon.
    Term,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LiveFact {
    pub kind: LiveFactKind,
    /// The text exactly as it was spoken.
    pub text: String,
}

// Ordered most-specific first: a match consumes its span, so "$1.2 million"
// must be tried before a bare number would claim the "1.2".
static MONEY: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)[$£€₹৳]\s?\d[\d,]*(?:\.\d+)?\s*(?:(?:million|billion|thousand|bn|k|m|b)\b)?")
        .expect("static money regex")
});

static PERCENT: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"\d+(?:\.\d+)?\s?%").expect("static percent regex"));

static DURATION: Lazy<Regex> = Lazy::new(|| {
    Regex::new(
        r"(?i)\b\d+(?:\.\d+)?\s?(?:ms|milliseconds?|seconds?|secs?|minutes?|mins?|hours?|hrs?|days?|weeks?|months?|years?|q[1-4])\b",
    )
    .expect("static duration regex")
});

static DATE: Lazy<Regex> = Lazy::new(|| {
    Regex::new(
        r"(?i)\b(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t|tember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\s+\d{1,2}(?:st|nd|rd|th)?(?:,?\s+\d{4})?\b|\b\d{1,2}/\d{1,2}(?:/\d{2,4})?\b|\b(?:today|tomorrow|yesterday|next week|last week|next month|last month|next quarter|last quarter)\b",
    )
    .expect("static date regex")
});

static SCALED_NUMBER: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)\b\d[\d,]*(?:\.\d+)?\s*(?:million|billion|thousand|bn|k|m|x)\b")
        .expect("static scaled number regex")
});

static VERSION: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"\bv?\d+\.\d+(?:\.\d+)?\b").expect("static version regex"));

/// Trailing digits are part of the term, not a separate figure — standards and
/// products are routinely named this way (SOC2, S3, OAuth2, HTTP2).
static ACRONYM: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"\b[A-Z]{2,6}\d{0,2}\b").expect("static acronym regex"));

/// Capitalised runs, which is the cheapest available proxy for a proper noun.
static PROPER_NOUN: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"\b[A-Z][a-z]{1,}(?:\s+[A-Z][a-z]{1,}){0,2}\b").expect("static proper noun regex")
});

/// Capitalised words that are almost never the name someone needs to recall.
/// Sentence-initial words land here constantly, so the list is deliberately
/// broad — a missed name costs less than a strip full of "That" and "We".
const NAME_STOPWORDS: [&str; 78] = [
    "the", "this", "that", "these", "those", "there", "then", "they", "them", "their", "we",
    "our", "you", "your", "i", "it", "its", "he", "she", "his", "her", "and", "but", "or", "so",
    "if", "when", "where", "what", "which", "who", "how", "why", "yes", "no", "ok", "okay",
    "well", "right", "sure", "thanks", "thank", "hi", "hey", "hello", "let", "lets", "just",
    "actually", "basically", "really", "maybe", "sorry", "please", "also", "now", "here", "one",
    "two", "three", "first", "second", "next", "my", "me", "tell", "question", "alright",
    "great", "good", "nice", "cool", "awesome", "perfect", "can", "could", "would", "do",
];

/// Acronyms that are ambient in speech rather than something to recall.
const ACRONYM_STOPWORDS: [&str; 12] = [
    "OK", "TV", "AM", "PM", "US", "UK", "EU", "ID", "IT", "AI", "OS", "QA",
];

/// Extract recall-worthy items from a window of transcript text.
///
/// `max_facts` caps the result; the newest text should be passed last, and the
/// most specific kinds win when spans overlap. Order of the returned vector is
/// the order the items appear in the text.
#[uniffi::export]
pub fn extract_live_facts(text: String, max_facts: u32) -> Vec<LiveFact> {
    let max = max_facts.max(1) as usize;

    // Claim spans most-specific-first so a bare number cannot steal a digit out
    // of an already-matched money or duration span.
    let mut claimed: Vec<(usize, usize)> = Vec::new();
    let mut found: Vec<(usize, LiveFact)> = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();

    let passes: [(&Lazy<Regex>, LiveFactKind); 7] = [
        (&MONEY, LiveFactKind::Figure),
        (&PERCENT, LiveFactKind::Figure),
        (&DATE, LiveFactKind::Date),
        (&DURATION, LiveFactKind::Figure),
        (&SCALED_NUMBER, LiveFactKind::Figure),
        (&VERSION, LiveFactKind::Figure),
        (&ACRONYM, LiveFactKind::Term),
    ];

    for (regex, kind) in passes {
        for m in regex.find_iter(&text) {
            if overlaps(&claimed, m.start(), m.end()) {
                continue;
            }
            let value = m.as_str().trim().to_string();
            if value.is_empty() {
                continue;
            }
            if kind == LiveFactKind::Term && ACRONYM_STOPWORDS.contains(&value.as_str()) {
                continue;
            }
            let key = value.to_lowercase();
            if !seen.insert(key) {
                continue;
            }
            claimed.push((m.start(), m.end()));
            found.push((m.start(), LiveFact { kind, text: value }));
        }
    }

    // Names last — the loosest pattern, so everything else gets first refusal.
    for m in PROPER_NOUN.find_iter(&text) {
        if overlaps(&claimed, m.start(), m.end()) {
            continue;
        }
        let value = m.as_str().trim().to_string();
        let first_word = value.split_whitespace().next().unwrap_or("").to_lowercase();
        if NAME_STOPWORDS.contains(&first_word.as_str()) {
            continue;
        }
        // A capitalised word that opens a sentence is far more likely to be
        // sentence case than a name. Checking only the start of the whole text
        // let every later sentence's first word through — the strip showed
        // "Alright", "Tell", "Question" and "My" as recalled names.
        if !value.contains(' ') && opens_sentence(&text, m.start()) {
            continue;
        }
        let key = value.to_lowercase();
        if !seen.insert(key) {
            continue;
        }
        claimed.push((m.start(), m.end()));
        found.push((m.start(), LiveFact { kind: LiveFactKind::Name, text: value }));
    }

    found.sort_by_key(|(position, _)| *position);
    found.into_iter().map(|(_, fact)| fact).take(max).collect()
}

/// True when `start` is the first word of a sentence: the start of the text,
/// or preceded (ignoring whitespace and quotes) by terminal punctuation.
fn opens_sentence(text: &str, start: usize) -> bool {
    let before = text[..start].trim_end_matches(|c: char| c.is_whitespace() || c == '"' || c == '\'' || c == '“');
    before.is_empty() || before.ends_with(['.', '!', '?', ':', '…'])
}

fn overlaps(claimed: &[(usize, usize)], start: usize, end: usize) -> bool {
    claimed
        .iter()
        .any(|(claimed_start, claimed_end)| start < *claimed_end && *claimed_start < end)
}

// ─────────────────────────────────────────────
// MARK: - Tests
// ─────────────────────────────────────────────

/// Longest sentence kept in the rolled-up summary; a monologue must not buy a
/// whole paragraph of prompt.
const FACT_STATEMENT_MAX_CHARS: usize = 180;

/// The sentences of `text` that carry a recallable fact, attributed to
/// `speaker` and clipped to `FACT_STATEMENT_MAX_CHARS`.
///
/// The bare fact list ("Vantage, $2.4 million, November 30") survives a long
/// meeting but loses what each item *was*: a model that will not guess cannot
/// tell whether November 30 is the renewal date or the kickoff. Keeping the
/// sentence restores that binding for a bounded cost.
#[uniffi::export]
pub fn extract_fact_statements(text: String, speaker: String, max_statements: u32) -> Vec<String> {
    let max = max_statements as usize;
    if max == 0 {
        return Vec::new();
    }
    split_sentences(&text)
        .into_iter()
        .filter(|sentence| !extract_live_facts(sentence.to_string(), 1).is_empty())
        .take(max)
        .map(|sentence| format!("{}: {}", speaker, clip_chars(sentence, FACT_STATEMENT_MAX_CHARS)))
        .collect()
}

/// Split after `.`, `!` or `?` followed by whitespace, so "$2.4 million" and
/// "v1.2" stay whole.
fn split_sentences(text: &str) -> Vec<&str> {
    let mut out = Vec::new();
    let mut start = 0;
    let mut chars = text.char_indices().peekable();
    while let Some((index, ch)) = chars.next() {
        if matches!(ch, '.' | '!' | '?') {
            let at_boundary = chars.peek().map_or(true, |(_, next)| next.is_whitespace());
            if at_boundary {
                let end = index + ch.len_utf8();
                let sentence = text[start..end].trim();
                if !sentence.is_empty() {
                    out.push(sentence);
                }
                start = end;
            }
        }
    }
    let tail = text[start..].trim();
    if !tail.is_empty() {
        out.push(tail);
    }
    out
}

fn clip_chars(text: &str, max: usize) -> String {
    if text.chars().count() <= max {
        return text.to_string();
    }
    let clipped: String = text.chars().take(max).collect();
    format!("{}…", clipped.trim_end())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn texts(facts: &[LiveFact]) -> Vec<String> {
        facts.iter().map(|f| f.text.clone()).collect()
    }

    #[test]
    fn sentence_openers_are_not_names() {
        let facts = extract_live_facts(
            "Alright. Next one. Tell me about the hardest incident. Question two. My biggest \
             weakness? We met Priya Sharma at Stripe."
                .to_string(),
            8,
        );
        let names = texts(&facts);
        for word in ["Alright", "Tell", "Question", "My"] {
            assert!(!names.contains(&word.to_string()), "{word} is not a name: {names:?}");
        }
        assert!(names.contains(&"Priya Sharma".to_string()), "{names:?}");
        assert!(names.contains(&"Stripe".to_string()), "{names:?}");
    }

    #[test]
    fn pulls_money_percentages_and_durations() {
        let facts = extract_live_facts(
            "We're seeing $1.2 million in ARR, churn is down 12% and p99 latency sits at 230ms."
                .to_string(),
            10,
        );
        let values = texts(&facts);
        assert!(values.iter().any(|v| v.contains("1.2")), "{values:?}");
        assert!(values.iter().any(|v| v.contains("12%")), "{values:?}");
        assert!(values.iter().any(|v| v.contains("230ms")), "{values:?}");
    }

    #[test]
    fn pulls_names_and_dates() {
        let facts = extract_live_facts(
            "Sarah Chen will send the contract over by March 14, so we're clear.".to_string(),
            10,
        );
        let values = texts(&facts);
        assert!(values.iter().any(|v| v == "Sarah Chen"), "{values:?}");
        assert!(values.iter().any(|v| v.contains("March 14")), "{values:?}");
    }

    #[test]
    fn skips_sentence_case_words_that_are_not_names() {
        let facts = extract_live_facts(
            "They said that. We think this. Right, so there we are.".to_string(),
            10,
        );
        assert!(texts(&facts).is_empty(), "{:?}", texts(&facts));
    }

    #[test]
    fn skips_ambient_acronyms() {
        let facts = extract_live_facts("OK so the AI part is fine, but SOC2 is not.".to_string(), 10);
        let values = texts(&facts);
        assert!(!values.iter().any(|v| v == "OK"), "{values:?}");
        assert!(!values.iter().any(|v| v == "AI"), "{values:?}");
        assert!(values.iter().any(|v| v.starts_with("SOC")), "{values:?}");
    }

    #[test]
    fn a_magnitude_word_is_kept_whole() {
        // Alternation order matters: `m` must not claim the "m" of "million".
        let facts = extract_live_facts(
            "The contract is worth $2.4 million and the round was $18 billion.".to_string(),
            10,
        );
        let values = texts(&facts);
        assert!(values.iter().any(|v| v == "$2.4 million"), "{values:?}");
        assert!(values.iter().any(|v| v == "$18 billion"), "{values:?}");
    }

    #[test]
    fn a_money_span_is_not_shredded_into_a_bare_number() {
        let facts = extract_live_facts("It came to $4.5 million.".to_string(), 10);
        let values = texts(&facts);
        assert_eq!(values.len(), 1, "{values:?}");
        assert!(values[0].contains("4.5"), "{values:?}");
    }

    #[test]
    fn deduplicates_repeated_mentions() {
        let facts =
            extract_live_facts("12% this quarter, and 12% the quarter before.".to_string(), 10);
        assert_eq!(texts(&facts).iter().filter(|v| *v == "12%").count(), 1);
    }

    #[test]
    fn respects_the_cap_and_preserves_reading_order() {
        let facts = extract_live_facts(
            "First 10%, then 20%, then 30%, then 40%, then 50%.".to_string(),
            3,
        );
        assert_eq!(texts(&facts), vec!["10%", "20%", "30%"]);
    }

    #[test]
    fn empty_input_is_safe() {
        assert!(extract_live_facts(String::new(), 5).is_empty());
        assert!(extract_live_facts("   ".to_string(), 5).is_empty());
    }

    #[test]
    fn fact_statements_keep_the_sentence_that_gives_a_fact_its_meaning() {
        let statements = extract_fact_statements(
            "Before anything else: the contract with Vantage is worth $2.4 million and it renews on November 30. Let's move on.".to_string(),
            "Interviewer".to_string(),
            4,
        );
        assert_eq!(
            statements,
            vec!["Interviewer: Before anything else: the contract with Vantage is worth $2.4 million and it renews on November 30."]
        );
    }

    #[test]
    fn fact_statements_skip_fact_free_speech_and_clip_monologues() {
        assert!(extract_fact_statements("Sounds good to me.".to_string(), "You".to_string(), 4).is_empty());
        let long = format!("We spent $40,000 on {}.", "consultants and tooling ".repeat(20));
        let statement = &extract_fact_statements(long, "You".to_string(), 4)[0];
        assert!(statement.chars().count() <= "You: ".len() + 181);
        assert!(statement.ends_with('…'));
        assert!(extract_fact_statements("It costs $5.".to_string(), "You".to_string(), 0).is_empty());
    }

    #[test]
    fn zero_cap_is_treated_as_one() {
        let facts = extract_live_facts("Revenue is 42% up.".to_string(), 0);
        assert_eq!(facts.len(), 1);
    }
}

#[cfg(test)]
mod currency_unit_boundary_tests {
    use super::*;
    #[test]
    fn an_ordinary_word_after_money_is_not_a_billion_suffix() {
        let facts = extract_live_facts("The $200,000 budget was approved.".into(), 10);
        assert!(facts.iter().any(|fact| fact.text == "$200,000"), "{facts:?}");
        assert!(!facts.iter().any(|fact| fact.text == "$200,000 b"));
    }
}
