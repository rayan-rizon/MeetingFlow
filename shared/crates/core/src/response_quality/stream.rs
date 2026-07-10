use super::StreamHealth;
use crate::config::AppConfig;
use std::collections::HashSet;

/// Jaccard char-set similarity (lowercased character sets).
pub fn jaccard_char_similarity(a: &str, b: &str) -> f64 {
    let a_chars: HashSet<char> = a.to_lowercase().chars().collect();
    let b_chars: HashSet<char> = b.to_lowercase().chars().collect();
    if a_chars.is_empty() && b_chars.is_empty() {
        return 0.0;
    }
    let union = a_chars.union(&b_chars).count();
    if union == 0 {
        return 0.0;
    }
    a_chars.intersection(&b_chars).count() as f64 / union as f64
}

/// `streamCheckpoint` — repetition (Jaccard windows) + language + off-topic.
/// `detected_partial_language` is the pre-detected dominant language of the
/// partial text (native layer), used only when an expected non-English language
/// is supplied.
pub fn stream_checkpoint(
    partial_text: &str,
    question: &str,
    expected_language: Option<&str>,
    detected_partial_language: Option<&str>,
) -> StreamHealth {
    let chars: Vec<char> = partial_text.chars().collect();
    let length = chars.len();
    if length < 100 {
        return StreamHealth::Healthy;
    }

    let repetition_health = checkpoint_repetition(&chars, length);
    if repetition_health != StreamHealth::Healthy {
        return repetition_health;
    }

    if has_partial_language_mismatch(expected_language, detected_partial_language) {
        return StreamHealth::Degenerate;
    }

    if length >= 150 && has_no_question_grounding(partial_text, question) {
        return StreamHealth::Warning;
    }

    StreamHealth::Healthy
}

fn checkpoint_repetition(chars: &[char], length: usize) -> StreamHealth {
    let threshold = AppConfig::STREAM_REPETITION_THRESHOLD;
    let windows = trailing_windows(chars, 50, 3);
    if windows.len() < 2 {
        return StreamHealth::Healthy;
    }

    let similarity = jaccard_char_similarity(&windows[1], &windows[0]);
    if similarity <= threshold {
        return StreamHealth::Healthy;
    }

    if confirms_three_window_repetition(&windows, length, threshold) {
        return StreamHealth::Degenerate;
    }

    StreamHealth::Warning
}

fn confirms_three_window_repetition(windows: &[String], length: usize, threshold: f64) -> bool {
    length >= 150
        && windows.len() >= 3
        && jaccard_char_similarity(&windows[2], &windows[0]) > threshold
}

fn trailing_windows(chars: &[char], window_size: usize, count: usize) -> Vec<String> {
    let mut windows = Vec::new();
    let mut end = chars.len();

    while windows.len() < count && end > 0 {
        let start = end.saturating_sub(window_size);
        let window: String = chars[start..end].iter().collect();
        if !window.is_empty() {
            windows.push(window);
        }
        end = start;
    }

    windows
}

fn has_partial_language_mismatch(
    expected_language: Option<&str>,
    detected_partial_language: Option<&str>,
) -> bool {
    let Some(expected) = expected_language else {
        return false;
    };
    if expected.is_empty() || expected == "en" {
        return false;
    }

    let Some(detected) = detected_partial_language else {
        return false;
    };

    let detected_code: String = detected.chars().take(2).collect::<String>().to_lowercase();
    let expected_code: String = expected.chars().take(2).collect::<String>().to_lowercase();
    detected_code != expected_code
}

fn has_no_question_grounding(partial_text: &str, question: &str) -> bool {
    let question_lower = question.to_lowercase();
    let question_words: HashSet<&str> = question_lower
        .split(|c: char| c.is_whitespace())
        .filter(|s| !s.is_empty())
        .filter(|w| w.chars().count() > 3)
        .collect();
    if question_words.len() < 3 {
        return false;
    }

    let response_lower = partial_text.to_lowercase();
    question_words
        .iter()
        .filter(|w| response_lower.contains(**w))
        .count()
        == 0
}
