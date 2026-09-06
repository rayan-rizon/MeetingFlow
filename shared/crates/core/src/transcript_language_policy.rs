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

#[uniffi::export]
pub fn transcript_script_mismatch(configured_language: String, text: String) -> bool {
    let language = normalize(&configured_language);
    if language.is_empty() || language == "auto" || NON_LATIN.contains(&language.as_str()) {
        return false;
    }
    let mut total = 0;
    let mut latin = 0;
    for c in text.chars().filter(|c| c.is_alphabetic()) {
        total += 1;
        if (c as u32) < 0x0250 {
            latin += 1;
        }
    }
    total > 0 && (latin as f64 / total as f64) < 0.5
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
