//! Energy-based Voice Activity Detector with adaptive silence hangover and
//! multi-feature speech decision.
//!
//! Faithful port of `VADProcessor.swift` (including its "P1" enhanced spectral
//! features). Exposed across FFI as a stateful UniFFI object.
//!
//! Parity contract — the per-frame speech decision and the state machine MUST
//! match VADProcessor.swift exactly:
//!   - RMS energy with DC offset removed (std-dev of the signal).
//!   - Zero-crossing rate gate (0.02 < zcr < 0.45).
//!   - 8-band spectral flux gate (flux > 0.01), stateful across frames.
//!   - Adaptive noise floor (EWMA α=0.05), updated only during confirmed silence.
//!   - dynamic_threshold = max(energy_threshold, noise_floor * 3.5).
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
        let energy = short_term_energy(samples);
        let zcr = zero_crossing_rate(samples);
        let flux = self.spectral_flux(samples);

        self.update_noise_floor(energy);

        let dynamic_threshold = self.energy_threshold.max(self.adaptive_noise_floor * 3.5);
        let energy_pass = energy > dynamic_threshold;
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

    /// Update adaptive noise floor from current energy. Only adapts during
    /// confirmed silence so speech energy never poisons the estimate.
    fn update_noise_floor(&mut self, energy: f32) {
        if !self.noise_floor_initialized {
            // Seed ONLY from a quiet frame. If the very first frame is loud
            // (user already speaking when the mic starts), seeding from it would
            // push dynamic_threshold to 3.5x speech energy and suppress all
            // detection until the floor slowly re-adapts — causing intermittent
            // "candidate not transcribing". Until a quiet frame arrives, the
            // floor stays 0 so dynamic_threshold == energy_threshold (reliable).
            if energy <= self.energy_threshold {
                self.adaptive_noise_floor = energy;
                self.noise_floor_initialized = true;
            }
            return;
        }
        if self.state == VadState::Silence && self.speech_frame_count == 0 {
            self.adaptive_noise_floor =
                NOISE_FLOOR_ALPHA * energy + (1.0 - NOISE_FLOOR_ALPHA) * self.adaptive_noise_floor;
        }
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
        // seeded from it (else dynamic_threshold = 3.5x speech energy suppresses
        // detection). Speech must be detected immediately.
        let mut vad = VadInner::new(0.01, 600, 0);
        let speech: Vec<f32> = (0..4800).map(|i| (i as f32 * 0.3).sin() * 0.5).collect();
        let d = vad.process(&speech);
        assert!(
            d.is_speech,
            "loud first frame must be detected (no floor poisoning)"
        );
        assert_eq!(d.event, Some(VadEvent::SpeechStarted));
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
