//! Continuous, bounded 16 kHz conversion. Phase and anti-alias history survive callbacks.
use std::sync::{Arc, Mutex};
const TAPS: usize = 63;
const TARGET: f64 = 16_000.0;
#[derive(Default)]
struct State {
    rate: u32,
    input_count: u64,
    output_count: u64,
    history: Vec<f32>,
    kernel: Vec<f32>,
}
#[derive(uniffi::Object, Default)]
pub struct StreamingResampler {
    state: Mutex<State>,
}
#[uniffi::export]
impl StreamingResampler {
    #[uniffi::constructor]
    pub fn new() -> Arc<Self> {
        Arc::new(Self::default())
    }
    pub fn reset(&self) {
        *self.state.lock().unwrap() = State::default();
    }
    /// Causal FIR delay: 31/source_rate seconds. Same-rate input is bit-exact.
    pub fn process(&self, samples: Vec<f32>, source_rate: u32) -> Vec<f32> {
        if !(8_000..=192_000).contains(&source_rate) || samples.len() > 192_000 {
            return Vec::new();
        }
        let mut state = self.state.lock().unwrap();
        if state.rate != source_rate {
            *state = State::with_rate(source_rate);
        }
        if source_rate == 16_000 {
            return samples;
        }
        state.convert(&samples)
    }
}
impl State {
    fn with_rate(rate: u32) -> Self {
        let mut kernel = vec![0.0; TAPS];
        let cutoff = (TARGET / rate as f64 * 0.45).min(0.45);
        for (i, v) in kernel.iter_mut().enumerate() {
            let x = i as f64 - 31.0;
            let sinc = if x == 0.0 {
                2.0 * cutoff
            } else {
                (2.0 * std::f64::consts::PI * cutoff * x).sin() / (std::f64::consts::PI * x)
            };
            *v = (sinc * (0.5 - 0.5 * (2.0 * std::f64::consts::PI * i as f64 / 62.0).cos())) as f32;
        }
        let sum: f32 = kernel.iter().sum();
        kernel.iter_mut().for_each(|v| *v /= sum);
        Self {
            rate,
            kernel,
            ..Self::default()
        }
    }
    fn convert(&mut self, samples: &[f32]) -> Vec<f32> {
        let origin = self.input_count as i64 - self.history.len() as i64;
        let mut input = std::mem::take(&mut self.history);
        input.extend_from_slice(samples);
        self.input_count += samples.len() as u64;
        let step = self.rate as f64 / TARGET;
        let mut output = Vec::new();
        loop {
            let position = self.output_count as f64 * step;
            // Need the right sample for fractional interpolation; retain it across calls.
            if position.ceil() >= self.input_count as f64 {
                break;
            }
            let left = position.floor() as i64;
            let fraction = (position - left as f64) as f32;
            let a = self.filtered(&input, origin, left);
            let b = self.filtered(&input, origin, left + 1);
            output.push(a * (1.0 - fraction) + b * fraction);
            self.output_count += 1;
        }
        self.history = input[input.len().saturating_sub(TAPS + 1)..].to_vec();
        output
    }
    fn filtered(&self, input: &[f32], origin: i64, at: i64) -> f32 {
        self.kernel
            .iter()
            .enumerate()
            .map(|(i, weight)| {
                let index = at - i as i64 - origin;
                let sample = usize::try_from(index)
                    .ok()
                    .and_then(|i| input.get(i))
                    .copied()
                    .unwrap_or(0.0);
                weight * sample
            })
            .sum()
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn callback_partition_does_not_change_audio_or_duration() {
        for rate in [44_100, 48_000, 96_000] {
            let input: Vec<f32> = (0..rate).map(|i| (i as f32 * 0.14).sin()).collect();
            let whole = StreamingResampler::new().process(input.clone(), rate);
            let stream = StreamingResampler::new();
            let parts: Vec<_> = input
                .chunks(512)
                .flat_map(|c| stream.process(c.to_vec(), rate))
                .collect();
            assert_eq!(parts, whole);
            assert!(whole.len().abs_diff(16_000) <= 1);
        }
    }
    #[test]
    fn reset_and_same_rate_preserve_samples() {
        let stream = StreamingResampler::new();
        assert_eq!(stream.process(vec![0.2, -0.1], 16_000), vec![0.2, -0.1]);
        let a = stream.process(vec![0.2; 512], 48_000);
        stream.reset();
        assert_eq!(a, stream.process(vec![0.2; 512], 48_000));
    }
    #[test]
    fn aliasing_is_suppressed_without_muting_speech_band() {
        for (frequency, min, max) in [(1_000.0, 0.85, 1.1), (11_000.0, 0.0, 0.1)] {
            let input = (0..4800)
                .map(|i| (2.0 * std::f32::consts::PI * frequency * i as f32 / 48_000.0).sin())
                .collect();
            let output = StreamingResampler::new().process(input, 48_000);
            let peak = output[64..].iter().map(|v| v.abs()).fold(0.0, f32::max);
            assert!(peak >= min && peak <= max, "peak={peak}");
        }
    }
}
