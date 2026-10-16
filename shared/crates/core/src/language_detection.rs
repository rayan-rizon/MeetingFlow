//! Offline spoken-language identification. Script majority handles distinct
//! scripts; statistical language models distinguish the supported Latin languages.
//! A single shared word ("de", "do", "a") must never decide a whole transcript.

use lingua::{Language, LanguageDetector, LanguageDetectorBuilder};
use once_cell::sync::Lazy;

static LATIN_DETECTOR: Lazy<LanguageDetector> = Lazy::new(|| {
    use Language::*;
    LanguageDetectorBuilder::from_languages(&[
        English, Spanish, French, German, Portuguese, Italian, Dutch, Turkish, Polish, Swedish,
        Danish, Bokmal, Nynorsk, Finnish,
    ])
    .with_minimum_relative_distance(0.1)
    .build()
});

fn identify(text: &str) -> Option<String> {
    let mut scripts = [0usize; 8]; // kana, Han, Hangul, Arabic, Devanagari, Bengali, Cyrillic, Thai
    let mut letters = 0;
    let mut latin = 0;
    for c in text.chars().filter(|c| c.is_alphabetic()) {
        letters += 1;
        match c as u32 {
            0x3040..=0x30ff | 0x31f0..=0x31ff | 0xff66..=0xff9f => scripts[0] += 1,
            0x3400..=0x4dbf | 0x4e00..=0x9fff | 0xf900..=0xfaff | 0x20000..=0x2a6df => {
                scripts[1] += 1
            }
            0xac00..=0xd7af | 0x1100..=0x11ff => scripts[2] += 1,
            0x0600..=0x06ff => scripts[3] += 1,
            0x0900..=0x097f => scripts[4] += 1,
            0x0980..=0x09ff => scripts[5] += 1,
            0x0400..=0x04ff => scripts[6] += 1,
            0x0e00..=0x0e7f => scripts[7] += 1,
            0x0000..=0x024f | 0x1e00..=0x1eff => latin += 1,
            _ => {}
        }
    }
    // Kana disambiguates Japanese even when most of the sentence is kanji.
    let japanese = scripts[0] > 0;
    let cjk = scripts[0] + scripts[1];
    for (code, count) in [
        (if japanese { "ja" } else { "zh" }, cjk),
        ("ko", scripts[2]),
        ("ar", scripts[3]),
        ("hi", scripts[4]),
        ("bn", scripts[5]),
        ("ru", scripts[6]),
        ("th", scripts[7]),
    ] {
        if count >= 2 && count * 2 > letters {
            return Some(code.into());
        }
    }
    // Short acknowledgements and isolated technical names are not language switches.
    if letters < 12 || latin * 2 <= letters {
        return None;
    }
    LATIN_DETECTOR
        .detect_language_of(text)
        .map(|language| match language {
            Language::Bokmal | Language::Nynorsk => "no".into(),
            _ => language.iso_code_639_1().to_string().to_lowercase(),
        })
}

/// Legacy entry point, defaulting to English for unidentifiable snippets.
#[uniffi::export]
pub fn detect_language(text: String) -> String {
    identify(&text).unwrap_or_else(|| "en".into())
}

/// Streaming turns preserve the configured language when the evidence is weak.
#[uniffi::export]
pub fn detect_spoken_language(text: String, fallback: String) -> String {
    identify(&text)
        .filter(|code| code != "th")
        .unwrap_or_else(|| {
            let code = crate::transcript_language_policy::meeting_audio_language_code(fallback);
            if code == "auto" {
                "en".into()
            } else {
                code
            }
        })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn all_twenty_supported_languages() {
        let samples: Vec<serde_json::Value> =
            serde_json::from_str(include_str!("../../../test-fixtures/languages.json")).unwrap();
        let mut failures = Vec::new();
        for sample in samples {
            for field in ["question", "followUp"] {
                let text = sample[field].as_str().unwrap();
                let expected = sample["code"].as_str().unwrap();
                let actual = detect(text);
                if actual != expected {
                    failures.push(format!("{expected} -> {actual}: {text}"));
                }
                for fallback in ["auto", "en", "de", "bn"] {
                    let actual = detect_spoken_language(text.into(), fallback.into());
                    if actual != expected {
                        failures.push(format!(
                            "{expected} -> {actual}, fallback={fallback}: {text}"
                        ));
                    }
                }
            }
        }
        assert!(failures.is_empty(), "{}", failures.join("\n"));
    }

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
        assert_eq!(
            detect("tell me about your experience with distributed systems"),
            "en"
        );
        assert_eq!(detect(""), "en");
        assert_eq!(detect("   "), "en");
    }

    #[test]
    fn kana_identifies_japanese_before_han() {
        // Japanese routinely mixes Han and kana.
        assert_eq!(detect("日本語のテスト"), "ja");
    }

    #[test]
    fn weak_evidence_keeps_the_meeting_language() {
        for text in ["", "Yes", "Okay, thanks", "API", "123?!", "a", "do", "de"] {
            assert_eq!(
                detect_spoken_language(text.into(), "de".into()),
                "de",
                "{text}"
            );
            assert_eq!(
                detect_spoken_language(text.into(), "auto".into()),
                "en",
                "{text}"
            );
        }
        assert_eq!(detect_spoken_language("Yes".into(), "fr-CA".into()), "fr");
    }

    #[test]
    fn foreign_script_in_a_technical_name_does_not_override_english() {
        assert_eq!(
            detect("How should we integrate the 東京 API with our existing software?"),
            "en"
        );
        assert_eq!(
            detect("What should I do when a client asks for a release date?"),
            "en"
        );
        assert_eq!(
            detect("We need to discuss the migration and the release plan."),
            "en"
        );
    }
}
