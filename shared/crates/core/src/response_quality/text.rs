pub(super) fn is_swift_whitespace_or_newline(c: char) -> bool {
    c.is_whitespace()
}

pub(super) fn trim_ws_nl(s: &str) -> &str {
    s.trim_matches(is_swift_whitespace_or_newline)
}

/// Swift `split(whereSeparator: { $0.isWhitespace })` word count (no empties).
pub(super) fn word_count(text: &str) -> usize {
    text.split(|c: char| c.is_whitespace())
        .filter(|s| !s.is_empty())
        .count()
}

pub(super) fn words(text: &str) -> Vec<&str> {
    text.split(|c: char| c.is_whitespace())
        .filter(|s| !s.is_empty())
        .collect()
}

/// Trim leading/trailing Unicode punctuation (Swift `.punctuationCharacters`).
pub(super) fn trim_punctuation(s: &str) -> &str {
    s.trim_matches(|c: char| c.is_ascii_punctuation() || unicode_is_punctuation(c))
}

pub(super) fn unicode_is_punctuation(c: char) -> bool {
    // Common non-ASCII punctuation used in responses.
    matches!(
        c,
        '\u{2018}' | '\u{2019}' | '\u{201C}' | '\u{201D}' | '\u{2013}' | '\u{2014}' | '\u{2026}'
    )
}
