//! Bounded model-independent echo processing on one dedicated worker.
use std::collections::VecDeque;
use std::sync::{
    atomic::{AtomicBool, AtomicU64, Ordering},
    mpsc, Arc,
};
use std::time::{Duration, Instant};
#[path = "acoustic_echo_engine.rs"]
mod engine;
#[path = "neural_echo.rs"]
mod neural;
use engine::{EchoEngine, TimedAudio};
const MAX_CHUNK: usize = 16_000;
const QUEUE_CAPACITY: usize = 8;
const CAPTURE_DEADLINE: Duration = Duration::from_millis(20);

#[derive(Debug, Clone, uniffi::Record)]
pub struct EchoResult {
    pub samples: Vec<f32>,
    pub processed: bool,
}
impl EchoResult {
    fn bypass(samples: Vec<f32>) -> Self {
        Self {
            samples,
            processed: false,
        }
    }
}
struct CaptureRequest {
    samples: Vec<f32>,
    end_ms: u64,
    epoch: u64,
    response: mpsc::SyncSender<EchoResult>,
}
enum Command {
    Render(Vec<f32>, u64, u64),
    Capture(CaptureRequest),
}
#[derive(uniffi::Object)]
pub struct AcousticEchoProcessor {
    enabled: AtomicBool,
    epoch: AtomicU64,
    sender: mpsc::SyncSender<Command>,
    ready: Arc<AtomicBool>,
    neural_enabled: Arc<AtomicBool>,
}
#[uniffi::export]
impl AcousticEchoProcessor {
    #[uniffi::constructor]
    pub fn new(enabled: bool) -> Arc<Self> {
        let (sender, receiver) = mpsc::sync_channel(QUEUE_CAPACITY);
        let ready = Arc::new(AtomicBool::new(false));
        let worker_ready = ready.clone();
        let neural_enabled = Arc::new(AtomicBool::new(false));
        let worker_neural = neural_enabled.clone();
        // The graph owns Rc state: construct/use/drop it only on this worker.
        // Never claim unsafe Send for the DSP or run it on a UI/capture thread.
        if let Err(error) = std::thread::Builder::new()
            .name("meetingflow-aec".into())
            .spawn(move || run(receiver, worker_ready, worker_neural))
        {
            log::warn!("AEC worker unavailable; microphone will bypass processing: {error}");
        }
        Arc::new(Self {
            enabled: AtomicBool::new(enabled),
            epoch: AtomicU64::new(0),
            sender,
            ready,
            neural_enabled,
        })
    }
    /// Separate preview selection; disabled unless explicitly requested.
    pub fn set_neural_enabled(&self, enabled: bool) {
        self.neural_enabled.store(enabled, Ordering::Release);
        self.reset();
    }
    pub fn set_enabled(&self, enabled: bool) {
        self.enabled.store(enabled, Ordering::Release);
        self.reset();
    }
    pub fn reset(&self) {
        self.ready.store(false, Ordering::Release);
        self.epoch.fetch_add(1, Ordering::AcqRel);
    }
    pub fn push_render(&self, samples: Vec<f32>, end_ms: u64) {
        if !self.admits(&samples) {
            return;
        }
        let epoch = self.epoch.load(Ordering::Acquire);
        if self
            .sender
            .try_send(Command::Render(samples, end_ms, epoch))
            .is_err()
        {
            self.reset();
        }
    }
    pub fn process_capture(&self, samples: Vec<f32>, end_ms: u64) -> EchoResult {
        if samples.len() % 160 != 0 {
            return EchoResult::bypass(samples);
        }
        if !self.admits(&samples) || !self.ready.load(Ordering::Acquire) {
            return EchoResult::bypass(samples);
        }
        let epoch = self.epoch.load(Ordering::Acquire);
        let (sender, receiver) = mpsc::sync_channel(1);
        let request = Command::Capture(CaptureRequest {
            samples: samples.clone(),
            end_ms,
            epoch,
            response: sender,
        });
        if self.sender.try_send(request).is_err() {
            self.reset();
            return EchoResult::bypass(samples);
        }
        match receiver.recv_timeout(CAPTURE_DEADLINE) {
            Ok(result) if self.epoch.load(Ordering::Acquire) == epoch => result,
            _ => EchoResult::bypass(samples),
        }
    }
}
impl AcousticEchoProcessor {
    fn admits(&self, samples: &[f32]) -> bool {
        self.enabled.load(Ordering::Acquire)
            && !samples.is_empty()
            && samples.len() <= MAX_CHUNK
            && samples.iter().all(|x| x.is_finite())
    }
}
fn run(receiver: mpsc::Receiver<Command>, ready: Arc<AtomicBool>, neural: Arc<AtomicBool>) {
    let mut current_epoch = u64::MAX;
    let mut engine = None;
    let mut pending = VecDeque::new();
    while let Some(command) = pending.pop_front().or_else(|| receiver.recv().ok()) {
        let epoch = match &command {
            Command::Render(_, _, e) => *e,
            Command::Capture(request) => request.epoch,
        };
        if epoch != current_epoch {
            engine = Some(EchoEngine::with_neural(neural.load(Ordering::Acquire)));
            current_epoch = epoch;
            ready.store(true, Ordering::Release);
        }
        let Some(engine) = engine.as_mut() else {
            continue;
        };
        match command {
            Command::Render(samples, end_ms, _) => engine.render(TimedAudio {
                samples: &samples,
                end_ms,
            }),
            Command::Capture(request) => {
                await_reference(engine, &receiver, &mut pending, &request);
                let _ = request.response.try_send(engine.capture(TimedAudio {
                    samples: &request.samples,
                    end_ms: request.end_ms,
                }));
            }
        }
    }
}
fn await_reference(
    engine: &mut EchoEngine,
    receiver: &mpsc::Receiver<Command>,
    pending: &mut VecDeque<Command>,
    request: &CaptureRequest,
) {
    let deadline = Instant::now() + Duration::from_millis(10);
    while !engine.has_reference(request.end_ms, request.samples.len())
        && pending.len() < QUEUE_CAPACITY
    {
        let Some(left) = deadline.checked_duration_since(Instant::now()) else {
            break;
        };
        match receiver.recv_timeout(left) {
            Ok(Command::Render(samples, end_ms, e)) if e == request.epoch => {
                engine.render(TimedAudio {
                    samples: &samples,
                    end_ms,
                })
            }
            Ok(other) => pending.push_back(other),
            Err(_) => break,
        }
    }
}

#[cfg(test)]
#[path = "acoustic_echo_tests.rs"]
mod tests;
