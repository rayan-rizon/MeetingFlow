//! Recovering speech a live transcription socket lost when it died.
//!
//! A streaming lane commits text only at the provider's end of turn. Everything
//! sent after the last committed turn exists nowhere else: when the socket dies
//! (a relay worker restart, a dropped network, a half-open connection that just
//! stops answering) the open turn and anything said since are gone, and the
//! batch fallback that takes over only hears audio captured from then on. The
//! question the interviewer was halfway through asking is exactly what goes
//! missing.
//!
//! The ledger keeps the audio sent on the live socket since the last committed
//! turn (bounded), so the caller can hand that span to its batch transcriber the
//! moment the lane is lost. It also measures how long speech has been going in
//! without the provider sending anything back, which catches a socket that is
//! open but dead long before the generic 30-second receive watchdog would.
//!
//! Only speech the provider never got to judge is recovered: a turn it had
//! opened but not ended, or a lane closed because it stopped answering. Loud
//! audio the provider heard and opened no turn for (echo, music, a door) was
//! its verdict, and replaying it put stale echo at the front of the next
//! question in a live test.
//!
//! Pure and thread-safe: the platforms call it from their audio send path.

use std::sync::{Arc, Mutex};

/// Window used to find where speech starts and ends inside the gap.
const WINDOW_SECONDS: f64 = 0.1;
/// A gap with less loud audio than this is not worth a transcription call.
pub const MIN_GAP_SPEECH_SECONDS: f64 = 0.3;
/// Kept around the loud span so first and last syllables are not clipped.
const SPEECH_PAD_SECONDS: f64 = 0.25;

#[derive(uniffi::Object)]
pub struct StreamingGapLedger {
    inner: Mutex<LedgerState>,
}

struct LedgerState {
    sample_rate: u32,
    capacity: usize,
    energy_threshold: f32,
    samples: Vec<f32>,
    speech_seconds_without_reply: f64,
    turn_open: bool,
    stalled: bool,
}

#[uniffi::export]
impl StreamingGapLedger {
    /// `max_seconds` bounds memory; a turn longer than that keeps its newest
    /// audio. `energy_threshold` is the platform VAD's RMS threshold.
    #[uniffi::constructor]
    pub fn new(sample_rate: u32, max_seconds: f64, energy_threshold: f32) -> Arc<Self> {
        let capacity = (sample_rate as f64 * max_seconds.max(1.0)) as usize;
        Arc::new(Self {
            inner: Mutex::new(LedgerState {
                sample_rate: sample_rate.max(1),
                capacity,
                energy_threshold,
                samples: Vec::new(),
                speech_seconds_without_reply: 0.0,
                turn_open: false,
                stalled: false,
            }),
        })
    }

    /// Audio that went out on the live socket.
    pub fn record(&self, samples: Vec<f32>) {
        if samples.is_empty() {
            return;
        }
        let mut state = self.lock();
        let seconds = samples.len() as f64 / state.sample_rate as f64;
        if rms(&samples) > state.energy_threshold {
            state.speech_seconds_without_reply += seconds;
        }
        state.samples.extend_from_slice(&samples);
        let overflow = state.samples.len().saturating_sub(state.capacity);
        if overflow > 0 {
            state.samples.drain(..overflow);
        }
    }

    /// The provider sent something back: the socket is alive.
    pub fn mark_reply(&self) {
        self.lock().speech_seconds_without_reply = 0.0;
    }

    /// The provider started (or is drafting) a turn it has not ended.
    pub fn mark_turn_open(&self) {
        self.lock().turn_open = true;
    }

    /// The lane is being closed because it stopped answering speech.
    pub fn mark_stalled(&self) {
        self.lock().stalled = true;
    }

    /// The provider committed a turn: everything sent so far is accounted for.
    pub fn mark_committed(&self) {
        let mut state = self.lock();
        state.samples.clear();
        state.speech_seconds_without_reply = 0.0;
        state.turn_open = false;
        state.stalled = false;
    }

    /// Seconds of loud audio sent since the provider last answered.
    pub fn speech_seconds_without_reply(&self) -> f64 {
        self.lock().speech_seconds_without_reply
    }

    /// Seconds of audio held.
    pub fn held_seconds(&self) -> f64 {
        let state = self.lock();
        state.samples.len() as f64 / state.sample_rate as f64
    }

    /// The uncommitted audio trimmed to its speech, and the ledger emptied.
    /// Empty when the gap held no real speech, or when the provider had no
    /// turn open and was still answering (it heard the audio and judged it).
    pub fn take_uncommitted_speech(&self) -> Vec<f32> {
        let mut state = self.lock();
        let samples = std::mem::take(&mut state.samples);
        let unjudged = state.turn_open || state.stalled;
        state.speech_seconds_without_reply = 0.0;
        state.turn_open = false;
        state.stalled = false;
        if !unjudged {
            return Vec::new();
        }
        match speech_span(&samples, state.sample_rate, state.energy_threshold) {
            Some((start, end)) => samples[start..end].to_vec(),
            None => Vec::new(),
        }
    }

    pub fn clear(&self) {
        self.mark_committed();
    }
}

impl StreamingGapLedger {
    fn lock(&self) -> std::sync::MutexGuard<'_, LedgerState> {
        // A panic while holding the lock cannot leave the samples inconsistent
        // in a way that matters more than losing recovery; keep going.
        self.inner.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
    }
}

/// Sample range covering the loud windows, padded, or None when there are too
/// few loud windows to be speech.
fn speech_span(samples: &[f32], sample_rate: u32, threshold: f32) -> Option<(usize, usize)> {
    let window = ((sample_rate as f64 * WINDOW_SECONDS) as usize).max(1);
    let mut first = None;
    let mut last = 0;
    let mut loud_windows = 0usize;
    for (index, chunk) in samples.chunks(window).enumerate() {
        if rms(chunk) > threshold {
            loud_windows += 1;
            first.get_or_insert(index);
            last = index;
        }
    }
    let min_windows = (MIN_GAP_SPEECH_SECONDS / WINDOW_SECONDS).round() as usize;
    let first = first?;
    if loud_windows < min_windows {
        return None;
    }
    let pad = (sample_rate as f64 * SPEECH_PAD_SECONDS) as usize;
    let start = (first * window).saturating_sub(pad);
    let end = ((last + 1) * window + pad).min(samples.len());
    Some((start, end))
}

fn rms(samples: &[f32]) -> f32 {
    if samples.is_empty() {
        return 0.0;
    }
    let sum: f32 = samples.iter().map(|s| s * s).sum();
    (sum / samples.len() as f32).sqrt()
}

#[cfg(test)]
mod tests {
    use super::*;

    const RATE: u32 = 16_000;

    fn silence(seconds: f64) -> Vec<f32> {
        vec![0.0; (RATE as f64 * seconds) as usize]
    }

    fn tone(seconds: f64) -> Vec<f32> {
        (0..(RATE as f64 * seconds) as usize)
            .map(|i| 0.2 * (i as f32 * 0.05).sin())
            .collect()
    }

    fn ledger() -> Arc<StreamingGapLedger> {
        StreamingGapLedger::new(RATE, 30.0, 0.01)
    }

    #[test]
    fn speech_after_the_last_commit_is_recovered_and_trimmed() {
        let ledger = ledger();
        ledger.record(tone(1.0));
        ledger.mark_committed();
        ledger.record(silence(2.0));
        ledger.mark_turn_open();
        ledger.record(tone(1.5));
        ledger.record(silence(2.0));
        let recovered = ledger.take_uncommitted_speech();
        let seconds = recovered.len() as f64 / RATE as f64;
        // 1.5 s of speech plus 0.25 s of padding each side.
        assert!((seconds - 2.0).abs() < 0.11, "recovered {seconds}s");
        assert_eq!(ledger.held_seconds(), 0.0, "taking empties the ledger");
    }

    #[test]
    fn a_silent_or_click_only_gap_recovers_nothing() {
        let ledger = ledger();
        ledger.mark_turn_open();
        ledger.record(silence(5.0));
        assert!(ledger.take_uncommitted_speech().is_empty());
        ledger.mark_turn_open();
        ledger.record(silence(1.0));
        ledger.record(tone(0.1));
        ledger.record(silence(1.0));
        assert!(ledger.take_uncommitted_speech().is_empty(), "0.1 s is a click, not speech");
    }

    #[test]
    fn a_commit_discards_what_the_provider_already_transcribed() {
        let ledger = ledger();
        ledger.record(tone(2.0));
        ledger.mark_committed();
        assert!(ledger.take_uncommitted_speech().is_empty());
    }

    #[test]
    fn memory_is_bounded_and_keeps_the_newest_audio() {
        let ledger = StreamingGapLedger::new(RATE, 2.0, 0.01);
        ledger.mark_turn_open();
        ledger.record(tone(3.0));
        ledger.record(silence(1.0));
        assert!((ledger.held_seconds() - 2.0).abs() < 1e-9);
        let recovered = ledger.take_uncommitted_speech();
        // The newest 2 s are 1 s of tone then 1 s of silence.
        assert!(recovered.len() as f64 / (RATE as f64) < 1.6);
    }

    #[test]
    fn audio_the_provider_judged_is_not_replayed() {
        let ledger = ledger();
        // Loud audio, replies flowing, no turn ever opened: echo or noise.
        ledger.record(tone(4.0));
        assert!(ledger.take_uncommitted_speech().is_empty());
        // The same audio on a lane closed for not answering is recovered.
        ledger.record(tone(4.0));
        ledger.mark_stalled();
        assert!(!ledger.take_uncommitted_speech().is_empty());
        // A commit closes the turn: the next gap needs a new open turn.
        ledger.mark_turn_open();
        ledger.mark_committed();
        ledger.record(tone(2.0));
        assert!(ledger.take_uncommitted_speech().is_empty());
    }

    #[test]
    fn speech_without_any_reply_accumulates_and_a_reply_resets_it() {
        let ledger = ledger();
        ledger.record(tone(3.0));
        ledger.record(silence(5.0));
        ledger.record(tone(2.0));
        assert!((ledger.speech_seconds_without_reply() - 5.0).abs() < 1e-6);
        ledger.mark_reply();
        assert_eq!(ledger.speech_seconds_without_reply(), 0.0);
        // A reply does not discard audio: only a commit does.
        assert!(ledger.held_seconds() > 9.0);
    }
}
