//! The user's speaking pace, from matching text and audio spans.
//!
//! Shared by macOS (`SpeechPaceTracker.swift`) and Windows
//! (`SpeechPaceTracker.cs`). Cumulative drafts (a growing transcript of one
//! provider turn) are reduced to a recent window; bounded batch drafts already
//! describe a window and must not be divided by the age of the whole segment.

use std::sync::Mutex;

use crate::foundation_text::is_word_char;

/// Above this many words a minute the user is told to slow down.
pub const MAX_WORDS_PER_MINUTE: f64 = 160.0;
/// Recovery margin below the limit, so the warning does not flicker.
const RECOVERY_MARGIN_WPM: f64 = 10.0;
/// Shortest span a pace is measured over.
pub const MINIMUM_SECONDS: f64 = 4.0;
/// Fewest words a pace is measured over.
pub const MINIMUM_WORDS: u32 = 12;
/// The recent window a cumulative draft is reduced to.
pub const PACE_WINDOW_S: f64 = 8.0;
/// A fast pace must hold this long, over changing text, before it is shown.
pub const CONFIRMATION_S: f64 = 1.0;
/// A pace not refreshed for this long is cleared.
pub const FRESHNESS_S: f64 = 2.0;

/// The pace as last measured.
#[derive(Debug, Clone, Copy, PartialEq, Default, uniffi::Record)]
pub struct SpeechPaceSnapshot {
    pub words_per_minute: f64,
    pub is_too_fast: bool,
}

/// Words in a transcript: whitespace-separated tokens holding a letter or a
/// number. Apostrophes and internal hyphens belong to the word;
/// punctuation-only tokens are not spoken words.
#[uniffi::export]
pub fn speech_pace_word_count(text: &str) -> u32 {
    text.split_whitespace().filter(|token| token.chars().any(is_word_char)).count() as u32
}

/// Above this many words a minute the pace is too fast.
#[uniffi::export]
pub fn speech_pace_max_words_per_minute() -> f64 {
    MAX_WORDS_PER_MINUTE
}

#[derive(Debug, Clone, Copy)]
struct Sample {
    seconds: f64,
    words: f64,
}

#[derive(Debug, Clone)]
struct PaceState {
    samples: Vec<Sample>,
    pending_fast: Option<(f64, String)>,
    last_update_s: Option<f64>,
    snapshot: SpeechPaceSnapshot,
}

impl Default for PaceState {
    fn default() -> Self {
        Self {
            samples: vec![Sample { seconds: 0.0, words: 0.0 }],
            pending_fast: None,
            last_update_s: None,
            snapshot: SpeechPaceSnapshot::default(),
        }
    }
}

impl PaceState {
    fn clear_feedback(&mut self) {
        self.pending_fast = None;
        self.last_update_s = None;
        self.snapshot = SpeechPaceSnapshot::default();
    }

    fn resume(&mut self, seconds: f64) {
        let words = self.samples.last().map_or(0.0, |sample| sample.words);
        self.samples = vec![Sample { seconds, words }];
        self.clear_feedback();
    }

    fn current(&mut self, now_s: f64) -> SpeechPaceSnapshot {
        if self.last_update_s.is_some_and(|updated| now_s - updated > FRESHNESS_S) {
            self.clear_feedback();
        }
        self.snapshot
    }

    fn record_cumulative(&mut self, text: &str, seconds: f64, now_s: f64) -> SpeechPaceSnapshot {
        if !seconds.is_finite() || seconds <= 0.0 {
            self.clear_feedback();
            return self.snapshot;
        }
        if self.samples.last().is_some_and(|last| seconds < last.seconds) {
            *self = Self::default();
        }
        let words = f64::from(speech_pace_word_count(text));
        if self.samples.last().is_some_and(|last| last.seconds == seconds) {
            self.samples.pop();
        }
        self.samples.push(Sample { seconds, words });

        let cutoff = (seconds - PACE_WINDOW_S).max(0.0);
        while self.samples.len() > 2 && self.samples[1].seconds <= cutoff {
            self.samples.remove(0);
        }
        let first = self.samples[0];
        let mut baseline_words = first.words;
        let baseline_seconds = first.seconds.max(cutoff);
        if first.seconds < cutoff && self.samples.len() > 1 {
            let next = self.samples[1];
            let fraction = (cutoff - first.seconds) / (next.seconds - first.seconds);
            baseline_words += (next.words - first.words) * fraction;
        }
        self.assess((words - baseline_words).max(0.0), seconds - baseline_seconds, text, now_s)
    }

    fn assess(&mut self, words: f64, seconds: f64, text: &str, now_s: f64) -> SpeechPaceSnapshot {
        self.current(now_s);
        if !seconds.is_finite() || seconds < MINIMUM_SECONDS || words < f64::from(MINIMUM_WORDS) {
            self.clear_feedback();
            return self.snapshot;
        }
        let wpm = words / seconds * 60.0;
        self.snapshot.words_per_minute = wpm;
        self.last_update_s = Some(now_s);

        if self.snapshot.is_too_fast {
            self.snapshot.is_too_fast = wpm > MAX_WORDS_PER_MINUTE - RECOVERY_MARGIN_WPM;
            self.pending_fast = None;
        } else if wpm > MAX_WORDS_PER_MINUTE {
            match &self.pending_fast {
                Some((since, pending_text)) => {
                    if text != pending_text && now_s - since >= CONFIRMATION_S {
                        self.snapshot.is_too_fast = true;
                    }
                }
                None => self.pending_fast = Some((now_s, text.to_string())),
            }
        } else {
            self.pending_fast = None;
        }
        self.snapshot
    }
}

/// One lane's speaking pace. Times are seconds on the caller's clock; audio
/// spans are seconds of the turn's own audio.
#[derive(uniffi::Object, Default)]
pub struct SpeechPaceMeter {
    state: Mutex<PaceState>,
}

#[uniffi::export]
impl SpeechPaceMeter {
    #[uniffi::constructor]
    pub fn new() -> std::sync::Arc<Self> {
        std::sync::Arc::new(Self::default())
    }

    /// Forget everything: a new turn or a new meeting.
    pub fn reset(&self) {
        *self.lock() = PaceState::default();
    }

    /// Resume within a provider turn without counting its earlier words again.
    pub fn resume(&self, seconds: f64) {
        self.lock().resume(seconds);
    }

    /// Hide the pace until it is measured again.
    pub fn clear_feedback(&self) {
        self.lock().clear_feedback();
    }

    /// A growing draft of one turn: `text` is everything heard in its first
    /// `seconds` of audio.
    pub fn record_cumulative(&self, text: String, seconds: f64, now_s: f64) -> SpeechPaceSnapshot {
        self.lock().record_cumulative(&text, seconds, now_s)
    }

    /// A bounded draft: `text` was spoken over exactly `seconds`.
    pub fn record_window(&self, text: String, seconds: f64, now_s: f64) -> SpeechPaceSnapshot {
        let words = f64::from(speech_pace_word_count(&text));
        self.lock().assess(words, seconds, &text, now_s)
    }

    /// The pace now; a stale one reads as none.
    pub fn current(&self, now_s: f64) -> SpeechPaceSnapshot {
        self.lock().current(now_s)
    }
}

impl SpeechPaceMeter {
    fn lock(&self) -> std::sync::MutexGuard<'_, PaceState> {
        self.state.lock().unwrap_or_else(std::sync::PoisonError::into_inner)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn words(count: usize) -> String {
        vec!["word"; count].join(" ")
    }

    #[test]
    fn counts_spoken_words_only() {
        assert_eq!(speech_pace_word_count("I'm ready"), 2);
        assert_eq!(speech_pace_word_count("We’re building a well-tested product."), 5);
        assert_eq!(speech_pace_word_count("… — !!!\n\t"), 0);
        assert_eq!(speech_pace_word_count("one\ntwo\tthree"), 3);
    }

    #[test]
    fn too_little_speech_has_no_pace() {
        let meter = SpeechPaceMeter::new();
        assert_eq!(meter.record_window(words(11), 4.0, 0.0), SpeechPaceSnapshot::default());
        assert_eq!(meter.record_window(words(30), 3.9, 0.0), SpeechPaceSnapshot::default());
        let measured = meter.record_window(words(12), 6.0, 0.0);
        assert_eq!(measured.words_per_minute, 120.0);
        assert!(!measured.is_too_fast);
    }

    #[test]
    fn fast_pace_is_shown_only_once_it_holds_over_new_words() {
        let meter = SpeechPaceMeter::new();
        // 200 wpm: pending at first.
        assert!(!meter.record_window(words(20), 6.0, 0.0).is_too_fast);
        // Same text a second later does not confirm it.
        assert!(!meter.record_window(words(20), 6.0, 1.0).is_too_fast);
        // New words a second after it first appeared do.
        assert!(meter.record_window(words(21), 6.0, 1.0).is_too_fast);
        // It clears only below the recovery margin.
        assert!(meter.record_window(words(16), 6.0, 1.5).is_too_fast);
        assert!(!meter.record_window(words(15), 6.0, 2.0).is_too_fast);
    }

    #[test]
    fn a_stale_pace_clears() {
        let meter = SpeechPaceMeter::new();
        meter.record_window(words(12), 6.0, 0.0);
        assert_eq!(meter.current(2.0).words_per_minute, 120.0);
        assert_eq!(meter.current(2.1), SpeechPaceSnapshot::default());
    }

    #[test]
    fn cumulative_drafts_measure_the_recent_window() {
        let meter = SpeechPaceMeter::new();
        // 10 words in the first 8s, then 24 more over the next 8s.
        meter.record_cumulative(words(10), 8.0, 0.0);
        let recent = meter.record_cumulative(words(34), 16.0, 0.5);
        assert_eq!(recent.words_per_minute, 24.0 / 8.0 * 60.0);
    }

    #[test]
    fn a_window_cutting_between_samples_interpolates_the_baseline() {
        let meter = SpeechPaceMeter::new();
        meter.record_cumulative(words(0), 2.0, 0.0);
        meter.record_cumulative(words(20), 6.0, 0.1);
        // Window 4..12: baseline is halfway from (2s, 0) to (6s, 20) = 10 words.
        let pace = meter.record_cumulative(words(30), 12.0, 0.2);
        assert!((pace.words_per_minute - 20.0 / 8.0 * 60.0).abs() < 1e-9);
    }

    #[test]
    fn a_restarted_turn_resets_and_resume_skips_earlier_words() {
        let meter = SpeechPaceMeter::new();
        meter.record_cumulative(words(40), 10.0, 0.0);
        // Audio time went backwards: a new turn.
        let fresh = meter.record_cumulative(words(12), 6.0, 0.1);
        assert_eq!(fresh.words_per_minute, 120.0);
        meter.resume(6.0);
        // Only the 12 words after the resume point count, over 6s.
        let resumed = meter.record_cumulative(words(24), 12.0, 0.2);
        assert_eq!(resumed.words_per_minute, 120.0);
    }

    #[test]
    fn non_positive_audio_time_clears_feedback() {
        let meter = SpeechPaceMeter::new();
        meter.record_window(words(12), 6.0, 0.0);
        assert_eq!(meter.record_cumulative(words(5), 0.0, 0.1), SpeechPaceSnapshot::default());
        assert_eq!(meter.record_cumulative(words(5), f64::NAN, 0.1), SpeechPaceSnapshot::default());
    }
}
