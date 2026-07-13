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
            .any(|existing| overlap_ratio(existing, &alternative) > 0.90);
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
