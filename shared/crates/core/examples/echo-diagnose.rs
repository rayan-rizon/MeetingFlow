//! Offline diagnostic: the exact production engine, without VAD/STT/attribution.
//! Usage: echo-diagnose MIC.f32 RENDER.f32 OUTPUT.f32 (16 kHz mono).
// Local result carrier keeps the diagnostic from widening the shipped FFI API.
#[allow(dead_code)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum EchoBypassReason {
    Processed,
    SilentReference,
    MissingReference,
    ProcessingFailed,
}
#[allow(dead_code)]
struct EchoResult {
    samples: Vec<f32>,
    processed: bool,
    bypass: EchoBypassReason,
    processing_micros: u64,
}
impl EchoResult {
    fn bypass(samples: Vec<f32>, reason: EchoBypassReason) -> Self {
        Self {
            samples,
            processed: false,
            bypass: reason,
            processing_micros: 0,
        }
    }
    fn processed(samples: Vec<f32>) -> Self {
        Self {
            samples,
            processed: true,
            bypass: EchoBypassReason::Processed,
            processing_micros: 0,
        }
    }
}
#[path = "../src/acoustic_echo_engine.rs"]
mod engine;
#[path = "../src/neural_echo.rs"]
mod neural;
use engine::{EchoEngine, TimedAudio};
use std::{env, fs, time::Instant};

fn pcm(bytes: &[u8]) -> Result<Vec<f32>, &'static str> {
    let aligned = bytes.len() % 640 == 0;
    let bounded = (640..=16_000 * 4 * 120).contains(&bytes.len());
    if !(aligned && bounded) {
        return Err("expected 10 ms aligned PCM, at most 120 seconds");
    }
    let samples: Vec<_> = bytes
        .chunks_exact(4)
        .map(|b| f32::from_le_bytes(b.try_into().unwrap()))
        .collect();
    if samples.iter().any(|v| !v.is_finite()) {
        return Err("expected finite float32");
    }
    Ok(samples)
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args: Vec<_> = env::args().collect();
    if !(4..=5).contains(&args.len()) {
        return Err("usage: echo-diagnose MIC RENDER OUTPUT".into());
    }
    let mic = pcm(&fs::read(&args[1])?)?;
    let render = pcm(&fs::read(&args[2])?)?;
    if mic.len() != render.len() {
        return Err("paired PCM lengths differ".into());
    }
    if args[3] == args[1] || args[3] == args[2] {
        return Err("output must differ from inputs".into());
    }
    let mut engine = EchoEngine::with_neural(args.get(4).is_some_and(|arg| arg == "neural"));
    let mut output = Vec::with_capacity(mic.len() * 4);
    let mut durations = Vec::new();
    let mut processed = 0;
    for (i, (m, r)) in mic.chunks(4800).zip(render.chunks(4800)).enumerate() {
        let end_ms = (i * 300 + m.len() / 16) as u64;
        engine.render(TimedAudio { samples: r, end_ms });
        let start = Instant::now();
        let result = engine.capture(TimedAudio { samples: m, end_ms });
        durations.push(start.elapsed().as_secs_f64() * 1000.0);
        processed += usize::from(result.processed);
        output.extend(result.samples.iter().flat_map(|s| s.to_le_bytes()));
    }
    fs::write(&args[3], output)?;
    durations.sort_by(f64::total_cmp);
    println!(
        "{{\"processed_chunks\":{processed},\"chunks\":{},\"p95_ms\":{},\"max_ms\":{}}}",
        durations.len(),
        durations[(durations.len() - 1) * 95 / 100],
        durations.last().unwrap()
    );
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn rejects_invalid_pcm_without_silently_truncating() {
        assert!(pcm(&[]).is_err());
        assert!(pcm(&[0; 639]).is_err());
        assert!(pcm(&f32::NAN.to_le_bytes().repeat(160)).is_err());
        assert!(
            pcm(&1.01f32.to_le_bytes().repeat(160)).is_ok(),
            "real capture can overshoot after filtering"
        );
        assert_eq!(
            pcm(&0.25f32.to_le_bytes().repeat(160)).unwrap(),
            vec![0.25; 160]
        );
    }
}
