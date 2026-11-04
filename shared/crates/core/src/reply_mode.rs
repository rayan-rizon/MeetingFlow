//! When the assistant answers on its own during a meeting.
//!
//! The pure decisions behind the "Answers" setting, shared by macOS
//! (`ReplyModePolicy.swift`) and Windows (`ReplyModePolicy.cs`). The titles and
//! descriptions stay native: they name each platform's own shortcut.

/// The "Answers" setting. Named `AutoReplyMode` so it does not collide with the
/// platforms' own `ReplyMode` types, which keep their titles and storage.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum AutoReplyMode {
    /// Answer what the other person asks; skip greetings and small talk.
    Questions,
    /// Answer every time the other person finishes speaking.
    Everything,
    /// Never answer on its own; the user asks.
    OnRequest,
}

/// Shorter turns are acknowledgements ("okay", "got it, thanks") that no mode
/// should answer on its own.
pub const MINIMUM_WORDS_FOR_EVERYTHING: u32 = 3;
/// A skipped turn must carry some content before a pause answers it.
pub const MINIMUM_WORDS_FOR_PAUSE_ANSWER: u32 = 4;
/// The pause lengths Settings offers, in seconds.
pub const PAUSE_CHOICES_S: [f64; 3] = [2.0, 3.0, 5.0];
const DEFAULT_PAUSE_S: f64 = 3.0;

/// The mode stored under the platforms' shared key ("questions",
/// "everything", "onRequest"). Anything else is the default, Questions.
#[uniffi::export]
pub fn auto_reply_mode_from_key(value: Option<String>) -> AutoReplyMode {
    match value.as_deref() {
        Some("everything") => AutoReplyMode::Everything,
        Some("onRequest") => AutoReplyMode::OnRequest,
        _ => AutoReplyMode::Questions,
    }
}

/// The value stored for `mode`; the same on both platforms.
#[uniffi::export]
pub fn auto_reply_mode_key(mode: AutoReplyMode) -> String {
    match mode {
        AutoReplyMode::Questions => "questions",
        AutoReplyMode::Everything => "everything",
        AutoReplyMode::OnRequest => "onRequest",
    }
    .to_string()
}

/// The pause lengths Settings offers, in seconds.
#[uniffi::export]
pub fn auto_reply_pause_choices() -> Vec<f64> {
    PAUSE_CHOICES_S.to_vec()
}

/// A stored pause length, or the default when it is not one Settings offers.
#[uniffi::export]
pub fn auto_reply_valid_pause_seconds(seconds: f64) -> f64 {
    if PAUSE_CHOICES_S.contains(&seconds) {
        seconds
    } else {
        DEFAULT_PAUSE_S
    }
}

/// Whether finished speech may start an answer without the user asking.
#[uniffi::export]
pub fn auto_reply_answers_automatically(mode: AutoReplyMode) -> bool {
    mode != AutoReplyMode::OnRequest
}

/// Speculative answers from live partials cost credits; with nothing answered
/// automatically there is nothing to speed up.
#[uniffi::export]
pub fn auto_reply_allows_speculation(mode: AutoReplyMode) -> bool {
    mode != AutoReplyMode::OnRequest
}

/// "Everything they say" answers the other person's finished turn without
/// asking the question router first. Microphone-only audio is never proof the
/// other person spoke.
#[uniffi::export]
pub fn auto_reply_bypasses_routing(
    mode: AutoReplyMode,
    is_other_speaker: bool,
    is_microphone_only: bool,
    words: u32,
) -> bool {
    mode == AutoReplyMode::Everything
        && is_other_speaker
        && !is_microphone_only
        && words >= MINIMUM_WORDS_FOR_EVERYTHING
}

/// A turn the router skipped can still be answered once the other person goes
/// quiet ("Answer after a pause").
#[uniffi::export]
pub fn auto_reply_waits_for_pause(
    mode: AutoReplyMode,
    enabled: bool,
    is_other_speaker: bool,
    words: u32,
) -> bool {
    mode == AutoReplyMode::Questions
        && enabled
        && is_other_speaker
        && words >= MINIMUM_WORDS_FOR_PAUSE_ANSWER
}

/// The latest human turn when a pause answer comes due.
#[derive(Debug, Clone, uniffi::Record)]
pub struct AutoReplyLatestTurn {
    /// The turn's id, when the platform tracks one.
    pub id: Option<String>,
    pub text: String,
    pub is_other_speaker: bool,
}

/// At the end of the pause: answer only if the skipped speech is still the
/// latest thing anyone said, nobody is speaking, and no answer is under way. A
/// follow-on sentence merged into the same turn keeps that turn's id and
/// contains the skipped words, so it still counts (and is answered whole).
#[uniffi::export]
pub fn auto_reply_pause_answer_still_valid(
    skipped_id: Option<String>,
    skipped_text: String,
    latest: Option<AutoReplyLatestTurn>,
    someone_speaking: bool,
    is_generating: bool,
) -> bool {
    let Some(latest) = latest else { return false };
    if !latest.is_other_speaker || someone_speaking || is_generating {
        return false;
    }
    let same_turn = matches!((&skipped_id, &latest.id), (Some(skipped), Some(id)) if skipped == id);
    same_turn || latest.text.contains(&skipped_text)
}

/// What the overlay says about a turn that got no answer.
#[uniffi::export]
pub fn auto_reply_skipped_notice(is_waiting_for_more: bool, pause_seconds: Option<f64>) -> String {
    if is_waiting_for_more {
        return "Waiting for them to finish the question…".to_string();
    }
    match pause_seconds {
        Some(seconds) => format!(
            "Not a question. Answering in {}s if they stay quiet.",
            seconds.trunc() as i64
        ),
        None => "Not a question, so no answer. Press Answer now if you want one.".to_string(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn on_request_never_answers_or_speculates() {
        assert!(!auto_reply_answers_automatically(AutoReplyMode::OnRequest));
        assert!(!auto_reply_allows_speculation(AutoReplyMode::OnRequest));
        assert!(auto_reply_answers_automatically(AutoReplyMode::Questions));
        assert!(auto_reply_answers_automatically(AutoReplyMode::Everything));
    }

    #[test]
    fn everything_bypasses_routing_only_for_the_other_persons_real_speech() {
        assert!(auto_reply_bypasses_routing(AutoReplyMode::Everything, true, false, 3));
        assert!(!auto_reply_bypasses_routing(AutoReplyMode::Everything, true, false, 2));
        assert!(!auto_reply_bypasses_routing(AutoReplyMode::Everything, false, false, 8));
        assert!(!auto_reply_bypasses_routing(AutoReplyMode::Everything, true, true, 8));
        assert!(!auto_reply_bypasses_routing(AutoReplyMode::Questions, true, false, 8));
    }

    #[test]
    fn only_questions_mode_waits_for_a_pause() {
        assert!(auto_reply_waits_for_pause(AutoReplyMode::Questions, true, true, 4));
        assert!(!auto_reply_waits_for_pause(AutoReplyMode::Questions, false, true, 8));
        assert!(!auto_reply_waits_for_pause(AutoReplyMode::Questions, true, true, 3));
        assert!(!auto_reply_waits_for_pause(AutoReplyMode::Questions, true, false, 8));
        assert!(!auto_reply_waits_for_pause(AutoReplyMode::Everything, true, true, 8));
        assert!(!auto_reply_waits_for_pause(AutoReplyMode::OnRequest, true, true, 8));
    }

    fn latest(id: Option<&str>, text: &str, other: bool) -> Option<AutoReplyLatestTurn> {
        Some(AutoReplyLatestTurn { id: id.map(String::from), text: text.into(), is_other_speaker: other })
    }

    #[test]
    fn pause_answer_needs_the_skipped_speech_still_latest() {
        let skipped = "We should talk about the roadmap";
        let valid = |id, l, speaking, generating| {
            auto_reply_pause_answer_still_valid(id, skipped.into(), l, speaking, generating)
        };
        assert!(valid(Some("a".into()), latest(Some("a"), skipped, true), false, false));
        // A merged follow-on sentence keeps the id; its text still contains the skipped words.
        assert!(valid(Some("a".into()), latest(Some("a"), "Rewritten entirely", true), false, false));
        assert!(valid(None, latest(None, "We should talk about the roadmap and hiring", true), false, false));
        assert!(!valid(Some("a".into()), latest(Some("b"), "Something else", true), false, false));
        assert!(!valid(Some("a".into()), latest(Some("a"), skipped, false), false, false));
        assert!(!valid(Some("a".into()), latest(Some("a"), skipped, true), true, false));
        assert!(!valid(Some("a".into()), latest(Some("a"), skipped, true), false, true));
        assert!(!valid(Some("a".into()), None, false, false));
    }

    #[test]
    fn skipped_notice_says_what_happens_next() {
        assert!(auto_reply_skipped_notice(false, Some(3.0)).contains("3s"));
        assert!(auto_reply_skipped_notice(false, Some(2.9)).contains("2s"));
        assert!(auto_reply_skipped_notice(false, None).contains("Answer now"));
        assert!(auto_reply_skipped_notice(true, Some(3.0)).contains("finish"));
    }

    #[test]
    fn stored_values_round_trip_and_unknown_is_questions() {
        for mode in [AutoReplyMode::Questions, AutoReplyMode::Everything, AutoReplyMode::OnRequest] {
            assert_eq!(auto_reply_mode_from_key(Some(auto_reply_mode_key(mode))), mode);
        }
        assert_eq!(auto_reply_mode_from_key(Some("garbage".into())), AutoReplyMode::Questions);
        assert_eq!(auto_reply_mode_from_key(None), AutoReplyMode::Questions);
        assert_eq!(auto_reply_valid_pause_seconds(5.0), 5.0);
        assert_eq!(auto_reply_valid_pause_seconds(4.0), 3.0);
        assert_eq!(auto_reply_pause_choices(), vec![2.0, 3.0, 5.0]);
    }
}
