//! Alternative-response parsing — splits a multi-answer generation into
//! deduplicated alternatives. Port of `ResponseAlternativeParser.swift`.

const DEFAULT_MINIMUM_LENGTH: usize = 20;

/// Parse and validate alternatives: length-filtered and near-duplicate-free.
/// `minimum_length = 0` uses the default (20 chars).
#[uniffi::export]
pub fn parse_response_alternatives(response: String, minimum_length: u32) -> Vec<String> {
    let minimum_length = if minimum_length == 0 {
        DEFAULT_MINIMUM_LENGTH
    } else {
        minimum_length as usize
    };

    let mut validated: Vec<String> = Vec::new();
    for alternative in parse(&response) {
        if alternative.chars().count() < minimum_length {
            continue;
        }
        let is_duplicate = validated
            .iter()
            .any(|existing| is_near_duplicate(existing, &alternative));
        if !is_duplicate {
            validated.push(alternative);
        }
    }
    validated
}

/// Raw alternative splitting without length filtering or dedup.
#[uniffi::export]
pub fn split_response_alternatives(response: String) -> Vec<String> {
    parse(&response)
}

fn parse(response: &str) -> Vec<String> {
    let separated = dash_separated_alternatives(response);
    if separated.len() >= 2 {
        return separated;
    }

    let legacy = legacy_alternatives(response);
    if !legacy.is_empty() {
        return legacy;
    }

    let trimmed = response.trim();
    if trimmed.is_empty() {
        Vec::new()
    } else {
        vec![trimmed.to_string()]
    }
}

fn dash_separated_alternatives(response: &str) -> Vec<String> {
    let mut saw_separator = false;
    let mut results: Vec<String> = Vec::new();
    let mut current_chunk: Vec<&str> = Vec::new();

    for line in response.split('\n') {
        if line.trim() == "---" {
            saw_separator = true;
            flush_chunk(&mut current_chunk, &mut results);
        } else {
            current_chunk.push(line);
        }
    }
    flush_chunk(&mut current_chunk, &mut results);

    if saw_separator { results } else { Vec::new() }
}

fn legacy_alternatives(response: &str) -> Vec<String> {
    let mut results: Vec<String> = Vec::new();
    let mut current_answer = String::new();

    for line in response.split('\n') {
        let trimmed = line.trim();
        if trimmed.starts_with("A1:") || trimmed.starts_with("A2:") {
            flush_answer(&mut current_answer, &mut results);
            current_answer = trimmed[3..].to_string();
        } else if !current_answer.is_empty() {
            current_answer.push('\n');
            current_answer.push_str(line);
        }
    }
    flush_answer(&mut current_answer, &mut results);
    results
}

fn flush_chunk(chunk: &mut Vec<&str>, results: &mut Vec<String>) {
    let text = chunk.join("\n").trim().to_string();
    if !text.is_empty() {
        results.push(text);
    }
    chunk.clear();
}

fn flush_answer(answer: &mut String, results: &mut Vec<String>) {
    let text = answer.trim().to_string();
    if !text.is_empty() {
        results.push(text);
    }
    answer.clear();
}

/// Words two answers share, relative to all the words either uses.
const WORD_SIMILARITY_LIMIT: f64 = 0.85;
const OVERLAP_LIMIT: f64 = 0.90;

/// Two answers are the same answer when they share their ends (a trailing "!") or
/// nearly all of their words (a phrase reworded in the middle).
fn is_near_duplicate(first: &str, second: &str) -> bool {
    overlap_ratio(first, second) > OVERLAP_LIMIT
        || word_similarity(first, second) > WORD_SIMILARITY_LIMIT
        || containment(first, second) > CONTAINMENT_LIMIT
}

/// Share of the shorter answer's distinct words found in the longer one.
const CONTAINMENT_LIMIT: f64 = 0.92;
/// Below this many distinct words, shared vocabulary says little about copying.
const CONTAINMENT_MIN_WORDS: usize = 20;

/// A delivered answer is cut to its length budget at a sentence boundary, so it can
/// be the first half of an alternative that repeats it in full; Jaccard similarity
/// then falls to about one half and the copy was offered as a new answer.
fn containment(first: &str, second: &str) -> f64 {
    let (a, b) = (word_set(first), word_set(second));
    let (small, large) = if a.len() <= b.len() { (&a, &b) } else { (&b, &a) };
    if small.len() < CONTAINMENT_MIN_WORDS {
        return 0.0;
    }
    small.intersection(large).count() as f64 / small.len() as f64
}

fn word_set(text: &str) -> std::collections::HashSet<String> {
    text.split(|c: char| !crate::response_quality::is_word_char(c) && c != '\'')
        .filter(|word| !word.is_empty())
        .map(str::to_lowercase)
        .collect()
}

/// Jaccard similarity of the two answers' distinct words.
fn word_similarity(first: &str, second: &str) -> f64 {
    let (a, b) = (word_set(first), word_set(second));
    let union = a.union(&b).count();
    if union == 0 {
        return 0.0;
    }
    a.intersection(&b).count() as f64 / union as f64
}

/// Prefix+suffix overlap relative to the longer string (Swift parity).
fn overlap_ratio(first: &str, second: &str) -> f64 {
    let first_chars: Vec<char> = first.chars().collect();
    let second_chars: Vec<char> = second.chars().collect();
    let shorter = first_chars.len().min(second_chars.len());
    let longer = first_chars.len().max(second_chars.len());
    if longer == 0 {
        return 1.0;
    }

    let common_prefix = first_chars
        .iter()
        .zip(second_chars.iter())
        .take_while(|(a, b)| a == b)
        .count();
    let common_suffix = first_chars
        .iter()
        .rev()
        .zip(second_chars.iter().rev())
        .take_while(|(a, b)| a == b)
        .count();
    let overlap = (common_prefix + common_suffix).min(shorter);
    overlap as f64 / longer as f64
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn splits_dash_separated_alternatives() {
        let response = "First full answer with enough length here.\n---\nSecond full answer with enough length here too.";
        let alternatives = parse_response_alternatives(response.to_string(), 0);
        assert_eq!(alternatives.len(), 2);
        assert!(alternatives[0].starts_with("First"));
    }

    #[test]
    fn parses_legacy_a1_a2_format() {
        let response = "A1: The first alternative answer with plenty of words.\nA2: The second alternative answer with plenty of words.";
        let alternatives = parse_response_alternatives(response.to_string(), 0);
        assert_eq!(alternatives.len(), 2);
        assert!(alternatives[1].starts_with("The second"));
    }

    #[test]
    fn single_response_falls_through_whole() {
        let response = "Just one plain answer that is long enough to pass validation.";
        let alternatives = parse_response_alternatives(response.to_string(), 0);
        assert_eq!(alternatives.len(), 1);
    }

    #[test]
    fn near_duplicates_are_removed() {
        let base = "This is a fairly long answer about distributed systems and rate limiting.";
        let response = format!("{base}\n---\n{base}!");
        let alternatives = parse_response_alternatives(response, 0);
        assert_eq!(alternatives.len(), 1);
    }

    #[test]
    fn a_copy_reworded_in_the_middle_is_a_duplicate() {
        // Prefix+suffix overlap only sees edits at the ends; two changed phrases in the
        // middle of a long answer left a copy that was "different" by that measure.
        let base = "When a deploy starts failing health checks, my first move is to stop the rollout immediately so that no more machines receive the bad version. I would then roll back the failed batch to the last known good version, because restoring service matters more than finding the cause while errors are served. Afterwards I would write a short blameless review covering what failed and how we noticed.";
        let reworded = base
            .replace("stop the rollout immediately", "pause the rollout straight away")
            .replace("Afterwards I would write", "Later I would write");
        assert_ne!(base, reworded);
        let alternatives = parse_response_alternatives(format!("{base}\n---\n{reworded}"), 0);
        assert_eq!(alternatives.len(), 1);
    }

    #[test]
    fn a_full_copy_of_a_trimmed_primary_is_a_duplicate() {
        let full = "When a deploy fails health checks I stop the rollout at once and roll back to the last good version. Then I check the error rate, the latency and the logs from the new pods to find what changed. Afterwards I write a short incident note with the cause, the fix and the follow up actions for the team.";
        let trimmed = "When a deploy fails health checks I stop the rollout at once and roll back to the last good version. Then I check the error rate, the latency and the logs from the new pods to find what changed.";
        assert!(is_near_duplicate(trimmed, full));
        let other = "I would make this situation boring by automating the rollback: health checks gate every stage, a failed gate reverts automatically, and alerts page the owner with the diff that shipped so nobody has to decide under pressure.";
        assert!(!is_near_duplicate(trimmed, other));
    }

    #[test]
    fn a_different_angle_on_the_same_topic_is_kept() {
        let first = "When a deploy starts failing health checks, my first move is to stop the rollout so that no more machines receive the bad version, then roll back the failed batch and tell the team what I see in the on-call channel.";
        let second = "I try to make this situation boring before it happens, so the pipeline pauses itself, shifts no more traffic and returns to the previous release without waiting for anyone to notice a red dashboard.";
        let alternatives = parse_response_alternatives(format!("{first}\n---\n{second}"), 0);
        assert_eq!(alternatives.len(), 2);
    }

    #[test]
    fn short_alternatives_are_dropped() {
        let response = "tiny\n---\nAnother sufficiently long alternative answer to keep here.";
        let alternatives = parse_response_alternatives(response.to_string(), 0);
        assert_eq!(alternatives.len(), 1);
    }

    #[test]
    fn empty_response_yields_nothing() {
        assert!(parse_response_alternatives("   ".to_string(), 0).is_empty());
    }
}
