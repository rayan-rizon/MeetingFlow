//! Optional local development backend: pinned Microsoft AEC baseline.
//! 20 ms sqrt-Hann windows, 10 ms hops, independent recurrent state per capture.
use rustfft::{num_complex::Complex, Fft, FftPlanner};
use std::{
    io::Cursor,
    sync::{Arc, OnceLock},
};
use tract_onnx::prelude::*;
type Plan = TypedRunnableModel<TypedModel>;
static MODEL: OnceLock<Option<Arc<Plan>>> = OnceLock::new();
const HOP: usize = 160;
const WINDOW: usize = 320;
const BINS: usize = 161;
const MODEL_BYTES: &[u8] = include_bytes!("../resources/neural-aec/baseline.onnx");

pub(super) struct NeuralEcho {
    model: Arc<Plan>,
    hidden: [Tensor; 2],
    previous: [[f32; HOP]; 2],
    overlap: [f32; HOP],
    window: [f32; WINDOW],
    fft: Arc<dyn Fft<f32>>,
    inverse: Arc<dyn Fft<f32>>,
}
impl NeuralEcho {
    pub(super) fn new() -> Option<Self> {
        let model = MODEL
            .get_or_init(|| match load_model() {
                Ok(plan) => Some(Arc::new(plan)),
                Err(error) => {
                    log::warn!("Neural AEC unavailable; capture bypasses: {error}");
                    None
                }
            })
            .as_ref()?
            .clone();
        let mut planner = FftPlanner::new();
        let hidden = tract_ndarray::Array3::<f32>::zeros((1, 1, 322)).into_tensor();
        Some(Self {
            model,
            hidden: [hidden.clone(), hidden],
            previous: [[0.0; HOP]; 2],
            overlap: [0.0; HOP],
            window: std::array::from_fn(|i| {
                (0.5 - 0.5 * (2.0 * std::f32::consts::PI * i as f32 / WINDOW as f32).cos()).sqrt()
            }),
            fft: planner.plan_fft_forward(WINDOW),
            inverse: planner.plan_fft_inverse(WINDOW),
        })
    }
    pub(super) fn process(&mut self, mic: &[f32], reference: &[f32]) -> Option<Vec<f32>> {
        if mic.len() != HOP || reference.len() != HOP {
            return None;
        }
        let mut capture = self.spectrum(mic, 0);
        let render = self.spectrum(reference, 1);
        let mut features = Vec::with_capacity(BINS * 2);
        for spectrum in [&capture, &render] {
            features.extend(
                spectrum[..BINS]
                    .iter()
                    .map(|v| v.norm_sqr().max(1e-12).log10() / 20.0),
            );
        }
        let input = tract_ndarray::Array3::from_shape_vec((1, 1, 322), features)
            .ok()?
            .into_tensor();
        let outputs = self
            .model
            .run(tvec!(
                input.into(),
                self.hidden[0].clone().into(),
                self.hidden[1].clone().into()
            ))
            .ok()?;
        let mask = outputs[0].as_slice::<f32>().ok()?;
        apply_mask(&mut capture, mask)?;
        self.hidden = [
            outputs[1].clone().into_tensor(),
            outputs[2].clone().into_tensor(),
        ];
        self.inverse.process(&mut capture);
        let output = (0..HOP)
            .map(|i| self.overlap[i] + capture[i].re * self.window[i] / WINDOW as f32)
            .collect();
        for i in 0..HOP {
            self.overlap[i] = capture[i + HOP].re * self.window[i + HOP] / WINDOW as f32;
        }
        Some(output)
    }
    fn spectrum(&mut self, frame: &[f32], lane: usize) -> Vec<Complex<f32>> {
        let mut values: Vec<_> = self.previous[lane]
            .iter()
            .chain(frame)
            .enumerate()
            .map(|(i, v)| Complex::new(v * self.window[i], 0.0))
            .collect();
        self.previous[lane].copy_from_slice(frame);
        self.fft.process(&mut values);
        values
    }
}
fn apply_mask(spectrum: &mut [Complex<f32>], mask: &[f32]) -> Option<()> {
    if mask.len() != BINS || mask.iter().any(|value| !value.is_finite()) {
        return None;
    }
    for i in 0..BINS {
        spectrum[i] *= mask[i].clamp(0.0, 1.0);
        if i > 0 && i < HOP {
            spectrum[WINDOW - i] = spectrum[i].conj();
        }
    }
    Some(())
}

fn load_model() -> TractResult<Plan> {
    tract_onnx::onnx()
        .model_for_read(&mut Cursor::new(MODEL_BYTES))?
        .with_input_fact(0, f32::fact([1, 1, 322]).into())?
        .into_optimized()?
        .into_runnable()
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn bundled_baseline_loads_and_emits_one_finite_frame() {
        let mut model = NeuralEcho::new().expect("the pinned bundled model must load");
        let output = model.process(&[0.05; 160], &[0.02; 160]).unwrap();
        assert_eq!(output.len(), 160);
        assert!(output.iter().all(|x| x.is_finite()));
    }
    #[test]
    fn matches_the_original_onnx_runtime_windowing_reference() {
        // Independent ONNX Runtime CPU reference, periodic sqrt-Hann window.
        let mut model = NeuralEcho::new().unwrap();
        let mut output = Vec::new();
        for frame in 0..20 {
            let mic: Vec<_> = (0..160)
                .map(|i| {
                    ((2.0 * std::f64::consts::PI * 997.0 * (frame * 160 + i) as f64 / 16000.0)
                        .sin()
                        * 0.05) as f32
                })
                .collect();
            let reference: Vec<_> = (0..160)
                .map(|i| {
                    ((2.0 * std::f64::consts::PI * 220.0 * (frame * 160 + i) as f64 / 16000.0)
                        .sin()
                        * 0.1) as f32
                })
                .collect();
            output.extend(model.process(&mic, &reference).unwrap());
        }
        let indices = [160, 319, 479, 639, 799, 959, 1599, 2399, 3199];
        let expected = [
            -0.0004184616,
            -0.00014194536,
            -0.00006226247,
            -0.00004103548,
            -0.00003297506,
            -0.00002629965,
            -0.0000140691,
            -0.0000004801,
            0.00000205685,
        ];
        for (index, expected) in indices.into_iter().zip(expected) {
            assert!(
                (output[index] - expected).abs() < 0.0000002,
                "reference sample {index}: {} != {expected}",
                output[index]
            );
        }
    }
    #[test]
    fn sessions_have_independent_recurrent_state() {
        let mut a = NeuralEcho::new().unwrap();
        let mut b = NeuralEcho::new().unwrap();
        for _ in 0..3 {
            a.process(&[0.1; 160], &[0.2; 160]).unwrap();
        }
        let mut fresh = NeuralEcho::new().unwrap();
        assert_eq!(
            b.process(&[0.02; 160], &[0.03; 160]),
            fresh.process(&[0.02; 160], &[0.03; 160])
        );
    }
}
