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

/// Why a capture left the canceller as it arrived, or `Processed` when it did not.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum EchoBypassReason {
    Processed,
    /// Capture processing is switched off.
    Disabled,
    /// Empty, oversized, non-finite or not a whole number of 10 ms frames.
    NotAdmitted,
    /// Nothing audible has played yet: there is no echo to remove.
    SilentReference,
    /// Playback has happened but no reference covers this capture's time.
    MissingReference,
    /// The worker did not answer within the capture budget, or its queue was full.
    DeadlineMissed,
    /// The backend failed or produced invalid audio.
    ProcessingFailed,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct EchoResult {
    pub samples: Vec<f32>,
    pub processed: bool,
    pub bypass: EchoBypassReason,
    /// Worker time spent on this capture's DSP, excluding queueing and reference wait.
    pub processing_micros: u64,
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

/// A user or debug choice that outranks the automatic policy.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum EchoCancellationOverride {
    Automatic,
    ForcedOn,
    ForcedOff,
}

/// What the operating system says the default output device is. Only a
/// device the OS names as headphones or a headset counts as headphones;
/// built-in, HDMI, USB, external and aggregate outputs, and anything the
/// query could not read, may play into the room.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum AudioOutputKind {
    /// The query failed or the device does not say what it is.
    Unknown,
    /// A loudspeaker the OS reports as such (for example built-in speakers).
    Speakers,
    /// Headphones or a headset: playback does not reach the room.
    Headphones,
}

/// Whether the microphone goes through the canceller, and if not, why.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum EchoCancellationDecision {
    Cancel,
    ForcedOff,
    /// No playback is captured, so there is no reference to cancel against.
    NoSystemAudio,
    /// The on-device Whisper path trims echo from its own segments.
    OnDeviceMic,
    /// The OS reports the default output as headphones or a headset.
    Headphones,
}

/// Echo cancellation runs for a cloud streaming microphone lane in a meeting
/// whose playback is captured, unless the OS reports the output device as
/// headphones. Mic-level guesses about the room never switch it off: on real
/// laptop speakers they read "headphones" and the echo reached the transcript
/// (2026-11-13). Unknown output cancels, since a missed echo is the costly error.
#[uniffi::export]
pub fn echo_cancellation_decision(
    preference: EchoCancellationOverride,
    captures_system_audio: bool,
    mic_streams_to_cloud: bool,
    output: AudioOutputKind,
) -> EchoCancellationDecision {
    match preference {
        EchoCancellationOverride::ForcedOn => EchoCancellationDecision::Cancel,
        EchoCancellationOverride::ForcedOff => EchoCancellationDecision::ForcedOff,
        EchoCancellationOverride::Automatic if !captures_system_audio => {
            EchoCancellationDecision::NoSystemAudio
        }
        EchoCancellationOverride::Automatic if !mic_streams_to_cloud => {
            EchoCancellationDecision::OnDeviceMic
        }
        EchoCancellationOverride::Automatic if output == AudioOutputKind::Headphones => {
            EchoCancellationDecision::Headphones
        }
        EchoCancellationOverride::Automatic => EchoCancellationDecision::Cancel,
    }
}
struct CaptureRequest {
    samples: Vec<f32>,
    end_ms: u64,
    epoch: u64,
    response: mpsc::SyncSender<EchoResult>,
}
enum Command {
    Prepare(u64),
    Render(Vec<f32>, u64, u64),
    Capture(CaptureRequest),
}
#[derive(uniffi::Object)]
pub struct AcousticEchoProcessor {
    enabled: AtomicBool,
    epoch: AtomicU64,
    sender: mpsc::SyncSender<Command>,
    neural_enabled: Arc<AtomicBool>,
}
#[uniffi::export]
impl AcousticEchoProcessor {
    #[uniffi::constructor]
    pub fn new(enabled: bool) -> Arc<Self> {
        let (sender, receiver) = mpsc::sync_channel(QUEUE_CAPACITY);
        let neural_enabled = Arc::new(AtomicBool::new(false));
        let worker_neural = neural_enabled.clone();
        // The graph owns Rc state: construct/use/drop it only on this worker.
        // Never claim unsafe Send for the DSP or run it on a UI/capture thread.
        if let Err(error) = std::thread::Builder::new()
            .name("meetingflow-aec".into())
            .spawn(move || run(receiver, worker_neural))
        {
            log::warn!("AEC worker unavailable; microphone will bypass processing: {error}");
        }
        let processor = Arc::new(Self {
            enabled: AtomicBool::new(enabled),
            epoch: AtomicU64::new(0),
            sender,
            neural_enabled,
        });
        if enabled {
            processor.prepare(0);
        }
        processor
    }
    /// Separate preview selection; disabled unless explicitly requested.
    pub fn set_neural_enabled(&self, enabled: bool) {
        self.neural_enabled.store(enabled, Ordering::Release);
        self.reset();
        if enabled && !self.enabled.load(Ordering::Acquire) {
            // Selection can warm the model before capture is enabled. It
            // never admits microphone audio or changes the fail-open budget.
            self.prepare(self.epoch.load(Ordering::Acquire));
        }
    }
    pub fn set_enabled(&self, enabled: bool) {
        self.enabled.store(enabled, Ordering::Release);
        self.reset();
    }
    pub fn reset(&self) {
        let epoch = self.epoch.fetch_add(1, Ordering::AcqRel) + 1;
        if self.enabled.load(Ordering::Acquire) {
            self.prepare(epoch);
        }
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
        if !self.enabled.load(Ordering::Acquire) {
            return EchoResult::bypass(samples, EchoBypassReason::Disabled);
        }
        if samples.len() % 160 != 0 || !self.admits(&samples) {
            return EchoResult::bypass(samples, EchoBypassReason::NotAdmitted);
        }
        // Even the first capture gets the existing bounded worker wait.
        // An unset readiness flag previously leaked its raw echo immediately,
        // then switched subsequent chunks to processed audio mid-utterance.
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
            return EchoResult::bypass(samples, EchoBypassReason::DeadlineMissed);
        }
        match receiver.recv_timeout(CAPTURE_DEADLINE) {
            Ok(result) if self.epoch.load(Ordering::Acquire) == epoch => result,
            _ => EchoResult::bypass(samples, EchoBypassReason::DeadlineMissed),
        }
    }
}
impl AcousticEchoProcessor {
    fn prepare(&self, epoch: u64) {
        // Warm the selected backend off the capture thread before speech.
        // If the queue is full, the next audio command still initializes it.
        let _ = self.sender.try_send(Command::Prepare(epoch));
    }
    fn admits(&self, samples: &[f32]) -> bool {
        self.enabled.load(Ordering::Acquire)
            && !samples.is_empty()
            && samples.len() <= MAX_CHUNK
            && samples.iter().all(|x| x.is_finite())
    }
}
fn run(receiver: mpsc::Receiver<Command>, neural: Arc<AtomicBool>) {
    let mut current_epoch = u64::MAX;
    let mut engine = None;
    let mut pending = VecDeque::new();
    while let Some(command) = pending.pop_front().or_else(|| receiver.recv().ok()) {
        let epoch = match &command {
            Command::Prepare(e) | Command::Render(_, _, e) => *e,
            Command::Capture(request) => request.epoch,
        };
        if epoch != current_epoch {
            engine = Some(EchoEngine::with_neural(neural.load(Ordering::Acquire)));
            current_epoch = epoch;
        }
        let Some(engine) = engine.as_mut() else {
            continue;
        };
        match command {
            Command::Prepare(_) => {}
            Command::Render(samples, end_ms, _) => engine.render(TimedAudio {
                samples: &samples,
                end_ms,
            }),
            Command::Capture(request) => {
                await_reference(engine, &receiver, &mut pending, &request);
                let started = Instant::now();
                let mut result = engine.capture(TimedAudio {
                    samples: &request.samples,
                    end_ms: request.end_ms,
                });
                result.processing_micros = started.elapsed().as_micros() as u64;
                let _ = request.response.try_send(result);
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
