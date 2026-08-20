//! Glance Mode — compress a generated answer into fragments a person can read
//! while they are talking.
//!
//! Answers are written to be read; in a live meeting they have to be *glanced*
//! at. Nobody reads a ninety-word paragraph mid-sentence, so the prose that
//! makes a good answer on paper is close to useless at the moment of delivery.
//! This reduces each sentence to the few words that carry it — the skeleton a
//! speaker can expand from — while the full text stays one keystroke away.
//!
//! Deliberately extractive rather than generative: it must be instant, free, and
//! incapable of inventing a claim the answer did not make.

use once_cell::sync::Lazy;
use regex::Regex;

/// Words that can be dropped without losing the thread of a fragment. Kept
/// tight on purpose — over-trimming produces telegraphese that costs more to
/// decode than it saves.
const FILLER_LEAD_INS: [&str; 24] = [
    "i would say that",
    "i would say",
    "what i did was",
    "what i would do is",
    "the way i see it",
    "in my experience",
    "from my perspective",
    "as i mentioned",
    "to be honest",
    "basically",
    "essentially",
    "fundamentally",
    "obviously",
    "of course",
    "i think that",
    "i think",
    "i believe that",
    "i believe",
    "you know",
    "sort of",
    "kind of",
    "actually",
    "really",
    "just",
];

/// Function words that cannot end a fragment. Truncating at the word limit
/// otherwise leaves the reader hanging on "… analytics with" or
/// "… the foundation, and", which is worse than a shorter bullet.
const TRAILING_TRIM: [&str; 34] = [
    "and", "or", "but", "with", "to", "for", "from", "of", "in", "on", "at", "by", "that",
    "which", "because", "so", "as", "the", "a", "an", "is", "was", "were", "been", "be", "into",
    "than", "then", "when", "while", "if", "our", "their", "its",
];

static WHITESPACE: Lazy<Regex> = Lazy::new(|| Regex::new(r"\s+").expect("static whitespace regex"));

/// Inline markdown emphasis, code ticks and heading/list markers.
///
/// Generated answers carry markdown that the prose renderer turns into styling.
/// Glance bullets are plain `Text`, so without stripping, the markers render
/// literally — "I'd prioritize **scaling reliability**" came out with the
/// asterisks visible.
static MARKDOWN_MARKERS: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(\*\*|\*|__|_|`|~~)").expect("static markdown marker regex")
});

static LINE_PREFIXES: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?m)^\s*(?:[#>]+\s*|[-*+]\s+|\d+[.)]\s+)").expect("static line prefix regex")
});

/// Remove markdown so fragments read as speech, not as source.
fn strip_markdown(text: &str) -> String {
    let without_prefixes = LINE_PREFIXES.replace_all(text, "");
    MARKDOWN_MARKERS.replace_all(&without_prefixes, "").to_string()
}

/// Compress `text` into at most `max_bullets` short fragments.
///
/// Returns an empty vector when there is nothing worth compressing — the caller
/// should fall back to showing the prose rather than an empty panel.
#[uniffi::export]
pub fn glance_bullets(text: String, max_bullets: u32) -> Vec<String> {
    let max = max_bullets.max(1) as usize;
    let plain = strip_markdown(&text);
    let sentences = split_sentences(&plain);
    if sentences.is_empty() {
        return Vec::new();
    }

    let mut bullets: Vec<String> = Vec::new();
    for sentence in sentences {
        let fragment = condense_sentence(&sentence);
        if fragment.is_empty() {
            continue;
        }
        // Near-duplicates read as padding in a list this short.
        if bullets
            .iter()
            .any(|existing| existing.eq_ignore_ascii_case(&fragment))
        {
            continue;
        }
        bullets.push(fragment);
        if bullets.len() == max {
            break;
        }
    }

    bullets
}

/// Longest fragment length, in words. Past roughly eight words a bullet stops
/// being glanceable and becomes something you have to read.
const MAX_FRAGMENT_WORDS: usize = 8;

/// Split into sentences, treating a terminator as a boundary only when the
/// character after it is whitespace or the end of the text.
///
/// A plain `[.!?]` split cuts "4.5 million" in half and produces a bullet that
/// starts "5 million requests…" — a different number from the one that was
/// actually said. Decimals, version strings and abbreviations like "e.g." all
/// depend on this rule.
fn split_sentences(text: &str) -> Vec<String> {
    let chars: Vec<char> = text.chars().collect();
    let mut sentences: Vec<String> = Vec::new();
    let mut current = String::new();

    for (index, character) in chars.iter().enumerate() {
        current.push(*character);

        if matches!(character, '.' | '!' | '?' | '\n') {
            let next_is_boundary = chars
                .get(index + 1)
                .map(|next| next.is_whitespace())
                .unwrap_or(true);
            if next_is_boundary {
                let trimmed = current.trim();
                if !trimmed.is_empty() {
                    sentences.push(trimmed.to_string());
                }
                current.clear();
            }
        }
    }

    let trimmed = current.trim();
    if !trimmed.is_empty() {
        sentences.push(trimmed.to_string());
    }

    sentences
}

/// Reduce one sentence to its load-bearing words.
fn condense_sentence(sentence: &str) -> String {
    let cleaned = WHITESPACE.replace_all(sentence, " ").trim().to_string();
    let stripped = strip_lead_ins(&cleaned);

    // Where a sentence has a clear pivot ("… because X", "… so that Y"), the
    // clause before it is usually the point and the rest is justification.
    let core = stripped
        .split(" because ")
        .next()
        .unwrap_or(&stripped)
        .split(" which ")
        .next()
        .unwrap_or(&stripped);

    let words: Vec<&str> = core
        .split_whitespace()
        .filter(|w| !w.trim_matches(|c: char| !c.is_alphanumeric()).is_empty())
        .collect();

    if words.is_empty() {
        return String::new();
    }

    let mut fragment: Vec<String> = words
        .iter()
        .take(MAX_FRAGMENT_WORDS)
        .map(|w| w.to_string())
        .collect();

    // A fragment ends on a word, not on the punctuation that used to join it to
    // the rest of the sentence.
    if let Some(last) = fragment.last_mut() {
        let trimmed = last.trim_end_matches([',', ';', ':', '.', '!', '?', '—', '-']);
        *last = trimmed.to_string();
    }

    // Drop trailing function words left behind by the word limit — a bullet
    // ending "… analytics with" reads as truncated rather than as a summary.
    while fragment.last().is_some_and(|word| {
        let bare = word
            .trim_matches(|c: char| !c.is_alphanumeric())
            .to_lowercase();
        TRAILING_TRIM.contains(&bare.as_str())
    }) {
        fragment.pop();
    }

    // Re-trim punctuation exposed by the pop above.
    if let Some(last) = fragment.last_mut() {
        let trimmed = last.trim_end_matches([',', ';', ':', '.', '!', '?', '—', '-']);
        *last = trimmed.to_string();
    }

    let mut result = fragment.join(" ");

    // Capitalise, since the fragment may have started mid-sentence after a
    // lead-in was stripped.
    let mut chars = result.chars();
    if let Some(first) = chars.next() {
        result = first.to_uppercase().collect::<String>() + chars.as_str();
    }

    // A single short word is not a bullet.
    if result.split_whitespace().count() < 2 {
        return String::new();
    }

    result
}

fn strip_lead_ins(sentence: &str) -> String {
    let mut working = sentence.trim().to_string();

    // Repeat: real answers stack them ("Basically, I think we just…").
    let mut changed = true;
    while changed {
        changed = false;
        let lowered = working.to_lowercase();
        for lead in FILLER_LEAD_INS {
            let with_comma = format!("{lead}, ");
            let with_space = format!("{lead} ");
            if lowered.starts_with(&with_comma) {
                working = working[with_comma.len()..].trim_start().to_string();
                changed = true;
                break;
            }
            if lowered.starts_with(&with_space) {
                working = working[with_space.len()..].trim_start().to_string();
                changed = true;
                break;
            }
        }
    }

    working
}

// ─────────────────────────────────────────────
// MARK: - Tests
// ─────────────────────────────────────────────

#[cfg(test)]
mod tests {
    use super::*;

    const ANSWER: &str = "The worst one was a memory leak in our payment service that only showed \
        up under heavy load. I started by correlating the restart timestamps with our metrics. \
        Turned out a cached response object was holding references to the entire request context. \
        I fixed it by scoping the cache entries to only the data we actually needed.";

    #[test]
    fn produces_at_most_the_requested_number_of_bullets() {
        let bullets = glance_bullets(ANSWER.to_string(), 3);
        assert_eq!(bullets.len(), 3);
    }

    #[test]
    fn every_bullet_is_short_enough_to_glance_at() {
        for bullet in glance_bullets(ANSWER.to_string(), 5) {
            let words = bullet.split_whitespace().count();
            assert!(words >= 2, "too short to be useful: {bullet}");
            assert!(words <= MAX_FRAGMENT_WORDS, "too long to glance at: {bullet}");
        }
    }

    #[test]
    fn bullets_do_not_end_on_punctuation() {
        for bullet in glance_bullets(ANSWER.to_string(), 5) {
            let last = bullet.chars().last().unwrap();
            assert!(last.is_alphanumeric(), "bullet ends on punctuation: {bullet}");
        }
    }

    #[test]
    fn strips_stacked_filler_lead_ins() {
        let bullets = glance_bullets(
            "Basically, I think we just moved the retry logic into the client.".to_string(),
            3,
        );
        assert_eq!(bullets.len(), 1);
        let bullet = &bullets[0];
        let lowered = bullet.to_lowercase();
        assert!(!lowered.starts_with("basically"), "kept filler: {bullet}");
        assert!(!lowered.starts_with("i think"), "kept filler: {bullet}");
        assert!(lowered.contains("moved"), "lost the verb: {bullet}");
    }

    #[test]
    fn bullets_are_capitalised() {
        for bullet in glance_bullets(ANSWER.to_string(), 5) {
            let first = bullet.chars().next().unwrap();
            assert!(first.is_uppercase() || first.is_numeric(), "not capitalised: {bullet}");
        }
    }

    #[test]
    fn empty_and_punctuation_only_input_yields_nothing() {
        assert!(glance_bullets(String::new(), 5).is_empty());
        assert!(glance_bullets("... !!! ???".to_string(), 5).is_empty());
    }

    #[test]
    fn drops_the_justification_after_a_pivot() {
        let bullets = glance_bullets(
            "We rolled it back because the error budget was already spent.".to_string(),
            3,
        );
        assert_eq!(bullets.len(), 1);
        assert!(
            !bullets[0].to_lowercase().contains("error budget"),
            "kept the justification: {}",
            bullets[0]
        );
    }

    #[test]
    fn zero_max_is_treated_as_one_rather_than_panicking() {
        assert_eq!(glance_bullets(ANSWER.to_string(), 0).len(), 1);
    }

    /// Regression: bullets rendered "I'd prioritize **scaling reliability**"
    /// with the asterisks visible, because generated answers carry markdown and
    /// glance bullets are drawn as plain text.
    #[test]
    fn markdown_markers_never_reach_the_bullet() {
        let bullets = glance_bullets(
            "I'd prioritize **scaling reliability** and `retention` analytics.\n\
             - Then we _revisit_ the budget.\n\
             1. Finally we ship it."
                .to_string(),
            5,
        );
        assert!(!bullets.is_empty());
        for bullet in &bullets {
            for marker in ["**", "`", "_", "~~"] {
                assert!(
                    !bullet.contains(marker),
                    "markdown {marker:?} leaked into: {bullet}"
                );
            }
            assert!(!bullet.starts_with('-'), "list marker leaked into: {bullet}");
        }
        assert!(
            bullets.iter().any(|b| b.contains("scaling reliability")),
            "lost the content: {bullets:?}"
        );
    }

    /// Regression: a plain `[.!?]` split cut "4.5 million" in two and produced a
    /// bullet reading "5 million requests…", quoting a number nobody said.
    #[test]
    fn decimal_numbers_are_not_split_into_separate_sentences() {
        let bullets = glance_bullets(
            "The payment service now handles 4.5 million requests every day.".to_string(),
            5,
        );
        assert_eq!(bullets.len(), 1, "{bullets:?}");
        assert!(
            !bullets.iter().any(|b| b.starts_with("5 million")),
            "split a decimal: {bullets:?}"
        );
    }

    /// Regression: truncating at the word limit left bullets ending on "with"
    /// and "and", which read as cut off rather than condensed.
    #[test]
    fn fragments_never_end_on_a_dangling_function_word() {
        let source = "I'd prioritize scaling reliability and retention analytics with the team. \
                      With 4.5 million requests, stability is the foundation, and that matters.";
        for bullet in glance_bullets(source.to_string(), 5) {
            let last = bullet
                .split_whitespace()
                .last()
                .unwrap()
                .trim_matches(|c: char| !c.is_alphanumeric())
                .to_lowercase();
            assert!(
                !TRAILING_TRIM.contains(&last.as_str()),
                "bullet ends on a function word: {bullet}"
            );
        }
    }
}
