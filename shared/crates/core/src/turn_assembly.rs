//! Turn assembly — per-source turn state used to assemble STT partials and
//! finals safely. Port of `TurnAssembly.swift` (state machine + confirmed-text
//! manipulation); audio capture and engine plumbing stay platform-side.

use std::sync::Mutex;

/// Lifecycle of a spoken turn from first partial to committed transcript.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum TurnFinalState {
    Idle,
    Streaming,
    TranscribingFinal,
    FinalReady,
    Committed,
}

/// Snapshot of a turn's assembly state.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct TurnAssemblySnapshot {
    pub confirmed_text: String,
    pub detected_language: String,
    pub confidence: f32,
    pub segment_id: i32,
    pub commit_deferred_until_finals_complete: bool,
    pub final_state: TurnFinalState,
    pub cloud_in_flight_count: i32,
    pub has_confirmed_text: bool,
}

#[derive(Debug)]
struct TurnState {
    confirmed_text: String,
    detected_language: String,
    confidence: f32,
    segment_id: i32,
    commit_deferred_until_finals_complete: bool,
    final_state: TurnFinalState,
    cloud_in_flight_count: i32,
}

impl Default for TurnState {
    fn default() -> Self {
        Self {
            confirmed_text: String::new(),
            detected_language: "en".to_string(),
            confidence: 0.0,
            segment_id: 0,
            commit_deferred_until_finals_complete: false,
            final_state: TurnFinalState::Idle,
            cloud_in_flight_count: 0,
        }
    }
}

/// Per-source turn assembly. One instance per audio source (mic / system).
#[derive(uniffi::Object)]
pub struct TurnAssembly {
    state: Mutex<TurnState>,
}

#[uniffi::export]
impl TurnAssembly {
    #[uniffi::constructor]
    pub fn new() -> Self {
        Self {
            state: Mutex::new(TurnState::default()),
        }
    }

    pub fn snapshot(&self) -> TurnAssemblySnapshot {
        let state = self.state.lock().expect("turn assembly mutex poisoned");
        TurnAssemblySnapshot {
            confirmed_text: state.confirmed_text.clone(),
            detected_language: state.detected_language.clone(),
            confidence: state.confidence,
            segment_id: state.segment_id,
            commit_deferred_until_finals_complete: state.commit_deferred_until_finals_complete,
            final_state: state.final_state,
            cloud_in_flight_count: state.cloud_in_flight_count,
            has_confirmed_text: !state.confirmed_text.trim().is_empty(),
        }
    }

    pub fn reset(&self) {
        *self.state.lock().expect("turn assembly mutex poisoned") = TurnState::default();
    }

    /// Append a confirmed segment, separated by a single space.
    pub fn append_confirmed_text(&self, text: String) {
        let normalized = text.trim();
        if normalized.is_empty() {
            return;
        }
        let mut state = self.state.lock().expect("turn assembly mutex poisoned");
        if state.confirmed_text.is_empty() {
            state.confirmed_text = normalized.to_string();
        } else {
            state.confirmed_text.push(' ');
            state.confirmed_text.push_str(normalized);
        }
    }

    /// Remove a previously appended trailing segment (Swift-parity semantics:
    /// exact match → clear; suffix → strip; otherwise remove first occurrence).
    pub fn remove_trailing_segment(&self, text: String) {
        let normalized = text.trim().to_string();
        if normalized.is_empty() {
            return;
        }
        let mut state = self.state.lock().expect("turn assembly mutex poisoned");

        if state.confirmed_text == normalized {
            state.confirmed_text.clear();
            return;
        }

        let suffix = format!(" {normalized}");
        if state.confirmed_text.ends_with(&suffix) {
            let new_len = state.confirmed_text.len() - suffix.len();
            state.confirmed_text.truncate(new_len);
            state.confirmed_text = state.confirmed_text.trim().to_string();
            return;
        }

        state.confirmed_text = state
            .confirmed_text
            .replacen(&normalized, "", 1)
            .replace("  ", " ")
            .trim()
            .to_string();
    }

    pub fn set_detected_language(&self, language: String) {
        self.state.lock().expect("turn assembly mutex poisoned").detected_language = language;
    }

    pub fn set_confidence(&self, confidence: f32) {
        self.state.lock().expect("turn assembly mutex poisoned").confidence = confidence;
    }

    pub fn set_segment_id(&self, segment_id: i32) {
        self.state.lock().expect("turn assembly mutex poisoned").segment_id = segment_id;
    }

    pub fn set_commit_deferred(&self, deferred: bool) {
        self.state
            .lock()
            .expect("turn assembly mutex poisoned")
            .commit_deferred_until_finals_complete = deferred;
    }

    pub fn set_final_state(&self, final_state: TurnFinalState) {
        self.state.lock().expect("turn assembly mutex poisoned").final_state = final_state;
    }

    /// Track a cloud transcription request starting. Returns the new count.
    pub fn begin_cloud_request(&self) -> i32 {
        let mut state = self.state.lock().expect("turn assembly mutex poisoned");
        state.cloud_in_flight_count += 1;
        state.cloud_in_flight_count
    }

    /// Track a cloud transcription request finishing. Never goes below zero.
    pub fn end_cloud_request(&self) -> i32 {
        let mut state = self.state.lock().expect("turn assembly mutex poisoned");
        state.cloud_in_flight_count = (state.cloud_in_flight_count - 1).max(0);
        state.cloud_in_flight_count
    }
}

impl Default for TurnAssembly {
    fn default() -> Self {
        Self::new()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn append_joins_segments_with_single_space() {
        let turn = TurnAssembly::new();
        turn.append_confirmed_text("  hello there ".to_string());
        turn.append_confirmed_text("how are you".to_string());
        turn.append_confirmed_text("   ".to_string()); // ignored
        assert_eq!(turn.snapshot().confirmed_text, "hello there how are you");
        assert!(turn.snapshot().has_confirmed_text);
    }

    #[test]
    fn remove_trailing_exact_match_clears() {
        let turn = TurnAssembly::new();
        turn.append_confirmed_text("only segment".to_string());
        turn.remove_trailing_segment("only segment".to_string());
        assert_eq!(turn.snapshot().confirmed_text, "");
        assert!(!turn.snapshot().has_confirmed_text);
    }

    #[test]
    fn remove_trailing_suffix_strips_cleanly() {
        let turn = TurnAssembly::new();
        turn.append_confirmed_text("first part".to_string());
        turn.append_confirmed_text("second part".to_string());
        turn.remove_trailing_segment("second part".to_string());
        assert_eq!(turn.snapshot().confirmed_text, "first part");
    }

    #[test]
    fn remove_inner_occurrence_falls_back_to_replace() {
        let turn = TurnAssembly::new();
        turn.append_confirmed_text("alpha beta gamma".to_string());
        turn.remove_trailing_segment("beta".to_string());
        assert_eq!(turn.snapshot().confirmed_text, "alpha gamma");
    }

    #[test]
    fn cloud_request_counter_never_goes_negative() {
        let turn = TurnAssembly::new();
        assert_eq!(turn.begin_cloud_request(), 1);
        assert_eq!(turn.end_cloud_request(), 0);
        assert_eq!(turn.end_cloud_request(), 0);
    }

    #[test]
    fn reset_restores_defaults() {
        let turn = TurnAssembly::new();
        turn.append_confirmed_text("something".to_string());
        turn.set_final_state(TurnFinalState::FinalReady);
        turn.set_confidence(0.9);
        turn.reset();
        let snapshot = turn.snapshot();
        assert_eq!(snapshot.confirmed_text, "");
        assert_eq!(snapshot.final_state, TurnFinalState::Idle);
        assert_eq!(snapshot.confidence, 0.0);
        assert_eq!(snapshot.detected_language, "en");
    }
}
