use std::collections::HashSet;

/// `checkSessionCoherence`
pub fn check_session_coherence(new_response: &str, previous_responses: &[String]) -> f32 {
    if previous_responses.is_empty() {
        return 0.0;
    }
    let stop_words: HashSet<&str> = [
        "the", "a", "an", "and", "or", "but", "in", "on", "at", "to", "for", "of", "with", "it",
        "is", "i", "my", "was", "are", "be", "have", "had", "do", "did", "that", "this", "we",
        "you", "they", "me", "he", "she", "from", "by", "as", "not", "so", "if", "can",
    ]
    .into_iter()
    .collect();

    let meaningful = |text: &str| -> HashSet<String> {
        text.to_lowercase()
            .split(|c: char| c.is_whitespace())
            .filter(|w| !w.is_empty())
            .filter(|w| w.chars().count() >= 4 && !stop_words.contains(*w))
            .map(|w| w.to_string())
            .collect()
    };

    let new_words = meaningful(new_response);
    if new_words.len() < 8 {
        return 0.0;
    }

    for previous in previous_responses {
        let prev_words = meaningful(previous);
        if prev_words.len() < 8 {
            continue;
        }
        let intersection = new_words.intersection(&prev_words).count();
        let union = new_words.union(&prev_words).count();
        if union == 0 {
            continue;
        }
        let similarity = intersection as f64 / union as f64;
        if similarity > 0.82 {
            return 0.05;
        }
    }
    0.0
}
