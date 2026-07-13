//! Heuristic language detection for transcription routing.
//!
//! Port of the Windows-only `LanguageDetectionService.cs` — macOS gains this
//! via the shared core. Script detection first (CJK, Arabic, Devanagari,
//! Bengali, Cyrillic, Thai), then Latin-script stop-word heuristics, falling
//! back to "en". Match order is significant and mirrors the original.

use once_cell::sync::Lazy;
use regex::Regex;

struct LanguageRule {
    code: &'static str,
    pattern: &'static str,
}

const SCRIPT_RULES: [LanguageRule; 8] = [
    LanguageRule { code: "zh", pattern: r"[\u{4e00}-\u{9fff}]" },
    LanguageRule { code: "ja", pattern: r"[\u{3040}-\u{309f}\u{30a0}-\u{30ff}]" },
    LanguageRule { code: "ko", pattern: r"[\u{ac00}-\u{d7af}]" },
    LanguageRule { code: "ar", pattern: r"[\u{0600}-\u{06ff}]" },
    LanguageRule { code: "hi", pattern: r"[\u{0900}-\u{097f}]" },
    LanguageRule { code: "bn", pattern: r"[\u{0980}-\u{09ff}]" },
    LanguageRule { code: "ru", pattern: r"[\u{0400}-\u{04ff}]" },
    LanguageRule { code: "th", pattern: r"[\u{0e00}-\u{0e7f}]" },
];

const LATIN_RULES: [LanguageRule; 8] = [
    LanguageRule { code: "de", pattern: r"(?i)\b(der|die|das|und|ist|ein|nicht)\b" },
    LanguageRule { code: "fr", pattern: r"(?i)\b(le|la|les|de|des|est|et|un|une)\b" },
    LanguageRule { code: "es", pattern: r"(?i)\b(el|la|los|las|de|es|en|un|una)\b" },
    LanguageRule { code: "it", pattern: r"(?i)\b(il|la|di|che|è|un|una|non)\b" },
    LanguageRule { code: "pt", pattern: r"(?i)\b(o|a|de|do|da|em|um|uma|não)\b" },
    LanguageRule { code: "sv", pattern: r"(?i)\b(en|ett|det|är|och|av|för)\b" },
    LanguageRule { code: "nl", pattern: r"(?i)\b(het|de|een|van|en|is|dat)\b" },
    LanguageRule { code: "tr", pattern: r"(?i)\b(ve|bir|bu|ile|da|de|için)\b" },
];

static COMPILED_RULES: Lazy<Vec<(&'static str, Regex)>> = Lazy::new(|| {
    SCRIPT_RULES
        .iter()
        .chain(LATIN_RULES.iter())
        .map(|rule| {
            (
                rule.code,
                Regex::new(rule.pattern).expect("static language regex"),
            )
        })
        .collect()
});

/// Detect the language of a transcript snippet. Returns a two-letter code,
/// defaulting to "en".
#[uniffi::export]
pub fn detect_language(text: String) -> String {
    if text.trim().is_empty() {
        return "en".to_string();
    }
    for (code, regex) in COMPILED_RULES.iter() {
        if regex.is_match(&text) {
            return (*code).to_string();
        }
    }
    "en".to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn detect(text: &str) -> String {
        detect_language(text.to_string())
    }

    #[test]
    fn detects_scripts() {
        assert_eq!(detect("你好世界"), "zh");
        assert_eq!(detect("こんにちは"), "ja");
        assert_eq!(detect("안녕하세요"), "ko");
        assert_eq!(detect("مرحبا بالعالم"), "ar");
        assert_eq!(detect("नमस्ते दुनिया"), "hi");
        assert_eq!(detect("হ্যালো বিশ্ব"), "bn");
        assert_eq!(detect("Привет мир"), "ru");
        assert_eq!(detect("สวัสดีครับ"), "th");
    }

    #[test]
    fn detects_latin_languages() {
        assert_eq!(detect("Der Hund ist nicht hier und das Wetter"), "de");
        assert_eq!(detect("veuillez trouver les documents est ici"), "fr");
        assert_eq!(detect("quiero hablar los problemas es importante"), "es");
    }

    #[test]
    fn plain_english_defaults_to_en() {
        assert_eq!(detect("tell me about your experience with distributed systems"), "en");
        assert_eq!(detect(""), "en");
        assert_eq!(detect("   "), "en");
    }

    #[test]
    fn kanji_wins_over_kana_ordering() {
        // Mixed CJK: Han range checked first — matches original C# ordering.
        assert_eq!(detect("日本語のテスト"), "zh");
    }
}
