//! Transcript post-processing — Whisper hallucination filtering, technical-term
//! casing, and technical-topic detection. Port of the pure parts of
//! `STTService+TranscriptPostProcessing.swift`; engine selection and logging
//! stay platform-side.

use crate::models::UserProfile;
use once_cell::sync::Lazy;
use regex::Regex;
use std::collections::HashSet;

const HALLUCINATION_BLOCKLIST: [&str; 12] = [
    "thanks for watching",
    "thanks for listening",
    "please subscribe",
    "subtitles by",
    "subscribe",
    "the end",
    "silence",
    "thank you for watching",
    "see you next time",
    "like and subscribe",
    "music",
    "applause",
];
const EXTRA_HALLUCINATIONS: [&str; 1] = ["subtitles by the amara.org community"];

/// True when the transcript is a known Whisper hallucination artifact
/// (English-only heuristic — mirrors the platform behaviour).
#[uniffi::export]
pub fn is_blocked_whisper_hallucination(text: String, user_lang_code: String) -> bool {
    if user_lang_code != "en" {
        return false;
    }
    let stripped = text.to_lowercase().replace(['.', ','], "").trim().to_string();
    HALLUCINATION_BLOCKLIST.contains(&stripped.as_str())
        || EXTRA_HALLUCINATIONS.contains(&stripped.as_str())
}

const TECHNICAL_KEYWORDS: [&str; 15] = [
    "api", "sdk", "algorithm", "latency", "database", "swiftui", "whisper", "openai", "gemini",
    "screencapturekit", "xcode", "architecture", "microservice", "cache", "protocol",
];

/// Keyword-based technical-topic detection (platforms combine this with the
/// shared question classifier's category).
#[uniffi::export]
pub fn transcript_mentions_technical_terms(text: String) -> bool {
    let lower = text.to_lowercase();
    TECHNICAL_KEYWORDS.iter().any(|k| lower.contains(k))
}

const BASE_LEXICON: [(&str, &str); 30] = [
    ("api", "API"),
    ("sdk", "SDK"),
    ("ui", "UI"),
    ("ux", "UX"),
    ("ios", "iOS"),
    ("ipados", "iPadOS"),
    ("macos", "macOS"),
    ("swift", "Swift"),
    ("swift ui", "SwiftUI"),
    ("swiftui", "SwiftUI"),
    ("uikit", "UIKit"),
    ("appkit", "AppKit"),
    ("open ai", "OpenAI"),
    ("openai", "OpenAI"),
    ("gpt", "GPT"),
    ("gemini", "Gemini"),
    ("whisper", "Whisper"),
    ("whisper kit", "WhisperKit"),
    ("whisperkit", "WhisperKit"),
    ("screen capture kit", "ScreenCaptureKit"),
    ("screencapturekit", "ScreenCaptureKit"),
    ("xcode", "Xcode"),
    ("json", "JSON"),
    ("http", "HTTP"),
    ("https", "HTTPS"),
    ("tcp", "TCP"),
    ("udp", "UDP"),
    ("grpc", "gRPC"),
    ("sql", "SQL"),
    ("aws", "AWS"),
];
const EXTRA_LEXICON: [(&str, &str); 1] = [("gcp", "GCP")];

/// Fix casing of technical/profile terms in an English transcript.
/// Longer needles win (e.g. "swift ui" before "swift") — Swift parity.
#[uniffi::export]
pub fn post_process_transcript(text: String, profile: UserProfile) -> String {
    let mut output = text.trim().to_string();
    if output.is_empty() {
        return output;
    }

    let mut lexicon: Vec<(String, String)> = BASE_LEXICON
        .iter()
        .chain(EXTRA_LEXICON.iter())
        .map(|(needle, replacement)| (needle.to_string(), replacement.to_string()))
        .collect();

    for term in [
        &profile.company_name,
        &profile.role,
        &profile.industry,
        &profile.profile_name,
    ] {
        if !term.is_empty() {
            lexicon.push((term.to_lowercase(), term.clone()));
        }
    }

    let combined_context = format!(
        "{} {} {}",
        profile.extra_context, profile.job_description, profile.job_post_url
    );
    for token in extract_special_terms(&combined_context) {
        lexicon.push((token.to_lowercase(), token));
    }

    lexicon.sort_by(|a, b| b.0.chars().count().cmp(&a.0.chars().count()));

    for (needle, replacement) in lexicon {
        let escaped = regex::escape(&needle);
        let Ok(pattern) = Regex::new(&format!(r"(?i)\b{escaped}\b")) else {
            continue;
        };
        output = pattern.replace_all(&output, replacement.as_str()).to_string();
    }

    output
}

static SPECIAL_TERM_SPLIT: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"[^A-Za-z0-9+#.\-_/]+").expect("static special-term regex"));

/// Tokens with uppercase letters, digits, or +/# — likely product names and
/// technologies worth preserving verbatim (e.g. "C++", "Node.js", "K8s").
fn extract_special_terms(text: &str) -> HashSet<String> {
    SPECIAL_TERM_SPLIT
        .split(text)
        .filter(|token| token.chars().count() >= 2)
        .filter(|token| {
            token.chars().any(|c| c.is_uppercase())
                || token.chars().any(|c| c.is_numeric())
                || token.contains('+')
                || token.contains('#')
        })
        .map(|t| t.to_string())
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hallucinations_blocked_for_english_only() {
        assert!(is_blocked_whisper_hallucination("Thanks for watching.".to_string(), "en".to_string()));
        assert!(is_blocked_whisper_hallucination("the end".to_string(), "en".to_string()));
        assert!(!is_blocked_whisper_hallucination("Thanks for watching.".to_string(), "ja".to_string()));
        assert!(!is_blocked_whisper_hallucination(
            "thanks for watching the demo I built".to_string(),
            "en".to_string()
        ));
    }

    #[test]
    fn technical_terms_detected() {
        assert!(transcript_mentions_technical_terms("we should cache the API results".to_string()));
        assert!(!transcript_mentions_technical_terms("let's grab lunch after the meeting".to_string()));
    }

    #[test]
    fn base_lexicon_fixes_casing_with_word_boundaries() {
        let output = post_process_transcript(
            "we call the openai api from swift ui using json".to_string(),
            UserProfile::default(),
        );
        assert_eq!(output, "we call the OpenAI API from SwiftUI using JSON");
    }

    #[test]
    fn longer_needles_win_over_substrings() {
        let output = post_process_transcript(
            "screen capture kit works with whisper kit".to_string(),
            UserProfile::default(),
        );
        assert!(output.contains("ScreenCaptureKit"));
        assert!(output.contains("WhisperKit"));
    }

    #[test]
    fn profile_terms_are_recased() {
        let profile = UserProfile {
            company_name: "Initech".to_string(),
            ..UserProfile::default()
        };
        let output = post_process_transcript(
            "i interviewed at initech last week".to_string(),
            profile,
        );
        assert!(output.contains("Initech"));
    }

    #[test]
    fn special_terms_from_profile_context_are_preserved() {
        let profile = UserProfile {
            extra_context: "Expert in K8s and Node.js deployments".to_string(),
            ..UserProfile::default()
        };
        let output = post_process_transcript(
            "we run k8s in production".to_string(),
            profile,
        );
        assert!(output.contains("K8s"));
    }
}
