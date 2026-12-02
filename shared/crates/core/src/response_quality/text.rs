pub(super) fn is_swift_whitespace_or_newline(c: char) -> bool {
    c.is_whitespace()
}

pub(super) fn trim_ws_nl(s: &str) -> &str {
    s.trim_matches(is_swift_whitespace_or_newline)
}

/// Characters that end a sentence. ASCII `. ! ?` alone read every answer in
/// Japanese, Chinese, Hindi, Bengali, Arabic or Urdu as unfinished (they end in
/// `。` `！` `？` `।` `؟` `۔`), so each was flagged cut off, retried, and
/// ultimately discarded.
pub(crate) fn is_sentence_terminator(c: char) -> bool {
    matches!(
        c,
        '.' | '!' | '?' | '。' | '！' | '？' | '．' | '।' | '॥' | '؟' | '۔'
    )
}

/// A character that belongs inside a word in any script. Rust's `is_alphanumeric`
/// is false for the Indic virama and nukta and for combining accents, so splitting
/// on `!is_alphanumeric` shredded Bengali "প্রশ্ন" into "প", "রশ", "ন".
pub(crate) fn is_word_char(c: char) -> bool {
    c.is_alphanumeric()
        || matches!(
            c,
            '\u{0300}'..='\u{036F}' | '\u{064B}'..='\u{065F}'
            | '\u{0900}'..='\u{0963}' | '\u{0966}'..='\u{0DFF}'
        )
}

/// Han, kana and the Southeast Asian scripts that put no spaces between words.
/// Korean (Hangul) uses spaces and is deliberately absent. Mirrors
/// `SpokenWordCount.isUnspacedScript` in the macOS app.
pub(super) fn is_unspaced_script(c: char) -> bool {
    matches!(
        c as u32,
        0x3040..=0x30FF       // Hiragana, Katakana
            | 0x31F0..=0x31FF // Katakana phonetic extensions
            | 0x3400..=0x4DBF // CJK extension A
            | 0x4E00..=0x9FFF // CJK unified ideographs
            | 0xF900..=0xFAFF // CJK compatibility ideographs
            | 0xFF66..=0xFF9F // Halfwidth katakana
            | 0x20000..=0x2A6DF // CJK extension B
            | 0x0E00..=0x0E7F // Thai
            | 0x0E80..=0x0EFF // Lao
            | 0x1000..=0x109F // Myanmar
            | 0x1780..=0x17FF // Khmer
    )
}

/// Words in `text`, counting unspaced scripts at about two characters a word.
///
/// A whitespace split reads a whole Japanese or Chinese answer as one or two
/// words, so every answer in those languages looked far too short to the length
/// checks, scored zero confidence, failed its retry and was never shown.
/// Whitespace-separated languages count exactly as before (Swift
/// `split(whereSeparator: { $0.isWhitespace })`); this mirrors
/// `SpokenWordCount.count` in the macOS app.
pub(super) fn word_count(text: &str) -> usize {
    let mut total = 0usize;
    for token in text.split(|c: char| c.is_whitespace()).filter(|s| !s.is_empty()) {
        let mut unspaced = 0usize;
        let mut other_letters = false;
        for c in token.chars() {
            if is_unspaced_script(c) {
                unspaced += 1;
            } else if c.is_alphanumeric() {
                other_letters = true;
            }
        }
        if unspaced == 0 {
            total += 1;
        } else {
            total += usize::from(other_letters) + unspaced.div_ceil(2);
        }
    }
    total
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

#[cfg(test)]
mod word_count_tests {
    use super::word_count;

    #[test]
    fn spaced_languages_count_whitespace_separated_words() {
        assert_eq!(word_count("What is your biggest strength"), 5);
        assert_eq!(word_count("Was ist Ihre größte Stärke"), 5);
        assert_eq!(word_count("당신의 가장 큰 강점은 무엇입니까"), 5);
        assert_eq!(word_count(""), 0);
    }

    #[test]
    fn unspaced_languages_are_not_one_word() {
        assert!(word_count("エンジニアとしてのあなたの最大の強みは何ですか") >= 5);
        assert!(word_count("你最大的优势是什么") >= 4);
        assert!(word_count("คุณมีจุดแข็งอะไรบ้าง") >= 3);
        assert_eq!(word_count("好"), 1);
    }

    #[test]
    fn non_ascii_sentence_terminators_end_a_sentence() {
        for c in ['.', '!', '?', '。', '！', '？', '।', '؟', '۔'] {
            assert!(super::is_sentence_terminator(c), "{c}");
        }
        assert!(!super::is_sentence_terminator(','));
        assert!(!super::is_sentence_terminator('、'));
    }

    #[test]
    fn mixed_script_tokens_add_both_parts() {
        assert!(word_count("Swiftでの経験について教えてください") >= 4);
    }
}
