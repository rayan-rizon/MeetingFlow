//! Single-worker AEC3 state and discontinuity/reference admission.
use super::{neural::NeuralEcho, EchoBypassReason, EchoResult};
use aec3::{
    nodes::audio::AudioFormat,
    pipelines::linear::{self, LinearPipeline},
};
use std::collections::BTreeMap;
const FRAME: usize = 160;
const REFERENCE_MAX_AGE_MS: u64 = 500;
const CLOCK_SLACK_MS: u64 = 100;
pub(super) struct TimedAudio<'a> {
    pub samples: &'a [f32],
    pub end_ms: u64,
}

pub(super) struct EchoEngine {
    pipeline: Option<LinearPipeline>,
    render_end: Option<u64>,
    render_frames: BTreeMap<u64, Vec<f32>>,
    render_pending: Vec<f32>,
    capture_end: Option<u64>,
    render_has_played: bool,
    neural: Option<NeuralEcho>,
    neural_requested: bool,
}
impl EchoEngine {
    #[cfg(test)]
    pub(super) fn new() -> Self {
        Self::with_neural(false)
    }
    pub(super) fn with_neural(neural_requested: bool) -> Self {
        let format = AudioFormat::ten_ms(16_000, 1);
        let pipeline = if neural_requested {
            None
        } else {
            linear::builder(format, format)
                .enable_noise_suppression(false)
                .enable_gain_controller2(false)
                .enable_post_filter(false)
                .enable_high_pass_filter(false)
                .build()
                .ok()
        };
        let neural = if neural_requested {
            NeuralEcho::new()
        } else {
            None
        };
        Self {
            pipeline,
            neural,
            neural_requested,
            render_end: None,
            capture_end: None,
            render_has_played: false,
            render_frames: BTreeMap::new(),
            render_pending: Vec::new(),
        }
    }
    pub(super) fn render(&mut self, block: TimedAudio<'_>) {
        let TimedAudio { samples, end_ms } = block;
        if discontinuity(self.render_end, end_ms, samples.len()) {
            *self = Self::with_neural(self.neural_requested);
        }
        self.render_has_played |= samples.iter().any(|sample| *sample != 0.0);
        self.render_pending.extend_from_slice(samples);
        let complete = self.render_pending.len() / FRAME * FRAME;
        let complete_end =
            end_ms.saturating_sub(((self.render_pending.len() - complete) / 16) as u64);
        for (offset, frame) in self.render_pending[..complete]
            .chunks_exact(FRAME)
            .enumerate()
        {
            self.render_frames
                .insert(frame_time(complete_end, complete, offset), frame.to_vec());
        }
        self.render_pending.drain(..complete);
        while self.render_frames.len() > 200 {
            self.render_frames.pop_first();
        }
        self.render_end = Some(end_ms);
    }
    pub(super) fn capture(&mut self, block: TimedAudio<'_>) -> EchoResult {
        let TimedAudio { samples, end_ms } = block;
        if discontinuity(self.capture_end, end_ms, samples.len()) {
            *self = Self::with_neural(self.neural_requested);
        }
        self.capture_end = Some(end_ms);
        // Before any playback there can be no acoustic echo. Avoid AEC's
        // startup attenuation/latency on candidate-only speech. Once playback
        // has occurred keep processing silence too: room echo has a tail.
        if !self.render_has_played {
            return EchoResult::bypass(samples.to_vec(), EchoBypassReason::SilentReference);
        }
        if !self.has_reference(end_ms, samples.len()) {
            return EchoResult::bypass(samples.to_vec(), EchoBypassReason::MissingReference);
        }
        match self.process_frames(samples, end_ms) {
            Some(samples) => EchoResult::processed(samples),
            None => {
                self.pipeline = None;
                self.neural = None;
                EchoResult::bypass(samples.to_vec(), EchoBypassReason::ProcessingFailed)
            }
        }
    }

    fn process_frames(&mut self, samples: &[f32], end_ms: u64) -> Option<Vec<f32>> {
        let mut output = Vec::with_capacity(samples.len());
        for (offset, frame) in samples.chunks_exact(FRAME).enumerate() {
            let render = self
                .render_frames
                .remove(&frame_time(end_ms, samples.len(), offset))?;
            let processed = if self.neural_requested {
                self.neural.as_mut()?.process(frame, &render)?
            } else {
                let pipeline = self.pipeline.as_mut()?;
                pipeline.handle_render_frame(&render).ok()?;
                let mut processed = vec![0.0; FRAME];
                if !pipeline.process_capture_frame(frame, &mut processed).ok()? {
                    return None;
                }
                processed
            };
            if !valid_output(&processed) {
                return None;
            }
            output.extend(processed);
        }
        Some(output)
    }

    pub(super) fn has_reference(&self, end_ms: u64, count: usize) -> bool {
        self.reference_is_current(end_ms)
            && (0..count / FRAME).all(|offset| {
                self.render_frames
                    .contains_key(&frame_time(end_ms, count, offset))
            })
    }

    fn reference_is_current(&self, end_ms: u64) -> bool {
        self.render_end.is_some_and(|render| {
            // The two serial capture queues can drain at different speeds.
            // Newer reference arrival does not invalidate the exact older
            // frame keys checked by has_reference; future-only reference
            // still cannot satisfy those keys.
            end_ms <= render.saturating_add(REFERENCE_MAX_AGE_MS)
        })
    }
}
fn discontinuity(previous: Option<u64>, end_ms: u64, count: usize) -> bool {
    previous.is_some_and(|previous| {
        let expected = previous.saturating_add((count / 16) as u64);
        end_ms <= previous || end_ms.abs_diff(expected) > CLOCK_SLACK_MS
    })
}

fn frame_time(end_ms: u64, count: usize, frame: usize) -> u64 {
    let frame_end = end_ms
        .saturating_sub((count / 16) as u64)
        .saturating_add((frame as u64 + 1) * 10);
    frame_end.saturating_add(5) / 10
}

fn valid_output(samples: &[f32]) -> bool {
    samples
        .iter()
        .all(|sample| sample.is_finite() && sample.abs() <= 1.0)
}
