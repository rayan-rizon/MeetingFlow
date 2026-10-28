//! Whether a question-shaped turn may be for someone else, or a repeat.
//!
//! The apps answer an obvious question locally, without asking the Jev route
//! model. Two kinds of question must not take that shortcut:
//!
//! - one put to someone else by name ("Raj, can you tell support?"). In team
//!   meetings and lectures people are called on by name, and answering every
//!   one of them drafts replies for the listener's colleagues;
//! - one that restates the request the copilot just answered, which would
//!   otherwise be answered twice.
//!
//! Neither is decided here. These turns are handed to Jev, which receives the
//! listener's name and the last answered request (ai-proxy/turn-addressing.ts,
//! the server-side twin of this module; keep the two in step).

/// Sentence openers one edit away from a short name ("And" / Andy, "All" / Ali).
const NOT_A_NAME: &[&str] = &[
    "and", "all", "but", "the", "how", "why", "what", "who", "can", "could", "okay", "yes",
    "yeah", "right", "great", "good", "thanks", "now", "well", "also", "then", "that", "this",
    "just", "even", "ever", "over", "alright", "before", "after", "one", "let's", "hey",
    "morning", "any", "are", "did", "does", "will", "would", "sorry", "sure", "so",
];

/// Capitalized words that open a clause with a comma but are not names.
const NOT_A_VOCATIVE: &[&str] = &[
    "yep", "no", "nope", "ok", "cool", "nice", "perfect", "awesome", "excellent", "first",
    "second", "third", "hmm", "um", "uh", "oh", "ah", "like", "hi", "hello", "please",
    "interesting", "today", "tomorrow", "yesterday", "instead", "otherwise", "meanwhile",
    "again", "anyway", "however", "sir", "madam", "ma'am", "guys", "everyone", "everybody",
    "folks", "team", "fine", "wow", "there", "actually", "honestly", "basically", "monday",
    "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "january", "february",
    "march", "april", "may", "june", "july", "august", "september", "october", "november",
    "december", "mister", "doctor", "professor",
];

/// Words that may introduce a name followed by a comma ("Thanks Raj, …").
const NAME_LEADS: &[&str] = &[
    "thanks", "thank", "you", "okay", "so", "and", "hi", "hey", "well", "now", "alright",
    "right", "great",
];

/// Share of the turn's words that must appear in the last answered request for
/// the turn to count as a restatement of it.
const RESTATEMENT_CONTAINMENT: f64 = 0.8;
const RESTATEMENT_MIN_WORDS: usize = 4;

/// Whether this turn should be decided by Jev instead of answered locally:
/// it calls on someone other than the listener by name, or restates the last
/// answered request.
#[uniffi::export]
pub fn turn_needs_addressing_review(text: String, user_full_name: String, last_answered: String) -> bool {
    addresses_someone_else(&text, &user_full_name) || restates(&text, &last_answered)
}

/// The turn calls on someone by name, and not (also) on the listener. With no
/// name known, any name counts: Jev decides.
pub fn addresses_someone_else(text: &str, user_full_name: &str) -> bool {
    let addressed = addressed_names(text);
    if addressed.is_empty() {
        return false;
    }
    match first_name(user_full_name) {
        None => true,
        Some(name) => !addressed.iter().any(|word| sounds_like_name(word, &name)),
    }
}

pub fn restates(text: &str, last_answered: &str) -> bool {
    let words = words_of(text);
    if words.len() < RESTATEMENT_MIN_WORDS {
        return false;
    }
    let previous: std::collections::HashSet<String> = words_of(last_answered).into_iter().collect();
    if previous.is_empty() {
        return false;
    }
    let hits = words.iter().filter(|w| previous.contains(*w)).count();
    hits as f64 / words.len() as f64 >= RESTATEMENT_CONTAINMENT
}

fn words_of(text: &str) -> Vec<String> {
    text.to_lowercase()
        .split(|c: char| !(c.is_alphanumeric() || c == '\''))
        .filter(|w| !w.is_empty())
        .map(str::to_string)
        .collect()
}

fn first_name(raw: &str) -> Option<String> {
    let first = raw.split_whitespace().next()?;
    let clean: String = first
        .chars()
        .filter(|c| c.is_alphabetic() || matches!(c, '\'' | '’' | '-') || is_mark(*c))
        .take(30)
        .collect();
    (clean.chars().filter(|c| c.is_alphabetic()).count() >= 2).then_some(clean)
}

fn is_mark(c: char) -> bool {
    let code = c as u32;
    matches!(code, 0x0300..=0x036F | 0x0900..=0x0DFF)
}

/// Is `word` the listener's name as speech-to-text might spell it: exact, one
/// edit away (two for names of six letters or more), or a short or long form?
pub fn sounds_like_name(word: &str, name: &str) -> bool {
    let low: Vec<char> = word.trim_end_matches(['\'', '’', '-']).to_lowercase().chars().collect();
    let want: Vec<char> = name.to_lowercase().chars().collect();
    if low == want {
        return true;
    }
    let low_text: String = low.iter().collect();
    if low.len() < 3 || NOT_A_NAME.contains(&low_text.as_str()) {
        return false;
    }
    let shorter = low.len().min(want.len());
    let affix = shorter >= 3 && (low.starts_with(&want) || want.starts_with(&low));
    let allowed = if low.len().max(want.len()) >= 6 { 2 } else { 1 };
    affix || edit_distance(&low, &want) <= allowed
}

/// Optimal string alignment distance (Levenshtein plus adjacent swaps).
fn edit_distance(a: &[char], b: &[char]) -> usize {
    let mut d = vec![vec![0usize; b.len() + 1]; a.len() + 1];
    for (i, row) in d.iter_mut().enumerate() {
        row[0] = i;
    }
    for j in 0..=b.len() {
        d[0][j] = j;
    }
    for i in 1..=a.len() {
        for j in 1..=b.len() {
            let cost = usize::from(a[i - 1] != b[j - 1]);
            d[i][j] = (d[i - 1][j] + 1).min(d[i][j - 1] + 1).min(d[i - 1][j - 1] + cost);
            if i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] {
                d[i][j] = d[i][j].min(d[i - 2][j - 2] + 1);
            }
        }
    }
    d[a.len()][b.len()]
}

/// Names the text calls on someone by: a capitalized word directly followed by
/// a comma, at the start of the text, after clause punctuation, or after a
/// greeting or thanks — "Raj, can you…", "Before we finish, Alex, can you…",
/// "Thanks Raj, can you…".
pub fn addressed_names(text: &str) -> Vec<String> {
    let tokens: Vec<&str> = text.split_whitespace().collect();
    let mut out: Vec<String> = Vec::new();
    for (index, raw) in tokens.iter().enumerate() {
        let Some(word) = raw.strip_suffix(',') else { continue };
        let mut chars = word.chars();
        let Some(first) = chars.next() else { continue };
        if !first.is_uppercase()
            || word.chars().count() < 3
            || !word.chars().all(|c| c.is_alphabetic() || matches!(c, '\'' | '’' | '-') || is_mark(c))
        {
            continue;
        }
        let lower = word.to_lowercase();
        if NOT_A_NAME.contains(&lower.as_str()) || NOT_A_VOCATIVE.contains(&lower.as_str()) || lower.ends_with("ly") {
            continue;
        }
        let opens_clause = index == 0 || {
            let previous = tokens[index - 1];
            previous.ends_with(['.', '?', '!', ',', ';', ':'])
                || NAME_LEADS.contains(&previous.trim_end_matches(',').to_lowercase().as_str())
        };
        if opens_clause && !out.iter().any(|w| w == word) {
            out.push(word.to_string());
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn review(text: &str, name: &str, last: &str) -> bool {
        turn_needs_addressing_review(text.into(), name.into(), last.into())
    }

    #[test]
    fn names_a_turn_calls_on_someone_by() {
        assert_eq!(addressed_names("Raj, can you tell support?"), vec!["Raj"]);
        assert_eq!(addressed_names("Before we finish, Alex, can you share the numbers?"), vec!["Alex"]);
        assert_eq!(addressed_names("Thanks Priya, and Rayan, what do you think?"), vec!["Priya", "Rayan"]);
        assert!(addressed_names("Okay, so, Actually, tell me about yourself.").is_empty());
        assert!(addressed_names("Honestly, Monday, we ship.").is_empty());
        assert!(addressed_names("How would you design a cache?").is_empty());
        // A capitalized word mid-clause is not a vocative.
        assert!(addressed_names("We moved to Postgres, then Redis.").is_empty());
    }

    #[test]
    fn spellings_of_the_listeners_name_count_as_the_listener() {
        assert!(sounds_like_name("Ryan", "Rayan"));
        assert!(sounds_like_name("Ray", "Rayan"));
        assert!(sounds_like_name("Kevin", "Evin"));
        assert!(!sounds_like_name("Raj", "Rayan"));
        assert!(!sounds_like_name("And", "Ali"));
    }

    #[test]
    fn a_question_for_someone_else_goes_to_review() {
        assert!(review("Raj, how is the migration going?", "Rayan Rizon", ""));
        assert!(!review("Ryan, how is the migration going?", "Rayan Rizon", ""));
        assert!(!review("Thanks Raj, and Rayan, what do you think?", "Rayan", ""));
        assert!(!review("How is the migration going?", "Rayan", ""));
        // Name unknown: let Jev decide.
        assert!(review("Raj, how is the migration going?", "", ""));
    }

    #[test]
    fn a_restatement_of_the_last_answer_goes_to_review() {
        let last = "Why did you choose Postgres over MongoDB for the ledger?";
        assert!(review("So why did you choose Postgres for the ledger?", "", last));
        assert!(!review("How would you shard the ledger across regions?", "", last));
        // Too short to call a restatement.
        assert!(!review("Why Postgres?", "", last));
        assert!(!review("Why did you choose Postgres for the ledger?", "", ""));
    }
}
