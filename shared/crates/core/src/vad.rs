//! Energy-based Voice Activity Detector with adaptive silence hangover and
//! multi-feature speech decision.
//!
//! Faithful port of `VADProcessor.swift` (including its "P1" enhanced spectral
//! features). Exposed across FFI as a stateful UniFFI object.
//!
//! Parity contract — the per-frame speech decision and the state machine MUST
//! match VADProcessor.swift exactly:
//!   - Energy per 20 ms subframe: RMS with DC offset removed (std-dev).
//!   - Zero-crossing rate gate (0.02 < zcr < 0.45), over the whole chunk.
//!   - 8-band spectral flux gate (flux > 0.01), stateful across frames.
//!   - Noise floor from the chunk's quiet subframes (20th percentile): seeded
//!     from the first flat chunk, followed (α=0.3) by flat chunks and by any
//!     chunk quieter than the floor, and otherwise only in silence (α=0.05).
//!   - threshold = max(energy_threshold, noise_floor * 2.0), from the floor
//!     before this chunk updates it.
//!   - energy_pass = at least 4 of 15 subframes (80 ms) above the threshold.
//!   - is_speech = energy_pass && (zcr_in_range || spectral_activity).
//!   - speechEnded event duration = hangover_frames * AUDIO_CHUNK_DURATION
//!     (matches Swift — NOT the total speech length).
//!
//! The caller passes the energy threshold / hangover / onset in (sourced from
//! the platform AppConfig) so this stays the single source of detection logic
//! while config values remain platform-owned.

use std::sync::{Arc, Mutex};

use crate::config::AppConfig;

// ─────────────────────────────────────────────
// MARK: - VAD State + Events
// ─────────────────────────────────────────────

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum VadState {
    Silence,
    Speech,
}

/// The event emitted on a VAD state transition.
#[derive(Debug, Clone, Copy, PartialEq, uniffi::Enum)]
pub enum VadEvent {
    SpeechStarted,
    SpeechEnded { duration_seconds: f64 },
}

/// The result of a single VAD frame analysis.
#[derive(Debug, Clone, uniffi::Record)]
pub struct VadDecision {
    /// Whether the current frame contains speech.
    pub is_speech: bool,
    /// If a state transition occurred, the corresponding event.
    pub event: Option<VadEvent>,
}

// ─────────────────────────────────────────────
// MARK: - VADProcessor (UniFFI object)
// ─────────────────────────────────────────────

/// Energy-based Voice Activity Detector (thread-safe, no OS dependencies).
#[derive(uniffi::Object)]
pub struct VadProcessor {
    inner: Mutex<VadInner>,
}

#[uniffi::export]
impl VadProcessor {
    /// Create a VAD with explicit thresholds (pass platform AppConfig values).
    #[uniffi::constructor]
    pub fn new(energy_threshold: f32, silence_hangover_ms: i32, speech_onset_ms: i32) -> Arc<Self> {
        Arc::new(Self {
            inner: Mutex::new(VadInner::new(
                energy_threshold,
                silence_hangover_ms,
                speech_onset_ms,
            )),
        })
    }

    /// Process a chunk of audio samples and return a VAD decision.
    pub fn process(&self, samples: Vec<f32>) -> VadDecision {
        self.lock().process(&samples)
    }

    /// Reset the VAD state machine (keeps the learned adaptive noise floor).
    pub fn reset(&self) {
        self.lock().reset();
    }
}

impl VadProcessor {
    fn lock(&self) -> std::sync::MutexGuard<'_, VadInner> {
        self.inner
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }
}

// ─────────────────────────────────────────────
// MARK: - Internal state machine
// ─────────────────────────────────────────────

struct VadInner {
    state: VadState,
    silent_frame_count: i32,
    speech_frame_count: i32,
    total_speech_frames_in_segment: i32,
    base_silence_hangover_frames: i32,
    speech_onset_frames: i32,
    energy_threshold: f32,

    // P1: enhanced spectral features
    adaptive_noise_floor: f32,
    noise_floor_initialized: bool,
    previous_spectral_magnitude: Vec<f32>,
}

const NOISE_FLOOR_ALPHA: f32 = 0.05; // slow adaptation
const SPECTRAL_BAND_COUNT: usize = 8;

/// Speech is judged per 20 ms subframe, as standard detectors do, not on the
/// 300 ms chunk's average.
///
/// The average blurred a syllable into the pauses around it, and the old rule
/// asked that average to clear 3.5x the floor (11 dB): soft speech in a quiet
/// room (0.015 over a 0.005 floor) and normal speech over a fan (0.06 over
/// 0.02) never opened the detector, so nothing was sent to the recognizer
/// (replay, 2026-10-29: 9 of 11 lines lost over a 0.02 floor). A syllable's
/// subframes stand 6 dB clear of steady noise, which varies by a few percent
/// between subframes; 80 ms of them is a syllable, not a click.
const SUBFRAME_SAMPLES: usize = 320;
const SPEECH_MARGIN: f32 = 2.0;
const LEARNED_ROOM_MINIMUM: f32 = 0.25;
const VOICED_SUBFRAMES_NEEDED: (usize, usize) = (4, 15);

/// A chunk whose loud subframes (80th percentile) are within 1.6x of its
/// quiet ones (20th) is flat: noise or hum, which speech never is over 300 ms.
/// The floor follows flat chunks quickly in any state, so a room that is loud
/// from the start, or gets louder mid-speech, is learned. The old floor was
/// only seeded from a frame below the absolute threshold and only moved in
/// silence, so in such a room it never learned the noise and the detector
/// called the noise speech for the whole meeting.
const FLAT_SPREAD: f32 = 1.6;
const FLOOR_FOLLOW_ALPHA: f32 = 0.3;

impl VadInner {
    fn new(energy_threshold: f32, silence_hangover_ms: i32, speech_onset_ms: i32) -> Self {
        let frames_per_second = 1.0 / AppConfig::AUDIO_CHUNK_DURATION;
        let base_hangover = (silence_hangover_ms as f64 / 1000.0 * frames_per_second)
            .ceil()
            .max(1.0) as i32;
        let onset = (speech_onset_ms as f64 / 1000.0 * frames_per_second)
            .ceil()
            .max(1.0) as i32;

        Self {
            state: VadState::Silence,
            silent_frame_count: 0,
            speech_frame_count: 0,
            total_speech_frames_in_segment: 0,
            base_silence_hangover_frames: base_hangover,
            speech_onset_frames: onset,
            energy_threshold,
            adaptive_noise_floor: 0.0,
            noise_floor_initialized: false,
            previous_spectral_magnitude: Vec::new(),
        }
    }

    fn process(&mut self, samples: &[f32]) -> VadDecision {
        let is_speech_frame = self.classify_frame(samples);
        match self.state {
            VadState::Silence => self.process_silence_frame(is_speech_frame),
            VadState::Speech => self.process_speech_frame(is_speech_frame),
        }
    }

    /// P1: multi-feature speech decision over an adaptively estimated noise floor.
    fn classify_frame(&mut self, samples: &[f32]) -> bool {
        let mut energies = subframe_energies(samples);
        let zcr = zero_crossing_rate(samples);
        let flux = self.spectral_flux(samples);
        if energies.is_empty() {
            return false;
        }

        // A flat first chunk is the room: learn it before judging, or a room
        // that is noisy from the start opens with a false "speech".
        energies.sort_by(|a, b| a.total_cmp(b));
        let quiet = percentile(&energies, 0.2);
        let is_flat = percentile(&energies, 0.8) <= quiet * FLAT_SPREAD;
        if !self.noise_floor_initialized && is_flat {
            self.adaptive_noise_floor = quiet;
            self.noise_floor_initialized = true;
        }

        // Once the room is learned, the configured minimum drops to a quarter:
        // a quiet microphone (low-gain USB, webcam, Bluetooth call mode) puts
        // clear speech under the full minimum, while the learned floor still
        // keeps hiss and hum out. Before the floor is known the full minimum
        // applies, as it always did.
        let minimum = if self.noise_floor_initialized {
            self.energy_threshold * LEARNED_ROOM_MINIMUM
        } else {
            self.energy_threshold
        };
        let dynamic_threshold = minimum.max(self.adaptive_noise_floor * SPEECH_MARGIN);
        let voiced = energies.iter().filter(|&&e| e > dynamic_threshold).count();
        let (needed, per) = VOICED_SUBFRAMES_NEEDED;
        let energy_pass = voiced >= (energies.len() * needed).div_ceil(per).max(1);

        self.update_noise_floor(quiet, is_flat);

        let zcr_speech_range = zcr > 0.02 && zcr < 0.45;
        let spectral_activity = flux > 0.01;
        energy_pass && (zcr_speech_range || spectral_activity)
    }

    /// Silence state: enough consecutive speech frames trigger `SpeechStarted`.
    fn process_silence_frame(&mut self, is_speech_frame: bool) -> VadDecision {
        if is_speech_frame {
            self.speech_frame_count += 1;
            self.silent_frame_count = 0;
            if self.speech_frame_count >= self.speech_onset_frames {
                self.state = VadState::Speech;
                self.speech_frame_count = 0;
                self.total_speech_frames_in_segment = 0;
                return VadDecision {
                    is_speech: true,
                    event: Some(VadEvent::SpeechStarted),
                };
            }
        } else {
            self.speech_frame_count = 0;
        }
        VadDecision {
            is_speech: false,
            event: None,
        }
    }

    /// Speech state: enough consecutive silent frames (the hangover) trigger
    /// `SpeechEnded`; brief pauses within the hangover still count as speech.
    fn process_speech_frame(&mut self, is_speech_frame: bool) -> VadDecision {
        if is_speech_frame {
            self.silent_frame_count = 0;
            self.total_speech_frames_in_segment += 1;
            return VadDecision {
                is_speech: true,
                event: None,
            };
        }

        self.silent_frame_count += 1;
        let hangover = self.effective_hangover_frames();
        if self.silent_frame_count >= hangover {
            self.state = VadState::Silence;
            self.silent_frame_count = 0;
            self.speech_frame_count = 0;
            // Matches Swift: duration = hangover frames * chunk duration.
            let duration = hangover as f64 * AppConfig::AUDIO_CHUNK_DURATION;
            self.total_speech_frames_in_segment = 0;
            VadDecision {
                is_speech: false,
                event: Some(VadEvent::SpeechEnded {
                    duration_seconds: duration,
                }),
            }
        } else {
            VadDecision {
                is_speech: true,
                event: None,
            }
        }
    }

    fn reset(&mut self) {
        self.state = VadState::Silence;
        self.silent_frame_count = 0;
        self.speech_frame_count = 0;
        self.total_speech_frames_in_segment = 0;
        self.previous_spectral_magnitude = Vec::new();
        // Keep the adaptive noise floor — useful across resets (matches Swift).
    }

    /// Adaptive hangover: longer speech segments get longer silence tolerance,
    /// bounded by `MAX_VAD_SILENCE_HANGOVER_MS`.
    ///
    /// The cap exists because this delay is charged directly to the user: nothing
    /// is sent for finalization, and no answer starts being generated, until it
    /// elapses. Uncapped, a >6s question on the system-audio pipeline waited a
    /// full 3.0s. The ceiling never drops below the caller's configured base —
    /// that value is a deliberate per-pipeline choice, not something to override.
    fn effective_hangover_frames(&self) -> i32 {
        let frames_per_second = 1.0 / AppConfig::AUDIO_CHUNK_DURATION;
        let three_sec_frames = (3.0 * frames_per_second) as i32;
        let six_sec_frames = (6.0 * frames_per_second) as i32;

        let adaptive = if self.total_speech_frames_in_segment > six_sec_frames {
            self.base_silence_hangover_frames * 2
        } else if self.total_speech_frames_in_segment > three_sec_frames {
            (self.base_silence_hangover_frames as f64 * 1.5) as i32
        } else {
            self.base_silence_hangover_frames
        };

        let ceiling = (AppConfig::MAX_VAD_SILENCE_HANGOVER_MS as f64 / 1000.0 * frames_per_second)
            .ceil() as i32;
        adaptive.min(ceiling.max(self.base_silence_hangover_frames))
    }

    /// 8-band spectral flux (L2 distance vs previous frame). Stateful.
    /// Mirrors Swift `spectralFlux`: `previous` is updated whenever samples are
    /// long enough to compute a magnitude (>= 16), even when flux returns 0.
    fn spectral_flux(&mut self, samples: &[f32]) -> f32 {
        if samples.len() < 16 {
            return 0.0;
        }
        let band_count = SPECTRAL_BAND_COUNT;
        let band_size = samples.len() / band_count;
        let mut magnitude = vec![0.0f32; band_count];
        for (b, slot) in magnitude.iter_mut().enumerate().take(band_count) {
            let start = b * band_size;
            let end = (start + band_size).min(samples.len());
            let mut sum = 0.0f32;
            for &s in &samples[start..end] {
                sum += s * s;
            }
            *slot = (sum / band_size as f32).sqrt();
        }

        let no_previous = self.previous_spectral_magnitude.len() != band_count
            || self.previous_spectral_magnitude.iter().all(|&m| m == 0.0);
        let result = if no_previous {
            0.0
        } else {
            let mut flux = 0.0f32;
            for (b, current) in magnitude.iter().enumerate().take(band_count) {
                let diff = current - self.previous_spectral_magnitude[b];
                flux += diff * diff;
            }
            (flux / band_count as f32).sqrt()
        };

        self.previous_spectral_magnitude = magnitude;
        result
    }

    /// Update the noise floor from the chunk's quiet subframes.
    ///
    /// Never seeded from a chunk that is not flat: if the user is already
    /// talking when the mic starts, a floor learned from their voice would
    /// hide it. Until a flat chunk arrives the floor stays 0 and the absolute
    /// threshold applies. Flat chunks and chunks quieter than the floor move it
    /// quickly in any state; other chunks only in confirmed silence, so speech
    /// never poisons the estimate.
    fn update_noise_floor(&mut self, quiet: f32, is_flat: bool) {
        if !self.noise_floor_initialized {
            return;
        }
        let alpha = if is_flat || quiet < self.adaptive_noise_floor {
            FLOOR_FOLLOW_ALPHA
        } else if self.state == VadState::Silence && self.speech_frame_count == 0 {
            NOISE_FLOOR_ALPHA
        } else {
            return;
        };
        self.adaptive_noise_floor = alpha * quiet + (1.0 - alpha) * self.adaptive_noise_floor;
    }
}

// ─────────────────────────────────────────────
// MARK: - Signal Analysis (pure math)
// ─────────────────────────────────────────────

/// RMS energy with DC offset removed (standard deviation of the signal).
/// Equivalent of Swift's `vDSP_meanv` + `vDSP_measqv` combination.
fn short_term_energy(samples: &[f32]) -> f32 {
    if samples.is_empty() {
        return 0.0;
    }
    let n = samples.len() as f32;
    let mean: f32 = samples.iter().sum::<f32>() / n;
    let mean_square: f32 = samples.iter().map(|s| s * s).sum::<f32>() / n;
    let variance = (mean_square - mean * mean).max(0.0);
    variance.sqrt()
}

/// `short_term_energy` of each whole 20 ms subframe; a chunk shorter than one
/// subframe is judged as a single subframe.
fn subframe_energies(samples: &[f32]) -> Vec<f32> {
    if samples.len() < SUBFRAME_SAMPLES {
        return if samples.is_empty() { Vec::new() } else { vec![short_term_energy(samples)] };
    }
    samples.chunks_exact(SUBFRAME_SAMPLES).map(short_term_energy).collect()
}

/// The `fraction` percentile (nearest rank, rounded down) of sorted values.
fn percentile(sorted: &[f32], fraction: f32) -> f32 {
    sorted[((sorted.len() - 1) as f32 * fraction) as usize]
}

/// Zero-crossing rate: fraction of adjacent samples that cross zero.
fn zero_crossing_rate(samples: &[f32]) -> f32 {
    if samples.len() <= 1 {
        return 0.0;
    }
    let mut crossings = 0;
    for i in 1..samples.len() {
        if (samples[i] >= 0.0) != (samples[i - 1] >= 0.0) {
            crossings += 1;
        }
    }
    crossings as f32 / (samples.len() - 1) as f32
}

#[cfg(test)]
mod tests {
    use super::*;

    fn new_vad() -> VadInner {
        VadInner::new(0.015, 1200, 100)
    }

    /// The adaptive stretch is charged straight to question-ends-to-answer-starts
    /// latency, so it has to stay bounded. The system-audio pipeline's 1400ms base
    /// used to reach 3.0s on any utterance over six seconds — i.e. most questions.
    #[test]
    fn test_adaptive_hangover_is_capped_for_long_utterances() {
        let frames_per_second = 1.0 / AppConfig::AUDIO_CHUNK_DURATION;
        let ceiling =
            (AppConfig::MAX_VAD_SILENCE_HANGOVER_MS as f64 / 1000.0 * frames_per_second).ceil() as i32;

        // System-audio pipeline base (1400ms → 5 frames → uncapped 2x = 10).
        let mut vad = VadInner::new(0.015, 1400, 100);
        assert_eq!(vad.effective_hangover_frames(), 5, "short utterance keeps the base");

        vad.total_speech_frames_in_segment = (7.0 * frames_per_second) as i32;
        let long = vad.effective_hangover_frames();
        assert_eq!(long, ceiling, "a long utterance is clamped to the ceiling");
        assert!(long < 10, "must not reach the uncapped 2x value");
        assert!(
            (long as f64 * AppConfig::AUDIO_CHUNK_DURATION) <= 1.8 + f64::EPSILON,
            "capped hangover must stay within the 1.8s latency budget"
        );
    }

    /// The cap is a ceiling on the *stretch*, never an override of a caller that
    /// deliberately asked for a longer base.
    #[test]
    fn test_cap_never_shortens_a_configured_base_hangover() {
        let mut vad = VadInner::new(0.015, 4_000, 100);
        let base = vad.effective_hangover_frames();
        vad.total_speech_frames_in_segment = (7.0 / AppConfig::AUDIO_CHUNK_DURATION) as i32;

        assert_eq!(
            vad.effective_hangover_frames(),
            base,
            "a base longer than the ceiling is preserved, not clamped down"
        );
    }

    #[test]
    fn test_silence_detection() {
        let mut vad = new_vad();
        let silence = vec![0.0001f32; 4800];
        let decision = vad.process(&silence);
        assert!(!decision.is_speech);
        assert!(decision.event.is_none());
    }

    #[test]
    fn test_loud_first_frame_still_detects_speech() {
        // No quiet warmup: the very first frame is loud voiced speech (user
        // already talking when the mic starts). The adaptive floor must NOT be
        // seeded from it (else the threshold sits above the voice). Speech must
        // be detected immediately.
        let mut vad = VadInner::new(0.01, 600, 0);
        let d = vad.process(&voice(0.5, 300.0));
        assert!(
            d.is_speech,
            "loud first frame must be detected (no floor poisoning)"
        );
        assert_eq!(d.event, Some(VadEvent::SpeechStarted));
    }

    fn tone(rms: f32, hz: f32) -> Vec<f32> {
        let amplitude = rms * std::f32::consts::SQRT_2;
        (0..4800)
            .map(|i| (i as f32 * hz * 2.0 * std::f32::consts::PI / 16_000.0).sin() * amplitude)
            .collect()
    }

    /// A tone shaped like syllables: 100 ms at full level, then 100 ms at a
    /// tenth of it. Speech rises and falls within a chunk (its loud subframes
    /// measured 2.5x to 20x its quiet ones); noise stays within 1.5x.
    fn voice(peak_rms: f32, hz: f32) -> Vec<f32> {
        tone(peak_rms, hz)
            .into_iter()
            .enumerate()
            .map(|(i, s)| if i % 3200 < 1600 { s } else { s * 0.1 })
            .collect()
    }

    fn add(a: &[f32], b: &[f32]) -> Vec<f32> {
        a.iter().zip(b).map(|(x, y)| x + y).collect()
    }

    /// Regression (replay, 2026-10-29): a voice three times a fan's level
    /// never opened the detector, whose chunk average had to clear 3.5x.
    #[test]
    fn test_a_voice_over_a_fan_is_heard() {
        let mut vad = VadInner::new(0.01, 800, 0);
        for _ in 0..10 {
            assert!(!vad.process(&tone(0.02, 410.0)).is_speech, "the fan is not speech");
        }
        let d = vad.process(&add(&voice(0.06, 220.0), &tone(0.02, 410.0)));
        assert!(d.is_speech, "a voice 3x the fan must be heard");
        assert_eq!(d.event, Some(VadEvent::SpeechStarted));
    }

    #[test]
    fn test_soft_speech_in_a_quiet_room_is_heard() {
        let mut vad = VadInner::new(0.01, 800, 0);
        for _ in 0..10 {
            vad.process(&tone(0.003, 410.0));
        }
        assert!(vad.process(&voice(0.015, 220.0)).is_speech);
    }

    /// Mac mini case: it has no built-in microphone, so a USB / webcam / Bluetooth
    /// mic is used, often with low input gain. Its clear speech peaks near
    /// 0.007 RMS over a 0.0005 room: 14x the noise, but under the fixed 0.010
    /// minimum, so the detector never opened and nothing reached the recognizer.
    #[test]
    fn test_clear_speech_on_a_quiet_microphone_is_heard() {
        let mut vad = VadInner::new(0.01, 800, 0);
        for _ in 0..10 {
            assert!(!vad.process(&tone(0.0005, 410.0)).is_speech);
        }
        let d = vad.process(&add(&voice(0.007, 220.0), &tone(0.0005, 410.0)));
        assert!(d.is_speech, "speech 14x the room must be heard whatever the mic gain");
        assert_eq!(d.event, Some(VadEvent::SpeechStarted));
    }

    /// The lower minimum must not turn a hissy quiet mic into speech: steady
    /// hiss is flat, and a chunk that is flat never opens the detector.
    #[test]
    fn test_steady_hiss_on_a_quiet_microphone_is_not_speech() {
        let mut vad = VadInner::new(0.01, 800, 0);
        for _ in 0..40 {
            assert!(!vad.process(&tone(0.004, 410.0)).is_speech, "steady hiss is not speech");
        }
        // A short click on top of the hiss is still not a syllable.
        let mut chunk = tone(0.004, 410.0);
        for (i, s) in chunk.iter_mut().enumerate().skip(1000).take(640) {
            *s += if i % 2 == 0 { 0.05 } else { -0.05 };
        }
        assert!(!vad.process(&chunk).is_speech);
    }

    /// Before the room is learned the configured minimum still applies, so a
    /// first chunk that is already loud and uneven keeps today's behaviour.
    #[test]
    fn test_unlearned_room_still_uses_the_configured_minimum() {
        let mut vad = VadInner::new(0.01, 800, 0);
        assert!(!vad.process(&voice(0.007, 220.0)).is_speech);
    }

    /// The old floor was only seeded below the absolute threshold, so a room
    /// noisy from the first frame was never learned and was speech throughout.
    #[test]
    fn test_a_room_noisy_from_the_start_is_learned() {
        let mut vad = VadInner::new(0.01, 800, 0);
        for _ in 0..30 {
            assert!(!vad.process(&tone(0.04, 410.0)).is_speech, "steady noise is never speech");
        }
        assert!((vad.adaptive_noise_floor - 0.04).abs() < 0.005);
        assert!(vad.process(&add(&voice(0.12, 220.0), &tone(0.04, 410.0))).is_speech);
    }

    /// A noise burst shorter than a syllable (a click, a tap) is not speech.
    #[test]
    fn test_a_click_is_not_speech() {
        let mut vad = VadInner::new(0.01, 800, 0);
        for _ in 0..10 {
            vad.process(&tone(0.003, 410.0));
        }
        let mut chunk = tone(0.003, 410.0);
        for (i, s) in chunk.iter_mut().enumerate().skip(1000).take(640) {
            *s += if i % 2 == 0 { 0.3 } else { -0.3 } * 0.5;
        }
        assert!(!vad.process(&chunk).is_speech);
    }

    /// Regression (replay, 2026-10-29): steady noise rising slowly let the
    /// floor learn 0.15 RMS, and at 3.5x a voice at 0.45 never counted again.
    #[test]
    fn test_voice_stays_audible_after_the_floor_learns_a_loud_room() {
        let mut vad = VadInner::new(0.01, 800, 0);
        assert!(!vad.process(&tone(0.001, 400.0)).is_speech, "a quiet frame seeds the floor");
        let mut level = 0.001f32;
        while level < 0.15 {
            level = (level * 1.08).min(0.15);
            assert!(!vad.process(&tone(level, 400.0)).is_speech, "slowly rising noise is not speech");
        }
        for _ in 0..40 {
            assert!(!vad.process(&tone(0.15, 400.0)).is_speech, "steady loud noise is not speech");
        }
        assert!(vad.adaptive_noise_floor > 0.12, "the floor learned the room");
        let heard = vad.process(&add(&voice(0.45, 300.0), &tone(0.15, 400.0)));
        assert!(heard.is_speech, "a voice 3x the noise must still be heard");
        assert_eq!(heard.event, Some(VadEvent::SpeechStarted));
    }

    #[test]
    fn test_zero_crossing_rate() {
        // Alternating sign every sample → ZCR ~1.0
        let alt: Vec<f32> = (0..100)
            .map(|i| if i % 2 == 0 { 1.0 } else { -1.0 })
            .collect();
        assert!(zero_crossing_rate(&alt) > 0.9);
        // Constant → no crossings
        assert_eq!(zero_crossing_rate(&vec![0.5f32; 100]), 0.0);
    }

    #[test]
    fn test_rms_energy() {
        assert_eq!(short_term_energy(&vec![0.0f32; 100]), 0.0);
        // Constant signal → ~0 variance (DC removed)
        assert!(short_term_energy(&vec![1.0f32; 100]) < 0.001);
    }

    #[test]
    fn test_speech_onset_and_end() {
        // Onset 0ms → 1 frame to trigger; hangover small.
        let mut vad = VadInner::new(0.01, 600, 0);

        // Warm the adaptive noise floor with quiet frames first — matches the
        // Swift order where the floor initializes during early silence. (Cold,
        // the very first frame sets floor = its own energy and can't be speech.)
        let quiet = vec![0.0005f32; 4800];
        for _ in 0..5 {
            let _ = vad.process(&quiet);
        }

        // Voiced-like signal at ~0.3 rad/sample: ZCR (~0.095) inside the
        // 0.02–0.45 voiced gate and energy clears the threshold.
        let speech: Vec<f32> = (0..4800).map(|i| (i as f32 * 0.3).sin() * 0.5).collect();
        let d = vad.process(&speech);
        assert!(d.is_speech);
        assert_eq!(d.event, Some(VadEvent::SpeechStarted));

        // Feed silence until speech ends; event duration must be hangover*chunk.
        let silence = vec![0.0f32; 4800];
        let mut ended = None;
        for _ in 0..50 {
            let dec = vad.process(&silence);
            if let Some(VadEvent::SpeechEnded { duration_seconds }) = dec.event {
                ended = Some(duration_seconds);
                break;
            }
        }
        let duration = ended.expect("speech should end after hangover");
        assert!(duration > 0.0);
    }

    #[test]
    fn test_hangover_rounds_up_and_rearms_for_consecutive_sentence() {
        let mut vad = VadInner::new(0.01, 800, 0);
        let quiet = vec![0.0005f32; 4800];
        for _ in 0..5 {
            let _ = vad.process(&quiet);
        }

        let speech: Vec<f32> = (0..4800).map(|i| (i as f32 * 0.3).sin() * 0.5).collect();
        let silence = vec![0.0f32; 4800];

        let first_start = vad.process(&speech);
        assert!(first_start.is_speech);
        assert_eq!(first_start.event, Some(VadEvent::SpeechStarted));

        // 800ms at 300ms per chunk rounds up to three chunks (900ms),
        // never down to two chunks (600ms).
        assert!(vad.process(&silence).is_speech);
        assert!(vad.process(&silence).is_speech);
        let first_end = vad.process(&silence);
        assert!(!first_end.is_speech);
        assert!(matches!(first_end.event, Some(VadEvent::SpeechEnded { .. })));

        let second_start = vad.process(&speech);
        assert!(second_start.is_speech);
        assert_eq!(second_start.event, Some(VadEvent::SpeechStarted));
    }

    #[test]
    fn test_object_wrapper_roundtrip() {
        let vad = VadProcessor::new(0.015, 1200, 100);
        let d = vad.process(vec![0.0001f32; 4800]);
        assert!(!d.is_speech);
        vad.reset();
    }
}
