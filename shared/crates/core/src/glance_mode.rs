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

/// A dash used as a clause separator, with space on both sides.
static DANGLING_DASH: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"\s+[—–-]\s+").expect("static dangling dash regex"));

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

/// Preferred fragment length. A bullet this long or shorter is genuinely
/// glanceable.
const SOFT_MAX_WORDS: usize = 10;

/// Absolute ceiling. A sentence longer than this is only kept whole when it
/// offers no safe place to cut — see `condense_sentence`.
const HARD_MAX_WORDS: usize = 16;

/// Below this a fragment carries no meaning ("We decided to").
const MIN_FRAGMENT_WORDS: usize = 3;

/// Punctuation that marks a real clause boundary in the author's own text.
const CLAUSE_PUNCTUATION: [char; 5] = [',', ';', ':', '—', '–'];

/// Conjunctions that begin a subordinate clause. Cutting immediately *before*
/// one of these leaves a complete thought behind.
const CLAUSE_CONJUNCTIONS: [&str; 14] = [
    "because", "which", "that", "so", "but", "although", "while", "whereas", "since", "when",
    "after", "before", "unless", "however",
];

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
///
/// The rule that matters: **cut only where the sentence itself offers a break.**
/// An earlier version simply took the first N words, which produced fragments
/// that stopped mid-phrase — "Turned out a cached response object was holding"
/// (the finding gone) and "We decided to delay the launch by two" (reads
/// complete, isn't, and drops the reason). A bullet that is confidently wrong is
/// worse in a live meeting than one that is a little long, so when there is no
/// safe boundary the whole sentence is kept.
fn condense_sentence(sentence: &str) -> String {
    let cleaned = WHITESPACE.replace_all(sentence, " ").trim().to_string();
    // A free-standing dash is a clause break, but it tokenises as its own word
    // and the alphanumeric filter below then drops it — destroying the boundary
    // before it can be used, so "…under heavy load — we'd see the pod restart"
    // ran together as one 27-word bullet. Fold it onto the preceding word as a
    // comma, which is both a boundary the cutter recognises and grammatical.
    let cleaned = DANGLING_DASH.replace_all(&cleaned, ", ").to_string();
    let stripped = strip_lead_ins(&cleaned);

    let words: Vec<&str> = stripped
        .split_whitespace()
        .filter(|w| !w.trim_matches(|c: char| !c.is_alphanumeric()).is_empty())
        .collect();

    if words.len() < MIN_FRAGMENT_WORDS {
        return String::new();
    }

    let kept = choose_cut(&words);
    let mut fragment: Vec<String> = kept.iter().map(|w| w.to_string()).collect();

    // Strip the punctuation that used to join this clause to the next.
    if let Some(last) = fragment.last_mut() {
        *last = last
            .trim_end_matches([',', ';', ':', '.', '!', '?', '—', '–', '-'])
            .to_string();
    }

    // A cut before a conjunction can still leave a dangling function word.
    while fragment.last().is_some_and(|word| {
        let bare = word
            .trim_matches(|c: char| !c.is_alphanumeric())
            .to_lowercase();
        TRAILING_TRIM.contains(&bare.as_str())
    }) && fragment.len() > MIN_FRAGMENT_WORDS
    {
        fragment.pop();
    }

    if let Some(last) = fragment.last_mut() {
        *last = last
            .trim_end_matches([',', ';', ':', '.', '!', '?', '—', '–', '-'])
            .to_string();
    }

    if fragment.len() < MIN_FRAGMENT_WORDS {
        return String::new();
    }

    let mut result = fragment.join(" ");

    // Capitalise — the fragment may start mid-sentence after a lead-in was cut.
    let mut chars = result.chars();
    if let Some(first) = chars.next() {
        result = first.to_uppercase().collect::<String>() + chars.as_str();
    }

    result
}

/// Pick how much of a sentence to keep, cutting only where the author wrote a
/// break.
///
/// Candidate boundaries are clause punctuation and subordinate conjunctions.
/// Among those, the one closest to `SOFT_MAX_WORDS` without exceeding it wins;
/// if every boundary sits past it, the earliest one does. When a sentence offers
/// no boundary at all it is kept whole — deliberately, because there is no
/// arbitrary-word-index branch anywhere in this function, and that is what stops
/// a fragment ending mid-phrase.
fn choose_cut<'a>(words: &[&'a str]) -> Vec<&'a str> {
    if words.len() <= SOFT_MAX_WORDS {
        return words.to_vec();
    }

    let mut candidates: Vec<usize> = Vec::new();

    // Clause punctuation: keep through the word carrying the mark.
    for (index, word) in words.iter().enumerate() {
        if index + 1 > HARD_MAX_WORDS {
            break;
        }
        let ends_clause = word
            .chars()
            .last()
            .is_some_and(|c| CLAUSE_PUNCTUATION.contains(&c));
        if ends_clause && index + 1 >= MIN_FRAGMENT_WORDS && index + 1 < words.len() {
            candidates.push(index + 1);
        }
    }

    // Subordinate conjunctions: keep everything *before* the conjunction.
    for (index, word) in words.iter().enumerate() {
        if index > HARD_MAX_WORDS {
            break;
        }
        let bare = word
            .trim_matches(|c: char| !c.is_alphanumeric())
            .to_lowercase();
        if CLAUSE_CONJUNCTIONS.contains(&bare.as_str()) && index >= MIN_FRAGMENT_WORDS {
            candidates.push(index);
        }
    }

    if candidates.is_empty() {
        // No seam to cut on. A long bullet is a lesser failure than a fragment
        // that stops mid-phrase and reads as if it were complete.
        return words.to_vec();
    }

    candidates.sort_unstable();
    candidates.dedup();

    let best = candidates
        .iter()
        .rev()
        .find(|count| **count <= SOFT_MAX_WORDS)
        .or_else(|| candidates.first())
        .copied()
        .unwrap_or(words.len());

    words[..best.min(words.len())].to_vec()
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
            assert!(words <= HARD_MAX_WORDS, "too long to glance at: {bullet}");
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

    /// Regression: cutting at a fixed word index produced "We decided to delay
    /// the launch by two" — which reads as a complete statement, is not one, and
    /// drops the entire reason. The sentence must be cut before "because", or
    /// not at all.
    #[test]
    fn never_cuts_mid_phrase_on_a_long_sentence() {
        let bullets = glance_bullets(
            "We decided to delay the launch by two weeks because the onboarding flow was \
             converting at under two percent and shipping it would have burned the launch traffic."
                .to_string(),
            3,
        );
        assert_eq!(bullets.len(), 1, "{bullets:?}");
        assert_eq!(bullets[0], "We decided to delay the launch by two weeks");
    }

    /// Regression: "Turned out a cached response object was holding" cut away the
    /// object of the verb — the entire finding. With no seam before the word
    /// limit, the sentence is kept whole instead.
    #[test]
    fn keeps_a_sentence_whole_when_it_offers_no_seam() {
        let bullets = glance_bullets(
            "Turned out a cached response object was holding references to the entire request \
             context."
                .to_string(),
            3,
        );
        assert_eq!(bullets.len(), 1, "{bullets:?}");
        assert!(
            bullets[0].contains("references to the entire request context"),
            "lost the finding: {bullets:?}"
        );
    }

    /// Regression: a free-standing em-dash was dropped by the word filter, so two
    /// clauses ran together into a 27-word bullet reading "…under heavy load we'd
    /// see the pod restart…".
    #[test]
    fn a_free_standing_dash_is_treated_as_a_clause_break() {
        let bullets = glance_bullets(
            "The worst one was a memory leak in our payment service — we'd see the pod restart \
             right around peak traffic."
                .to_string(),
            3,
        );
        assert_eq!(bullets.len(), 1, "{bullets:?}");
        assert!(
            !bullets[0].contains("load we'd") && !bullets[0].contains("service we'd"),
            "clauses ran together: {bullets:?}"
        );
        assert!(bullets[0].split_whitespace().count() <= HARD_MAX_WORDS);
    }

    /// The load-bearing invariant: a bullet is always a grammatical prefix of a
    /// sentence the answer actually contained, cut at a break the author wrote.
    #[test]
    fn every_bullet_ends_at_a_real_boundary() {
        let sources = [
            ANSWER,
            "I'd focus on retention first.",
            "Three things matter here. First, we cut onboarding friction. Second, pricing \
             converts at 1.2%.",
            "We shipped it on Tuesday, then rolled it back on Wednesday because the error \
             budget was gone.",
        ];
        for source in sources {
            for bullet in glance_bullets(source.to_string(), 5) {
                let last = bullet
                    .split_whitespace()
                    .last()
                    .unwrap()
                    .trim_matches(|c: char| !c.is_alphanumeric())
                    .to_lowercase();
                assert!(
                    !TRAILING_TRIM.contains(&last.as_str()),
                    "ends on a dangling word: {bullet}"
                );
                assert!(
                    bullet.split_whitespace().count() >= MIN_FRAGMENT_WORDS,
                    "too short to mean anything: {bullet}"
                );
            }
        }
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
