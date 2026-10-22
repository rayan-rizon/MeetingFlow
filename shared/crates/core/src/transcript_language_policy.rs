//! Language and model compatibility from macOS TranscriptLanguagePolicy and
//! WhisperModelResolver. Explicit auto detection is distinct from invalid input.

const LANGUAGES: &[(&str, &str)] = &[
    ("en", "english"),
    ("es", "spanish"),
    ("fr", "french"),
    ("de", "german"),
    ("ja", "japanese"),
    ("zh", "chinese (simplified)"),
    ("hi", "hindi"),
    ("pt", "portuguese"),
    ("ar", "arabic"),
    ("ko", "korean"),
    ("it", "italian"),
    ("nl", "dutch"),
    ("ru", "russian"),
    ("tr", "turkish"),
    ("pl", "polish"),
    ("sv", "swedish"),
    ("da", "danish"),
    ("no", "norwegian"),
    ("fi", "finnish"),
    ("bn", "bengali"),
];
const NON_LATIN: &[&str] = &["zh", "ja", "ko", "ru", "ar", "hi", "bn"];

/// An invalid preference must never silently opt a microphone into cloud STT.
#[uniffi::export]
pub fn transcription_uses_cloud(routing_mode: String, is_interviewer: bool) -> bool {
    match routing_mode.as_str() {
        "cloud_quality" => true,
        "local_privacy" => false,
        _ => is_interviewer, // macOS default: Smart Saver
    }
}

fn normalize(value: &str) -> String {
    let lower = value.trim().to_lowercase();
    if matches!(lower.as_str(), "auto" | "auto-detect" | "auto (detect)") {
        return "auto".into();
    }
    if let Some((code, _)) = LANGUAGES
        .iter()
        .find(|(_, name)| lower == *name || lower == format!("{name} (recommended)"))
    {
        return (*code).into();
    }
    lower.split(['-', '_']).next().unwrap_or("").into()
}

#[uniffi::export]
pub fn meeting_audio_language_code(saved_value: String) -> String {
    let normalized = normalize(&saved_value);
    if normalized == "auto" || LANGUAGES.iter().any(|(code, _)| *code == normalized) {
        normalized
    } else {
        "en".into()
    }
}

#[uniffi::export]
pub fn compatible_whisper_model(selected_model: String, language: String) -> String {
    let language = meeting_audio_language_code(language);
    let selected = selected_model.trim().to_lowercase();
    let selected = if [
        "tiny.en",
        "base.en",
        "base",
        "small",
        "distil-small.en",
        "distil-large-v3",
    ]
    .contains(&selected.as_str())
    {
        selected.as_str()
    } else {
        "base.en"
    };
    if language == "auto" && selected.ends_with(".en") {
        return "base".into();
    }
    if NON_LATIN.contains(&language.as_str()) {
        return "distil-large-v3".into();
    }
    if language != "en" && selected.ends_with(".en") {
        return if selected == "tiny.en" {
            "base"
        } else {
            "small"
        }
        .into();
    }
    selected.into()
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum TranscriptLanguageDecision {
    Accept,
    Translate,
    Reject,
}

/// Unicode blocks each non-Latin meeting language is written in. Mirrors
/// macOS `TranscriptLanguagePolicy.expectedScript`.
fn expected_script(language: &str) -> Option<&'static [(u32, u32)]> {
    Some(match language {
        "bn" => &[(0x0980, 0x09FF)],
        "hi" => &[(0x0900, 0x097F), (0xA8E0, 0xA8FF)],
        "ar" => &[(0x0600, 0x06FF), (0x0750, 0x077F), (0x08A0, 0x08FF), (0xFB50, 0xFDFF), (0xFE70, 0xFEFF)],
        "ru" => &[(0x0400, 0x052F)],
        "ko" => &[(0x1100, 0x11FF), (0x3130, 0x318F), (0xAC00, 0xD7AF), (0x4E00, 0x9FFF)],
        "zh" => &[(0x3400, 0x4DBF), (0x4E00, 0x9FFF), (0xF900, 0xFAFF), (0x20000, 0x2A6DF)],
        "ja" => &[(0x3040, 0x30FF), (0x31F0, 0x31FF), (0xFF66, 0xFF9F), (0x3400, 0x4DBF), (0x4E00, 0x9FFF), (0xF900, 0xFAFF)],
        _ => return None,
    })
}

// A Latin-script meeting rejects mostly non-Latin text. A non-Latin meeting
// rejects text mostly in a *different* non-Latin script: the large local
// Whisper model wrote Bangla heard through the speakers in Devanagari. Latin
// text in a non-Latin meeting stays: it is usually English said mid-sentence.
// (A plain comment: a doc comment changes the UniFFI checksum, which the
// checked-in Windows C# bindings verify at startup.)
#[uniffi::export]
pub fn transcript_script_mismatch(configured_language: String, text: String) -> bool {
    let language = normalize(&configured_language);
    if language.is_empty() || language == "auto" {
        return false;
    }
    let letters: Vec<u32> = text.chars().filter(|c| c.is_alphabetic()).map(|c| c as u32).collect();
    if letters.is_empty() {
        return false;
    }
    let total = letters.len() as f64;
    match expected_script(&language) {
        None => {
            let latin = letters.iter().filter(|&&c| c < 0x0250).count();
            (latin as f64 / total) < 0.5
        }
        Some(blocks) => {
            let foreign = letters
                .iter()
                .filter(|&&c| c >= 0x0250 && !blocks.iter().any(|&(lo, hi)| (lo..=hi).contains(&c)))
                .count();
            (foreign as f64 / total) > 0.5
        }
    }
}

#[uniffi::export]
pub fn decide_transcript_language(
    configured_language: String,
    result_language: String,
    text: String,
    pinned_local: bool,
    has_pinned_alternative: bool,
) -> TranscriptLanguageDecision {
    use TranscriptLanguageDecision::*;
    let configured = normalize(&configured_language);
    let reported = normalize(&result_language);
    if configured == "auto" {
        return Accept;
    }
    if transcript_script_mismatch(configured.clone(), text) {
        return if !pinned_local && configured == "en" {
            Translate
        } else {
            Reject
        };
    }
    if reported.is_empty() || configured.is_empty() || reported == configured {
        return Accept;
    }
    if configured == "en" {
        Translate
    } else if has_pinned_alternative {
        Reject
    } else {
        Accept
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn privacy_and_smart_saver_never_upload_local_microphone_audio() {
        for mode in ["local_privacy", "smart_saver", "invalid"] {
            assert!(!transcription_uses_cloud(mode.into(), false));
        }
        assert!(!transcription_uses_cloud("local_privacy".into(), true));
        assert!(transcription_uses_cloud("smart_saver".into(), true));
        assert!(transcription_uses_cloud("cloud_quality".into(), false));
    }
    #[test]
    fn explicit_auto_and_invalid_preferences_are_distinct() {
        for input in ["Auto-detect", "Auto (Detect)", "Auto", "auto"] {
            assert_eq!(meeting_audio_language_code(input.into()), "auto");
            assert_eq!(
                compatible_whisper_model("base.en".into(), input.into()),
                "base"
            );
        }
        assert_eq!(meeting_audio_language_code("garbage".into()), "en");
        assert_eq!(meeting_audio_language_code("EN_gb".into()), "en");
    }
    #[test]
    fn non_english_languages_cannot_use_english_only_models() {
        assert_eq!(
            compatible_whisper_model("base.en".into(), "Spanish".into()),
            "small"
        );
        assert_eq!(
            compatible_whisper_model("tiny.en".into(), "fr".into()),
            "base"
        );
        assert_eq!(
            compatible_whisper_model("base.en".into(), "bn".into()),
            "distil-large-v3"
        );
        assert_eq!(
            compatible_whisper_model("small".into(), "auto".into()),
            "small"
        );
    }
    #[test]
    fn a_non_latin_meeting_rejects_another_non_latin_script_but_keeps_english() {
        assert!(transcript_script_mismatch("bn".into(), "आपी आज के बाचारे जाबो".into()));
        assert!(transcript_script_mismatch("ko".into(), "ほこりに思っているプロジェクト".into()));
        assert!(!transcript_script_mismatch("bn".into(), "আপনি কি বলতে পারেন".into()));
        assert!(!transcript_script_mismatch("ja".into(), "誇りに思っているプロジェクト".into()));
        assert!(!transcript_script_mismatch("hi".into(), "we used Kubernetes".into()));
        assert!(transcript_script_mismatch("en".into(), "আপনি কি বলতে পারেন".into()));
    }

    #[test]
    fn script_and_origin_override_reported_language() {
        use TranscriptLanguageDecision::*;
        for (configured, reported, text, pinned, fallback, expected) in [
            ("en", "en", "谢谢大家", true, false, Reject),
            ("en", "zh", "谢谢大家", false, false, Translate),
            ("auto", "zh", "谢谢大家", true, false, Accept),
            ("en", "Spanish", "hola mundo", false, true, Translate),
            ("fr", "es", "hola mundo", false, true, Reject),
            ("fr", "es", "hola mundo", false, false, Accept),
            ("en", "", "hello world", false, false, Accept),
        ] {
            assert_eq!(
                decide_transcript_language(
                    configured.into(),
                    reported.into(),
                    text.into(),
                    pinned,
                    fallback
                ),
                expected
            );
        }
    }
}
