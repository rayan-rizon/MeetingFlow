//! Energy-based Voice Activity Detector with adaptive silence hangover.
//!
//! Port of `VADProcessor.swift` — uses RMS energy with DC-offset removal
//! to cleanly separate speech from background noise.

use crate::config::AppConfig;

// ─────────────────────────────────────────────
// MARK: - VAD State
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
// MARK: - VADProcessor
// ─────────────────────────────────────────────

/// Energy-based Voice Activity Detector (thread-safe, no OS dependencies).
#[derive(Debug)]
pub struct VadProcessor {
    state: VadState,
    silent_frame_count: i32,
    speech_frame_count: i32,
    total_speech_frames_in_segment: i32,
    base_silence_hangover_frames: i32,
    speech_onset_frames: i32,
    energy_threshold: f32,
}

impl Default for VadProcessor {
    fn default() -> Self {
        Self::new(
            AppConfig::VAD_THRESHOLD,
            AppConfig::VAD_SILENCE_HANGOVER_MS,
            AppConfig::VAD_SPEECH_ONSET_MS,
        )
    }
}

impl VadProcessor {
    pub fn new(energy_threshold: f32, silence_hangover_ms: i32, speech_onset_ms: i32) -> Self {
        let frames_per_second = 1.0 / AppConfig::AUDIO_CHUNK_DURATION;
        let base_hangover =
            (silence_hangover_ms as f64 / 1000.0 * frames_per_second).max(1.0) as i32;
        let onset = (speech_onset_ms as f64 / 1000.0 * frames_per_second).max(1.0) as i32;

        Self {
            state: VadState::Silence,
            silent_frame_count: 0,
            speech_frame_count: 0,
            total_speech_frames_in_segment: 0,
            base_silence_hangover_frames: base_hangover,
            speech_onset_frames: onset,
            energy_threshold,
        }
    }

    /// Process a chunk of audio samples and return a VAD decision.
    pub fn process(&mut self, samples: &[f32]) -> VadDecision {
        let energy = short_term_energy(samples);
        let is_speech_frame = energy > self.energy_threshold;

        match self.state {
            VadState::Silence => {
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
            VadState::Speech => {
                if is_speech_frame {
                    self.silent_frame_count = 0;
                    self.total_speech_frames_in_segment += 1;
                    VadDecision {
                        is_speech: true,
                        event: None,
                    }
                } else {
                    self.silent_frame_count += 1;
                    let hangover = self.effective_hangover_frames();
                    if self.silent_frame_count >= hangover {
                        self.state = VadState::Silence;
                        self.silent_frame_count = 0;
                        self.speech_frame_count = 0;
                        let duration =
                            self.total_speech_frames_in_segment as f64 * AppConfig::AUDIO_CHUNK_DURATION;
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
            }
        }
    }

    /// Reset the VAD state machine.
    pub fn reset(&mut self) {
        self.state = VadState::Silence;
        self.silent_frame_count = 0;
        self.speech_frame_count = 0;
        self.total_speech_frames_in_segment = 0;
    }

    /// Adaptive hangover: longer speech segments get longer silence tolerance.
    fn effective_hangover_frames(&self) -> i32 {
        let frames_per_second = 1.0 / AppConfig::AUDIO_CHUNK_DURATION;
        let three_sec_frames = (3.0 * frames_per_second) as i32;
        let six_sec_frames = (6.0 * frames_per_second) as i32;

        if self.total_speech_frames_in_segment > six_sec_frames {
            self.base_silence_hangover_frames * 2
        } else if self.total_speech_frames_in_segment > three_sec_frames {
            (self.base_silence_hangover_frames as f64 * 1.5) as i32
        } else {
            self.base_silence_hangover_frames
        }
    }
}

// ─────────────────────────────────────────────
// MARK: - Signal Analysis
// ─────────────────────────────────────────────

/// RMS energy with DC offset removed (standard deviation of the signal).
/// Pure math — no OS dependencies. Equivalent of `vDSP_meanv` + `vDSP_measqv`.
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_silence_detection() {
        let mut vad = VadProcessor::default();
        // Near-zero energy = silence
        let silence = vec![0.0001f32; 4800];
        let decision = vad.process(&silence);
        assert!(!decision.is_speech);
        assert!(decision.event.is_none());
    }

    #[test]
    fn test_speech_detection() {
        let mut vad = VadProcessor::new(0.01, 300, 0); // instant onset
        // High energy = speech
        let speech: Vec<f32> = (0..4800).map(|i| (i as f32 * 0.01).sin() * 0.5).collect();
        let decision = vad.process(&speech);
        assert!(decision.is_speech);
    }

    #[test]
    fn test_rms_energy() {
        let samples = vec![0.0f32; 100];
        assert_eq!(short_term_energy(&samples), 0.0);

        let samples = vec![1.0f32; 100];
        assert!(short_term_energy(&samples) < 0.001); // constant signal → ~0 variance
    }
}
